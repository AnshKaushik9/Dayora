import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// What went wrong, independent of the service that reported it.
///
/// Pages show the texts of this file. The text of an exception never reaches
/// the screen: it can hold addresses, SQL or tokens.
enum Failure {
  offline,
  timeout,
  unavailable,
  limited,

  /// The server refuses this sign-in for good.
  session,
  credentials,
  unverified,
  weakPassword,
  samePassword,

  /// A code or link that is wrong, used or too old.
  proof,
  closed,
  invalid,

  /// The server has no such function yet.
  unsupported,
  storage,
  unknown;

  /// Trying the same again later can work.
  bool get connection =>
      this == offline ||
      this == timeout ||
      this == unavailable ||
      this == limited;
}

/// A failure whose text was written for the person using the app.
class AuthNotice implements Exception {
  const AuthNotice(this.message);
  final String message;
}

const offlineMessage =
    'You’re offline. Check your internet connection and try again.';
const timeoutMessage =
    'Dayora didn’t answer in time. Check your internet connection and try again.';
const unavailableMessage =
    'Dayora is temporarily unavailable. Please try again later.';
const limitedMessage = 'Too many attempts. Please wait before trying again.';
const expiredMessage =
    'Your session has ended. Please sign in again. If your password was changed, use the new one.';
const passwordMessage =
    'Your password has been changed. Please sign in again to continue.';
const revokedMessage = 'You were signed out from another device.';
const savedOfflineMessage =
    'Saved on this device. Sync will resume when you’re online.';

Failure failureOf(Object error) => switch (error) {
  AuthRetryableFetchException(:final statusCode) =>
    statusCode == null ? Failure.offline : Failure.unavailable,
  AuthWeakPasswordException() => Failure.weakPassword,
  AuthSessionMissingException() => Failure.session,
  AuthPKCEGrantCodeExchangeError() => Failure.proof,
  // Not an answer of the service, such as the sign-in page of a public Wi-Fi.
  AuthUnknownException() => Failure.unavailable,
  AuthException(:final code, :final statusCode) => _auth(code, statusCode),
  PostgrestException(:final code) => _database(code ?? ''),
  FunctionsFetchException() => Failure.offline,
  FunctionException(:final status) => switch (status) {
    401 => Failure.session,
    404 => Failure.unsupported,
    429 => Failure.limited,
    _ => Failure.unavailable,
  },
  TimeoutException() => Failure.timeout,
  SocketException() || HandshakeException() => Failure.offline,
  FileSystemException() => Failure.storage,
  PlatformException(:final code) when code.startsWith('export_') =>
    Failure.storage,
  MissingPluginException() => Failure.unsupported,
  // The HTTP package is not a direct dependency, so its type has no name here.
  _ when error.runtimeType.toString().contains('ClientException') =>
    Failure.offline,
  _ => Failure.unknown,
};

Failure _auth(String? code, String? status) => switch (code) {
  'invalid_credentials' => Failure.credentials,
  'email_not_confirmed' ||
  'provider_email_needs_verification' => Failure.unverified,
  'weak_password' => Failure.weakPassword,
  'same_password' => Failure.samePassword,
  'otp_expired' ||
  'otp_disabled' ||
  'bad_code_verifier' ||
  'flow_state_not_found' ||
  'flow_state_expired' => Failure.proof,
  'over_request_rate_limit' || 'over_email_send_rate_limit' => Failure.limited,
  'signup_disabled' || 'email_provider_disabled' => Failure.closed,
  'session_not_found' ||
  'session_expired' ||
  'session_missing' ||
  'refresh_token_not_found' ||
  'refresh_token_already_used' ||
  'bad_jwt' ||
  'invalid_jwt' ||
  'no_authorization' ||
  'user_not_found' ||
  'user_banned' => Failure.session,
  'validation_failed' ||
  'email_address_invalid' ||
  'user_already_exists' ||
  'email_exists' => Failure.invalid,
  'request_timeout' ||
  'hook_timeout' ||
  'hook_timeout_after_retry' ||
  'unexpected_failure' ||
  'email_address_not_authorized' => Failure.unavailable,
  // Without a code it is not the account that was refused, but the request: by
  // a proxy or because of a wrong configuration.
  _ => switch (status) {
    '401' || '403' => Failure.unavailable,
    '429' => Failure.limited,
    _ => Failure.unknown,
  },
};

