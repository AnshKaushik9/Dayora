import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/failures.dart';

/// The person closed the account chooser. Nothing has changed.
class SignInCancelled extends AuthNotice {
  const SignInCancelled() : super('Google Sign-In was cancelled.');
}

/// What Google says about the chosen account, for Supabase Auth to check.
class GoogleProof {
  const GoogleProof(this.account, this.token, this.nonce);

  /// Google's own identifier of the account.
  final String account;
  final String token;
  final String nonce;
}

/// Android's account chooser.
///
/// The app never decides on its own who somebody is: the token goes to Supabase
/// Auth, which checks its signature, audience and [GoogleProof.nonce].
class GoogleAccountChooser {
  GoogleAccountChooser([this.clientId = _built]);

  static const _built = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

  /// Client of the type "Web application". It is public, unlike its secret.
  final String clientId;

  bool get configured =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      validClient(clientId);

  static bool validClient(String id) =>
      RegExp(r'^[0-9]{6,20}-[a-z0-9]{16,64}\.apps\.googleusercontent\.com$')
          .hasMatch(id);

  static const _unavailable = AuthNotice(
    'Google Sign-In isn’t available right now. Use your email and password instead.',
  );

  // The plugin takes one nonce when it starts and may only be started once.
  static final _nonce = base64UrlEncode(
    List.generate(32, (_) => Random.secure().nextInt(256)),
  ).replaceAll('=', '');
  static Future<void>? _started;

  Future<GoogleProof> choose() async {
    if (!configured) throw _unavailable;
    try {
      await (_started ??= GoogleSignIn.instance.initialize(
        serverClientId: clientId,
        nonce: sha256.convert(utf8.encode(_nonce)).toString(),
      ));
      final account = await GoogleSignIn.instance.authenticate();
      final token = account.authentication.idToken;
      if (token == null) throw _unavailable;
      return GoogleProof(account.id, token, _nonce);
    } on GoogleSignInException catch (error) {
      reportFailure('google ${error.code.name}', error);
      throw noticeFor(error);
    }
  }

  @visibleForTesting
  static AuthNotice noticeFor(GoogleSignInException error) {
    final detail = error.description ?? '';
    return switch (error.code) {
      // Google also says "cancelled" when it does not know this app's package
      // name and signing certificate.
      GoogleSignInExceptionCode.canceled when detail.contains('[16]') =>
        _unavailable,
      GoogleSignInExceptionCode.canceled ||
      GoogleSignInExceptionCode.interrupted => const SignInCancelled(),
      GoogleSignInExceptionCode.unknownError
          when detail.startsWith('No credential available') =>
        const AuthNotice(
          'No Google account is available on this device. Add one in Android settings, or use your email and password.',
        ),
      GoogleSignInExceptionCode.clientConfigurationError ||
      GoogleSignInExceptionCode.providerConfigurationError => _unavailable,
      _ => const AuthNotice(
        'Couldn’t sign you in with Google. Please try again.',
      ),
    };
  }
}
