import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/failures.dart';
import 'google_identity.dart';
import 'session.dart';

/// The server answered and does not admit this account.
class _NotAdmitted implements Exception {
  const _NotAdmitted();
}

class DayoraEnvironment {
  const DayoraEnvironment(
    this.origin,
    this.key,
    this.callbackOrigin,
    this.local,
  );

  final Uri origin;
  final String key;
  final Uri? callbackOrigin;
  final bool local;

  /// The only hosted server a build accepts. A release build knows production
  /// alone and every other build development alone, so neither can reach the
  /// accounts of the other.
  static const hosted = kReleaseMode
      ? 'https://ntskmkmiotxpnxpqvzme.supabase.co'
      : 'https://cowiqvkuqpyjkwalwxsd.supabase.co';
  static const callbackPath = '/auth/callback';

  static DayoraEnvironment? fromBuild() {
    const address = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
    const callback = String.fromEnvironment('DAYORA_AUTH_CALLBACK_ORIGIN');
    const local = bool.fromEnvironment('DAYORA_LOCAL_AUTH');
    if (address.isEmpty && key.isEmpty) return null;
    final url = Uri.tryParse(address);
    if (url == null ||
        (local
            ? !kDebugMode ||
                  !const [
                    'http://127.0.0.1:55531',
                    'http://10.0.2.2:55531',
                  ].contains(address)
            : address != hosted) ||
        !RegExp(r'^sb_publishable_[A-Za-z0-9_-]{16,}$').hasMatch(key)) {
      throw StateError('Invalid Dayora server configuration');
    }
    final appLink = callback.isEmpty ? null : Uri.tryParse(callback);
    if (callback.isNotEmpty && (appLink == null || !_isHttpsOrigin(appLink))) {
      throw StateError('Invalid HTTPS callback origin');
    }
    return DayoraEnvironment(url, key, appLink, local);
  }

  static bool _isHttpsOrigin(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      (!uri.hasPort || uri.port == 443) &&
      uri.path.isEmpty;

  String get project => local ? 'dayora-auth-m2-local' : origin.host;
}

class SecureAccountStorage extends GotrueAsyncStorage {
  SecureAccountStorage(this.project);

  final String project;
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  String _key(String key) => 'dayora.$project.$key';

  @override
  Future<String?> getItem({required String key}) =>
      _storage.read(key: _key(key));
  @override
  Future<void> setItem({required String key, required String value}) =>
      _storage.write(key: _key(key), value: value);
  @override
  Future<void> removeItem({required String key}) =>
      _storage.delete(key: _key(key));
}

class SupabaseAccountGateway implements AuthGateway {
  SupabaseAccountGateway(this.environment, {GoogleAccountChooser? google})
    : _google = google ?? GoogleAccountChooser(),
      storage = SecureAccountStorage(environment.project) {
    client = SupabaseClient(
      environment.origin.toString(),
      environment.key,
      authOptions: AuthClientOptions(
        authFlowType: AuthFlowType.pkce,
        pkceAsyncStorage: storage,
      ),
    );
    _subscription = client.auth.onAuthStateChange.listen(
      _authEvent,
      onError: (_) {
        if (!_closed) _events.add(null);
      },
    );
  }

  final DayoraEnvironment environment;
  final SecureAccountStorage storage;
  final GoogleAccountChooser _google;
  late final SupabaseClient client;
  late final StreamSubscription<AuthState> _subscription;
  final _events = StreamController<void>.broadcast();
  Future<void> _writes = Future.value();
  Future<AccountAccess?>? _restore;
  int _generation = 0;
  String? _expectedAccount;
  bool _closed = false;
  bool _acceptPersistence = true;
  bool _online = true;

  /// Kept until the next sign-in, so every check gives the same answer.
  SessionEnded? _end;

  /// Account of the last admission. The client itself knows nobody while an
  /// expired session waits for a connection.
  User? _admitted;

  User? get _user => client.auth.currentUser ?? _admitted;

  @override
  Stream<void> get changes => _events.stream;
  @override
  bool get online => _online;
  @override
  String? get email => _user?.email;

