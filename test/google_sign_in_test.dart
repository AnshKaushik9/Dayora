import 'dart:convert';
import 'dart:io';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/core/failures.dart';
import 'package:dayora/features/auth/google_identity.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/auth/supabase_auth.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';

const owner = '00000000-0000-4000-8000-0000000000a1';
const stranger = '00000000-0000-4000-8000-0000000000b2';
const client =
    '123456789012-abcdefghijklmnopqrstuvwxyz012345.apps.googleusercontent.com';

class FakeChooser extends GoogleAccountChooser {
  FakeChooser() : super(client);
  Object? problem;
  String account = 'google-a';
  int asked = 0;
  bool ready = true;
  @override
  bool get configured => ready;
  @override
  Future<GoogleProof> choose() async {
    asked++;
    if (problem case final problem?) throw problem;
    return GoogleProof(account, 'token-of-$account', 'raw-nonce');
  }
}

/// The few answers of Supabase that signing in needs.
class FakeServer {
  FakeServer(this._server) {
    _server.listen(_answer);
  }
  static Future<FakeServer> start() async =>
      FakeServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final requests = <(String, Map<String, dynamic>)>[];
  List<String> providers = ['google'];
  String user = owner;
  (int, Map<String, Object?>)? refuse;
  int _issued = 0;

  Uri get origin => Uri.parse('http://127.0.0.1:${_server.port}');
  Future<void> close() => _server.close(force: true);
  Iterable<String> get paths => requests.map((request) => request.$1);

  Map<String, Object?> get _user => {
    'id': user,
    'aud': 'authenticated',
    'email': 'a@example.invalid',
    'email_confirmed_at': '2026-12-27T00:00:00Z',
    'created_at': '2026-12-27T00:00:00Z',
    'app_metadata': {'providers': providers},
    'user_metadata': {'full_name': 'Casey Example'},
    'identities': [
      for (final provider in providers)
        {
          'id': provider == 'google' ? 'google-a' : owner,
          'identity_id': owner,
          'user_id': user,
          'provider': provider,
          'identity_data': {'sub': 'google-a'},
        },
    ],
  };

  String _token() {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${part({'sub': user, 'exp': now + 3600, 'iat': now, 'jti': _issued++})}.'
        '${part('signature')}';
  }

  Future<void> _answer(HttpRequest request) async {
    final raw = await utf8.decodeStream(request);
    final path = request.uri.path;
    requests.add((
      '$path${request.uri.queryParameters['grant_type'] ?? ''}',
      switch (raw.isEmpty ? null : jsonDecode(raw)) {
        final Map<String, dynamic> body => body,
        _ => {},
      },
    ));
    final (status, body) = switch (path) {
      '/auth/v1/token' =>
        refuse ??
            (
              200,
              {
                'access_token': _token(),
                'refresh_token': 'refresh-$_issued',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': _user,
              },
            ),
      '/auth/v1/user' => (200, _user),
      '/rest/v1/rpc/establish_account' => (
        200,
        {'status': 'accepted', 'account_id': user},
      ),
      _ => (204, null),
    };
    request.response.statusCode = status;
    if (body != null) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
    }
    await request.response.close();
  }
}

/// Opening the workspace is not the subject here.
class _NoDatabase implements AccountDatabaseFactory {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('none');
}