Failure _database(String code) {
  if (const {'PGRST301', 'PGRST302', 'PGRST303'}.contains(code)) {
    return Failure.session;
  }
  if (const {'PGRST202', 'PGRST205', '42883', '404'}.contains(code)) {
    return Failure.unsupported;
  }
  if (code == '429') return Failure.limited;
  if (RegExp(r'^(PGRST0\d\d|08...|53...|57...|40[13]|5\d\d)$').hasMatch(code)) {
    return Failure.unavailable;
  }
  return Failure.unknown;
}

/// Text for a failed operation. [fallback] names the operation and is used
/// unless the failure itself says more, such as a missing connection.
String explain(Object error, String fallback) => switch (failureOf(error)) {
  _ when error is AuthNotice => error.message,
  Failure.offline => offlineMessage,
  Failure.timeout => timeoutMessage,
  Failure.unavailable => unavailableMessage,
  Failure.limited => limitedMessage,
  Failure.session => expiredMessage,
  _ => fallback,
};

/// Steps of the authentication pages.
enum AuthStep {
  signIn('Couldn’t sign you in. Please try again.'),
  google('Couldn’t sign you in with Google. Please try again.'),
  signUp('Couldn’t create your account. Please try again.'),
  sendVerification('Couldn’t send a new code. Please try again.'),
  sendRecovery('Couldn’t send reset instructions. Please try again.'),
  confirm('Couldn’t verify this code. Please try again.'),
  link('This link can’t be used. Request a new code to continue.'),
  password('Couldn’t update your password. Please try again.'),
  other('Couldn’t complete this request. Please try again.');

  const AuthStep(this.failed);
  final String failed;
}

String explainAuth(Object error, AuthStep step) => switch (failureOf(error)) {
  Failure.credentials when step == AuthStep.google => step.failed,
  Failure.credentials => 'Incorrect email or password. Please try again.',
  Failure.unverified => 'Verify your email address to continue.',
  Failure.weakPassword =>
    'Choose a stronger password that meets the requirements.',
  Failure.samePassword =>
    'Choose a password that’s different from your current one.',
  Failure.proof => switch (step) {
    AuthStep.link || AuthStep.password =>
      'This reset code has expired. Request a new code to continue.',
    _ =>
      'This code is incorrect or has expired. Check it or request a new one.',
  },
  Failure.closed =>
    'New accounts can’t be created right now. Please try again later.',
  // Never says that an address is already registered.
  Failure.invalid when step == AuthStep.signUp => 'Couldn’t create an account with these details. Check them, or sign in if you already have an account.',
  Failure.invalid when step == AuthStep.google => step.failed,
  Failure.invalid => 'Check the details you entered and try again.',
  Failure.session when step == AuthStep.signIn || step == AuthStep.google =>
    step.failed,
  Failure.session when step == AuthStep.password || step == AuthStep.link =>
    'This reset code has expired. Request a new code to continue.',
  _ => explain(error, step.failed),
};

/// Development diagnostics without messages, identifiers or account data.
void reportFailure(String operation, Object error) {
  if (!kDebugMode) return;
  final code = switch (error) {
    AuthException(:final code) => code,
    PostgrestException(:final code) => code,
    PlatformException(:final code) => code,
    FunctionException(:final status) => '$status',
    _ => null,
  };
  debugPrint(
    '[dayora] $operation failed: ${failureOf(error).name}'
    ' (${error.runtimeType}${code == null ? '' : ', $code'})',
  );
}