  /// Name given at registration. Only a first value for the profile of the same
  /// account, never proof of anything.
  String? registeredName(String account) {
    final user = _user;
    if (user == null || user.id != account) return null;
    // Google gives the other two.
    for (final key in const ['display_name', 'full_name', 'name']) {
      final name = user.userMetadata?[key];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }
    return null;
  }

  @override
  bool get googleReady => _google.configured;

  /// False for an account that has only ever used Google. It confirms sensitive
  /// actions with Google. The server decides this for itself.
  bool get hasPassword {
    final providers = _user?.appMetadata['providers'];
    return providers is! List || providers.contains('email');
  }

  /// True when Google can sign in to this account.
  bool get googleLinked {
    final providers = _user?.appMetadata['providers'];
    return providers is List && providers.contains('google');
  }

  void _authEvent(AuthState state) {
    if (_closed) return;
    final session = state.session;
    final generation = _generation;
    if (_acceptPersistence && session != null) {
      _writes = _writes.catchError((Object _) {}).then((_) async {
        if (!_acceptPersistence ||
            generation != _generation ||
            (_expectedAccount != null && _expectedAccount != session.user.id)) {
          return;
        }
        return storage.setItem(
          key: 'session',
          value: jsonEncode(session.toJson()),
        );
      });
    } else if (session != null && state.event == AuthChangeEvent.signedIn) {
      // An answer that came after signing out. Its session is not wanted.
      unawaited(_revoke());
    } else if (state.event == AuthChangeEvent.signedOut && _acceptPersistence) {
      if (state.signOutReason != SignOutReason.userInitiated) {
        _end ??= SessionEnded(expiredMessage, account: _admitted?.id);
      }
      _writes = _writes.catchError((Object _) {}).then((_) async {
        if (generation != _generation) return;
        await storage.removeItem(key: 'eligibility');
        await storage.removeItem(key: 'session');
      });
    }
    _events.add(null);
  }

  @override
  Future<AccountAccess?> restore() {
    final pending = _restore;
    if (pending != null) return pending;
    final generation = _generation;
    final result = _restoreAccount(generation);
    _restore = result;
    return result.whenComplete(() {
      if (identical(_restore, result)) _restore = null;
    });
  }

  Future<AccountAccess?> _restoreAccount(int generation) async {
    if (_end case final end?) throw end;
    if (!_acceptPersistence ||
        await pendingRecoveryEmail() != null ||
        await storage.getItem(key: 'recovery-restricted') != null) {
      return null;
    }
    final eligible = await storage.getItem(key: 'eligibility');
    final cached = await storage.getItem(key: 'session');
    Session? candidate = client.auth.currentSession;
    if (candidate == null && cached != null) {
      candidate = Session.fromJson(jsonDecode(cached) as Map<String, dynamic>);
    }
    if (candidate == null) return null;
    final candidateId = candidate.user.id;
    if (generation != _generation ||
        (_expectedAccount != null && _expectedAccount != candidateId)) {
      return null;
    }
    String? used;
    try {
      if (client.auth.currentSession == null && cached != null) {
        await client.auth
            .recoverSession(cached)
            .timeout(const Duration(seconds: 8));
      } else if (candidate.isExpired) {
        await client.auth.refreshSession().timeout(const Duration(seconds: 8));
      }
      used = client.auth.currentSession?.accessToken;
      final verified = await client.auth.getUser().timeout(
        const Duration(seconds: 8),
      );
      final user = verified.user;
      if (generation != _generation) return null;
      if (!_acceptPersistence) return null;
      if (user == null ||
          user.id != candidateId ||
          user.emailConfirmedAt == null) {
        throw const _NotAdmitted();
      }
      final admitted = await client
          .schema('dayora_api')
          .rpc('establish_account')
          .timeout(const Duration(seconds: 8));
      if (generation != _generation) return null;
      if (!_acceptPersistence) return null;
      // Anything but an answer of Dayora says nothing about the account.
      if (admitted is! Map) throw const FormatException('Unexpected answer');
      if (admitted['status'] != 'accepted' ||
          admitted['account_id'] != candidateId) {
        throw const _NotAdmitted();
      }
      await storage.setItem(key: 'eligibility', value: candidateId);
      if (generation != _generation) return null;
      _admitted = user;
      _online = true;
      return AccountAccess(candidateId);
    } on Object catch (error) {
      if (generation != _generation) return null;
      final now = client.auth.currentSession;
      // Confirming the password replaced the session during this check. The
      // refusal was meant for the old one.
      final replaced =
          used != null &&
          now != null &&
          now.accessToken != used &&
          now.user.id == candidateId;
      if (!replaced &&
          (error is _NotAdmitted || failureOf(error) == Failure.session)) {
        final end = SessionEnded(await _endReason(), account: candidateId);
        if (generation != _generation) return null;
        await _forget(end);
        unawaited(_revoke());
        throw end;
      }
      // Everything else says nothing about the account. Work on this device
      // goes on for an account that was admitted before.
      reportFailure('admission', error);
      _online = replaced;
      if (_acceptPersistence &&
          eligible == candidateId &&
          candidate.user.emailConfirmedAt != null) {
        _admitted ??= candidate.user;
        return AccountAccess(candidateId, online: replaced);
      }
      return null;
    }
  }