void main() {
  late FakeServer server;
  late FakeChooser chooser;
  late SupabaseAccountGateway gateway;
  late SessionController session;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    server = await FakeServer.start();
    chooser = FakeChooser();
    gateway = SupabaseAccountGateway(
      DayoraEnvironment(server.origin, 'sb_publishable_test', null, true),
      google: chooser,
    );
    session = SessionController(gateway);
    await session.start();
  });
  tearDown(() async {
    session.dispose();
    await gateway.dispose();
    await server.close();
  });

  test('a chosen account is checked by the server and opens', () async {
    await session.google();
    expect(session.error, isNull);
    expect(session.signedIn, isTrue);
    expect(session.access!.id, owner);
    final body = server.requests.first.$2;
    expect(server.requests.first.$1, '/auth/v1/tokenid_token');
    expect(body['provider'], 'google');
    expect(body['id_token'], 'token-of-google-a');
    expect(body['nonce'], 'raw-nonce');
    expect(server.paths, contains('/rest/v1/rpc/establish_account'));
    expect(gateway.registeredName(owner), 'Casey Example');
    expect(gateway.registeredName(stranger), isNull);
  });

  test('closing the chooser changes nothing and shows no error', () async {
    chooser.problem = const SignInCancelled();
    await session.google();
    expect(session.phase, SessionPhase.signedOut);
    expect(session.error, isNull);
    expect(session.busy, isFalse);
    expect(server.requests, isEmpty);
  });

  test('a refused token opens nothing', () async {
    server.refuse = (
      400,
      {'error_code': 'validation_failed', 'msg': 'Unacceptable audience'},
    );
    await session.google();
    expect(session.signedIn, isFalse);
    expect(session.error, AuthStep.google.failed);
    expect(server.paths, isNot(contains('/rest/v1/rpc/establish_account')));
  });

  test('without a connection the reason is named', () async {
    await server.close();
    await session.google();
    expect(session.signedIn, isFalse);
    expect(session.error, offlineMessage);
  });

  test('switching accounts opens the other one only', () async {
    await session.google();
    await session.logout(switching: true);
    expect(session.access, isNull);
    server.user = stranger;
    chooser.account = 'google-b';
    await session.google();
    expect(session.access!.id, stranger);
  });

  test(
    'an account without a password confirms with the same Google account',
    () async {
      await session.google();
      expect(gateway.hasPassword, isFalse);
      server.requests.clear();

      chooser.account = 'google-b';
      await expectLater(
        gateway.reauthenticate(owner, ''),
        throwsA(isA<AuthNotice>()),
      );
      // Never sent: the server would open or create another account for it.
      expect(server.paths.where((path) => path.contains('token')), isEmpty);
      expect(gateway.client.auth.currentUser!.id, owner);

      chooser.account = 'google-a';
      await gateway.reauthenticate(owner, '');
      expect(server.paths, contains('/auth/v1/tokenid_token'));
      expect(server.paths, contains('/auth/v1/logout'));
    },
  );

  test('an account with a password confirms with the password', () async {
    server.providers = ['email', 'google'];
    await session.google();
    expect(gateway.hasPassword, isTrue);
    chooser.asked = 0;
    await gateway.reauthenticate(owner, 'a-long-password');
    expect(chooser.asked, 0);
    expect(server.paths, contains('/auth/v1/tokenpassword'));
  });

  test('the profile says whether this account uses Google', () async {
    final runtime = AccountRuntime(
      SessionController(null),
      gateway,
      _NoDatabase(),
    );
    // It shares the gateway, which tearDown closes.
    await session.login('a@example.invalid', 'irrelevant here');
    expect(runtime.googleState, 'Linked to this account');
    await session.logout();
    server.providers = ['email'];
    await session.login('a@example.invalid', 'irrelevant here');
    expect(session.signedIn, isTrue);
    expect(runtime.googleState, 'Not linked to this account');
    // A build without Google says nothing about it.
    chooser.ready = false;
    expect(runtime.googleState, isNull);
  });

  test('only a complete web client id turns the button on', () {
    expect(GoogleAccountChooser.validClient(client), isTrue);
    for (final wrong in [
      '',
      'abc',
      'GOCSPX-abcdefghijklmnopqrstuvwxyz',
      '$client/',
      client.replaceFirst('.googleusercontent.com', '.example.com'),
    ]) {
      expect(GoogleAccountChooser.validClient(wrong), isFalse, reason: wrong);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(GoogleAccountChooser(client).configured, isTrue);
    // A build without the setting.
    expect(GoogleAccountChooser().configured, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  test('failures of the chooser are told apart', () {
    AuthNotice notice(GoogleSignInExceptionCode code, [String? text]) =>
        GoogleAccountChooser.noticeFor(
          GoogleSignInException(code: code, description: text),
        );
    expect(notice(GoogleSignInExceptionCode.canceled), isA<SignInCancelled>());
    expect(
      notice(
        GoogleSignInExceptionCode.canceled,
        '[16] Account reauth failed.',
      ).message,
      contains('isn’t available'),
    );
    expect(
      notice(
        GoogleSignInExceptionCode.unknownError,
        'No credential available: x',
      ).message,
      contains('No Google account'),
    );
    expect(
      notice(GoogleSignInExceptionCode.clientConfigurationError).message,
      contains('isn’t available'),
    );
  });
}