  /// Only what the server says. It can still be asked for as long as the last
  /// access token is valid.
  Future<String> _endReason() async {
    final session = client.auth.currentSession;
    if (session == null || session.isExpired) return expiredMessage;
    try {
      final state = await client
          .schema('dayora_api')
          .rpc('session_state')
          .timeout(const Duration(seconds: 4));
      if (state is! Map || state['status'] != 'revoked') return expiredMessage;
      return state['reason'] == 'password' ? passwordMessage : revokedMessage;
    } catch (_) {
      return expiredMessage;
    }
  }

  /// Removes everything that could open the account again on this device.
  Future<void> _forget([SessionEnded? end]) async {
    _acceptPersistence = false;
    ++_generation;
    _restore = null;
    _expectedAccount = null;
    _admitted = null;
    _end = end;
    await _writes.catchError((Object _) {});
    await storage.removeItem(key: 'eligibility');
    await storage.removeItem(key: 'auth-flow');
    await storage.removeItem(key: 'session');
    await storage.removeItem(key: 'recovery-restricted');
  }

  /// Ends the session on the server too, when it can be reached.
  Future<void> _revoke([SignOutScope scope = SignOutScope.local]) async {
    try {
      await client.auth
          .signOut(scope: scope)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // The local credential and admission markers were cleared before.
    }
  }

  void _accept() {
    _acceptPersistence = true;
    _end = null;
  }

  @override
  Future<void> login(String email, String password) => _signIn(
    () => client.auth.signInWithPassword(email: email, password: password),
  );

  @override
  Future<void> google() async {
    // Closing the chooser must leave everything as it was.
    final proof = await _google.choose();
    await _signIn(() => _exchange(proof));
  }

  Future<AuthResponse> _exchange(GoogleProof proof) =>
      client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: proof.token,
        nonce: proof.nonce,
      );

  Future<void> _signIn(Future<AuthResponse> Function() request) async {
    _accept();
    final generation = ++_generation;
    _restore = null;
    _expectedAccount = null;
    await storage.removeItem(key: 'eligibility');
    final AuthResponse response;
    try {
      response = await request().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      // A late answer must not sign anybody in.
      if (generation == _generation) _acceptPersistence = false;
      rethrow;
    }
    _expectedAccount = response.user?.id;
    await storage.removeItem(key: 'auth-flow');
    await storage.removeItem(key: 'recovery-restricted');
  }

  /// Records a request and sends it. The previous one stays valid when the new
  /// one could not be sent.
  Future<void> _request(
    String mode,
    String email,
    Future<void> Function(String? redirect) send,
  ) async {
    final previous = await storage.getItem(key: 'auth-flow');
    final redirect = await _begin(mode, email);
    try {
      await send(redirect).timeout(const Duration(seconds: 30));
    } catch (_) {
      if (previous == null) {
        await storage.removeItem(key: 'auth-flow');
      } else {
        await storage.setItem(key: 'auth-flow', value: previous);
      }
      rethrow;
    }
  }

  Future<String?> _begin(String mode, String email) async {
    final nonce = const Uuid().v4();
    await storage.setItem(
      key: 'auth-flow',
      value: jsonEncode({
        'mode': mode,
        'nonce': nonce,
        'email': email,
        'expires': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    );
    return environment.callbackOrigin
        ?.replace(
          path: DayoraEnvironment.callbackPath,
          queryParameters: {'intent': nonce},
        )
        .toString();
  }

  Future<Map<String, dynamic>?> _pending() async {
    final raw = await storage.getItem(key: 'auth-flow');
    if (raw == null) return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    if (data['expires'] is! int ||
        (data['expires'] as int) <= DateTime.now().millisecondsSinceEpoch) {
      return null;
    }
    return data;
  }

  @override
  Future<String?> pendingRecoveryEmail() async {
    final pending = await _pending();
    return pending?['mode'] == 'recover'
        ? (pending?['email'] as String?)
        : null;
  }

  @override
  Future<void> register(String name, String email, String password) {
    _accept();
    return _request(
      'verify',
      email,
      (redirect) => client.auth.signUp(
        email: email,
        password: password,
        emailRedirectTo: redirect,
        data: {'display_name': name},
      ),
    );
  }

  @override
  Future<void> resend(String email) => _request(
    'verify',
    email,
    (redirect) => client.auth.resend(
      type: OtpType.signup,
      email: email,
      emailRedirectTo: redirect,
    ),
  );

  @override
  Future<void> requestRecovery(String email) async {
    final open = client.auth.currentSession;
    await _request(
      'recover',
      email,
      (redirect) =>
          client.auth.resetPasswordForEmail(email, redirectTo: redirect),
    );
    if (open == null && _admitted == null) return;
    // The person was signed in. The recovery takes the place of that session.
    // Signing out normally would also remove the proof key of the new link.
    ++_generation;
    _restore = null;
    _admitted = null;
    await _writes.catchError((Object _) {});
    await storage.removeItem(key: 'eligibility');
    await storage.removeItem(key: 'session');
    if (open != null) await _endOnServer(open.accessToken);
  }

  /// Ends one session by its own token, through the supported logout endpoint.
  Future<void> _endOnServer(String token) async {
    try {
      await client.auth.admin
          .signOut(token, scope: SignOutScope.local)
          .timeout(const Duration(seconds: 5));
    } catch (error) {
      reportFailure('session end', error);
    }
  }

  /// Confirms who is there before a sensitive action. This starts a new
  /// session, so the one it replaces is ended. An account without a password
  /// chooses its Google account again.
  Future<void> reauthenticate(String account, String password) async {
    final address = email;
    final previous = client.auth.currentSession?.accessToken;
    if (address == null) throw const SessionEnded(expiredMessage);
    final AuthResponse result;
    if (hasPassword) {
      try {
        result = await client.auth
            .signInWithPassword(email: address, password: password)
            .timeout(const Duration(seconds: 30));
      } catch (error) {
        if (failureOf(error) == Failure.credentials) {
          throw const AuthNotice('Incorrect password. Please try again.');
        }
        rethrow;
      }
    } else {
      result = await confirmGoogle();
    }
    if (result.user?.id != account) {
      throw AuthNotice(
        hasPassword
            ? 'Use the password of the signed-in account.'
            : _otherGoogle,
      );
    }
    if (previous != null) await _endOnServer(previous);
  }

  static const _otherGoogle =
      'Choose the Google account that you use for Dayora.';

  /// Signs in again with the Google account that is already known. Another one
  /// is refused before the server could open or create an account for it.
  Future<AuthResponse> confirmGoogle() async {
    var known = _googleIds(_user);
    if (known.isEmpty && client.auth.currentSession != null) {
      final checked = await client.auth.getUser().timeout(
        const Duration(seconds: 15),
      );
      known = _googleIds(checked.user);
    }
    if (known.isEmpty) throw const SessionEnded(expiredMessage);
    final proof = await _google.choose();
    if (!known.contains(proof.account)) throw const AuthNotice(_otherGoogle);
    return _exchange(proof).timeout(const Duration(seconds: 30));
  }

  static Set<String> _googleIds(User? user) => {
    for (final identity in user?.identities ?? const <UserIdentity>[])
      if (identity.provider == 'google') identity.id,
  };

  /// Signs out every other device through Supabase Auth.
  ///
  /// Uses the endpoint directly: the client's own method hides a refusal, which
  /// would then look like success.
  Future<void> endOtherSessions() async {
    final token = client.auth.currentSession?.accessToken;
    if (token == null) throw const SessionEnded(expiredMessage);
    await client.auth.admin
        .signOut(token, scope: SignOutScope.others)
        .timeout(const Duration(seconds: 15));
  }

  @override
  Future<void> verify(
    String email,
    String code, {
    required bool recovery,
  }) async {
    final flow = await _pending();
    if (flow?['email'] != email ||
        flow?['mode'] != (recovery ? 'recover' : 'verify')) {
      throw AuthNotice(
        recovery
            ? 'This recovery request has expired. Request a new link to continue.'
            : 'This verification request has expired. Request a new code to continue.',
      );
    }
    _accept();
    if (recovery) {
      await storage.setItem(key: 'recovery-restricted', value: 'true');
    }
    await client.auth.verifyOTP(
      email: email,
      token: code,
      type: recovery ? OtpType.recovery : OtpType.signup,
    );
    if (!recovery) await storage.removeItem(key: 'auth-flow');
  }

  @override
  Future<bool> callback(Uri uri) async {
    final origin = environment.callbackOrigin;
    final flow = await _pending();
    final recovery = flow?['mode'] == 'recover';
    if (origin == null ||
        !validCallback(uri, origin, flow?['nonce'] as String?)) {
      // Nothing of the address is used apart from the refusal itself.
      if (recovery) throw const LinkExpired();
      throw const AuthNotice(
        'This link is invalid or has expired. Request a new one to continue.',
      );
    }
    // Consume before exchange. Recovery-only state survives process loss.
    if (recovery) {
      await storage.setItem(key: 'recovery-restricted', value: 'true');
      flow!['nonce'] = null;
      await storage.setItem(key: 'auth-flow', value: jsonEncode(flow));
    } else {
      await storage.removeItem(key: 'auth-flow');
    }
    _accept();
    final result = await client.auth.exchangeCodeForSession(
      uri.queryParameters['code']!,
    );
    if (recovery &&
        result.redirectType != 'recovery' &&
        result.redirectType != 'passwordRecovery') {
      await logout();
      throw const AuthNotice('This link cannot be used to reset the password.');
    }
    return recovery;
  }

  @visibleForTesting
  static bool validCallback(Uri uri, Uri origin, String? nonce) =>
      nonce != null &&
      uri.originOrNull == origin.originOrNull &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.path == DayoraEnvironment.callbackPath &&
      !uri.hasFragment &&
      uri.queryParametersAll.length == 2 &&
      uri.queryParametersAll['intent']?.length == 1 &&
      uri.queryParametersAll['code']?.length == 1 &&
      uri.queryParameters['intent'] == nonce &&
      (uri.queryParameters['code']?.isNotEmpty ?? false);

  @override
  Future<String?> updatePassword(String password) async {
    if (await pendingRecoveryEmail() == null) {
      throw const LinkExpired();
    }
    final changed = await client.auth
        .updateUser(UserAttributes(password: password))
        .timeout(const Duration(seconds: 30));
    // Dayora's server already refuses every session. This also ends them, with
    // their refresh tokens, at Supabase Auth.
    await _forget();
    await _revoke(SignOutScope.global);
    return changed.user?.id;
  }

  @override
  Future<void> logout() async {
    await _forget();
    await _revoke();
  }

  Future<void> dispose() async {
    _closed = true;
    await _subscription.cancel();
    await _events.close();
    await client.dispose();
  }
}

extension on Uri {
  String? get originOrNull => hasAuthority && scheme == 'https' ? origin : null;
}
