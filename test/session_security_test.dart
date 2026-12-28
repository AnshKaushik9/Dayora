import 'dart:convert';
import 'dart:io';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/core/failures.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/auth/supabase_auth.dart';
import 'package:dayora/features/devices/sessions.dart';
import 'package:dayora/features/devices/sessions_page.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';
import 'support/fake_cloud.dart';
import 'support/fake_sessions.dart';
import 'support/pages.dart';

const capture = bool.fromEnvironment('DAYORA_CAPTURE');

/// Supabase Auth and Dayora's server, as far as sessions need them.
class Server {
  Server(this._server) {
    _server.listen(_answer);
  }
  static Future<Server> start() async =>
      Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  final HttpServer _server;
  final requests = <(String, Map<String, dynamic>)>[];
  final rpc = <String, (int, Object?)>{};

  /// What the server says about sessions that it no longer accepts.
  Map<String, Object?>? ended;
  int life = 3600, issued = 0;
  bool reachable = true;

  Uri get origin => Uri.parse('http://127.0.0.1:${_server.port}');
  Future<void> close() => _server.close(force: true);
  List<Map<String, dynamic>> calls(String path) => [
    for (final (name, body) in requests)
      if (name == path) body,
  ];

  final _user = {
    'id': testOwner,
    'aud': 'authenticated',
    'email': 'a@example.invalid',
    'email_confirmed_at': '2026-12-27T00:00:00Z',
    'created_at': '2026-12-27T00:00:00Z',
    'app_metadata': {
      'providers': ['email'],
    },
    'user_metadata': <String, Object?>{},
    'identities': <Object?>[],
  };

  Map<String, Object?> _session() {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return {
      'access_token':
          '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
          '${part({'sub': testOwner, 'exp': now + life, 'iat': now, 'jti': issued++})}.'
          '${part('signature')}',
      'refresh_token': 'refresh-$issued',
      'token_type': 'bearer',
      'expires_in': life,
      'user': _user,
    };
  }

  Future<void> _answer(HttpRequest request) async {
    final String raw;
    try {
      raw = await utf8.decodeStream(request);
    } on HttpException {
      return; // Dayora was closed before it had sent everything.
    }
    final path = request.uri.path.replaceFirst('/rest/v1/rpc/', '');
    final query = request.uri.queryParameters;
    final grant = query['grant_type'] ?? query['scope'];
    final name = grant == null ? path : '$path:$grant';
    requests.add((
      name,
      (raw.isEmpty ? null : jsonDecode(raw)) as Map<String, dynamic>? ?? {},
    ));
    final gone = ended != null;
    final (status, body) = switch (name) {
      _ when !reachable => (503, <String, Object?>{}),
      '/auth/v1/token:refresh_token' when gone => (
        400,
        {
          'code': 400,
          'error_code': 'refresh_token_not_found',
          'msg': 'Not found',
        },
      ),
      '/auth/v1/token:refresh_token' ||
      '/auth/v1/token:password' ||
      '/auth/v1/verify' => (200, _session()),
      '/auth/v1/user' when gone => (
        403,
        {'code': 403, 'error_code': 'session_not_found', 'msg': 'Not found'},
      ),
      '/auth/v1/user' => (200, _user),
      '/auth/v1/recover' => (200, <String, Object?>{}),
      'session_state' => (200, ended ?? {'status': 'active'}),
      'establish_account' => (
        200,
        {'status': 'accepted', 'account_id': testOwner},
      ),
      _ when rpc.containsKey(name) => rpc[name]!,
      _ when name.startsWith('/auth/v1/logout') => (204, null),
      _ => (503, <String, Object?>{}),
    };
    request.response.statusCode = status;
    if (body != null) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
    }
    await request.response.close();
  }
}

/// Keeps each account in a file, as on a phone.
class Files implements AccountDatabaseFactory {
  Files(this.folder);
  final Directory folder;
  File of(String owner) => File('${folder.path}/$owner.sqlite');
  @override
  Future<AccountDatabase> open(String project, String owner) async =>
      AccountDatabase(NativeDatabase(of(owner)), owner);
  @override
  Future<void> erase(String project, String owner) => forget(project, owner);
  @override
  Future<void> forget(String project, String owner) async =>
      of(owner).existsSync() ? of(owner).deleteSync() : null;
  @override
  Future<Directory?> images(String project, String owner) async => null;
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const private = MethodChannel('dayora/private_storage');
  const schedules = MethodChannel('dayora/schedules/v1');

  group('session', () {
    late Server server;
    late Directory folder;
    late Files files;
    late SupabaseAccountGateway gateway;
    late SessionController session;
    late AccountRuntime runtime;
    late List<String> native;

    Future<void> until(bool Function() done, [String? what]) async {
      final limit = DateTime.now().add(const Duration(seconds: 8));
      while (!done()) {
        if (DateTime.now().isAfter(limit)) fail(what ?? 'nothing happened');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    void install() {
      gateway = SupabaseAccountGateway(
        DayoraEnvironment(server.origin, 'key', null, true),
      );
      session = SessionController(gateway);
      runtime = AccountRuntime(session, gateway, files);
    }

    setUp(() async {
      HttpOverrides.global = null;
      FlutterSecureStorage.setMockInitialValues({});
      native = [];
      FakePhone.next(FakePhone('phone', name: 'Realme RMX2103'));
      messenger
        ..setMockMethodCallHandler(schedules, (call) async {
          // The phone gives up its alarms when it belongs to no account.
          if (call.method == 'bind') {
            final fields = jsonDecode(call.arguments as String) as Map;
            native.add(fields['owner'] as String);
          }
          return FakePhone.handle(call);
        })
        ..setMockMethodCallHandler(
          private,
          (call) async => switch (call.method) {
            'deviceInfo' => {
              'name': 'Realme RMX2103',
              'label': 'Kitchen phone',
              'kind': 'phone',
              'os': 'Android 11',
              'app': '0.1.0',
            },
            'countryName' => call.arguments == 'IN' ? 'India' : null,
            _ => null,
          },
        );
      server = await Server.start();
      server.rpc['register_session'] = (200, {'status': 'accepted'});
      folder = await Directory.systemTemp.createTemp('dayora-session');
      files = Files(folder);
      install();
    });
    tearDown(() async {
      runtime.dispose();
      session.dispose();
      await server.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    });

    Future<void> signIn() async {
      await session.login('a@example.invalid', 'password-1');
      expect(session.error, isNull);
      await until(() => runtime.store != null && runtime.sync != null);
      await until(() => server.calls('register_session').isNotEmpty);
    }

    Future<String?> stored(String key) => gateway.storage.getItem(key: key);
    bool copy() => files.of(testOwner).existsSync();

    test('a password changed elsewhere closes the account here', () async {
      await signIn();
      expect(copy(), isTrue);
      final neighbour = files.of('another-account')
        ..writeAsStringSync('theirs');
      native.clear();
      server.ended = {'status': 'revoked', 'reason': 'password'};
      await runtime.resume();
      expect(session.signedIn, isFalse);
      expect(
        session.ended,
        'Your password has been changed. Please sign in again to continue.',
      );
      expect(session.entry, '/auth/login');
      expect(runtime.store, isNull);
      expect(runtime.sync, isNull);
      expect(await stored('session'), isNull);
      expect(await stored('eligibility'), isNull);
      await until(() => !copy(), 'the synchronized copy stayed');
      expect(neighbour.readAsStringSync(), 'theirs');
      expect(native, [''], reason: 'the alarms of the account are withdrawn');
      // It comes back with a new sign-in.
      server.ended = null;
      await signIn();
      expect(copy(), isTrue);
    });

    test('changes that were not sent survive a new password', () async {
      await signIn();
      final note = await createNote(runtime.store!, title: 'Only here');
      server.ended = {'status': 'revoked', 'reason': 'password'};
      await runtime.resume();
      expect(session.signedIn, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(copy(), isTrue);
      server.ended = null;
      await signIn();
      final kept = await runtime.store!.read(NoteKey('note', note));
      expect(kept!['title'], 'Only here');
      expect(await runtime.store!.outstanding(), greaterThan(0));
    });

    test('an offline device is ended once it is connected again', () async {
      await signIn();
      server
        ..ended = {'status': 'revoked', 'reason': 'password'}
        ..reachable = false;
      await runtime.resume();
      expect(session.signedIn, isTrue, reason: 'nobody can tell it offline');
      expect(session.access!.online, isFalse);
      expect(copy(), isTrue);
      server.reachable = true;
      await runtime.resume();
      expect(session.signedIn, isFalse);
      expect(session.ended, passwordMessage);
      await until(() => !copy());
    });

    // Android restarts the open app after an update and reports it as resumed
    // while the first check is still running.
    for (final connected in [true, false]) {
      test('coming to the front during the start keeps the alarms, '
          '${connected ? 'connected' : 'offline'}', () async {
        await signIn();
        runtime.dispose();
        session.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        server.reachable = connected;
        install();
        native.clear();
        final started = runtime.start();
        final resumed = [for (var i = 0; i < 3; i++) runtime.resume()];
        await started;
        await Future.wait(resumed);
        await until(() => runtime.store != null && runtime.sync != null);
        expect(session.signedIn, isTrue);
        expect(session.access!.online, connected);
        expect(native, [testOwner], reason: 'the alarms were withdrawn');
      });
    }

    test('coming to the front during the start still finds the end', () async {
      await signIn();
      runtime.dispose();
      session.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      server.ended = {'status': 'revoked', 'reason': 'password'};
      install();
      native.clear();
      final started = runtime.start();
      final resumed = [for (var i = 0; i < 3; i++) runtime.resume()];
      await started;
      expect(session.phase, SessionPhase.signedOut);
      expect(native, [''], reason: 'the alarms of the account are withdrawn');
      await Future.wait(resumed);
      expect(runtime.store, isNull);
    });

    test('a change while Dayora was closed is found at the start', () async {
      await signIn();
      runtime.dispose();
      session.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      server.ended = {'status': 'revoked', 'reason': 'password'};
      install();
      await session.start();
      // Reading the stored session starts a second check, which decides.
      expect(session.signedIn, isFalse);
      await until(() => session.phase != SessionPhase.starting);
      expect(session.phase, SessionPhase.signedOut);
      expect(session.ended, passwordMessage);
      expect(session.entry, '/auth/login');
      expect(runtime.store, isNull);
      await until(() => !copy(), 'the synchronized copy stayed');
    });

    test('after its access ran out it only knows that it ended', () async {
      server.life = 1;
      await session.login('a@example.invalid', 'password-1');
      server
        ..life = 3600
        ..ended = {'status': 'revoked', 'reason': 'password'};
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      // Dayora is started again, which reads the stored session.
      runtime.dispose();
      session.dispose();
      install();
      await session.start();
      expect(session.signedIn, isFalse);
      expect(session.ended ?? expiredMessage, contains('password was changed'));
      expect(await stored('session'), isNull);
    });

    test('ending a single device keeps its own message', () async {
      await signIn();
      server.ended = {'status': 'revoked'};
      await runtime.resume();
      expect(session.ended, revokedMessage);
      expect(session.signedIn, isFalse);
    });

    test('changing it here ends every session at Supabase Auth', () async {
      await signIn();
      // Reset password in Settings and Forgot password are the same steps.
      await session.forgot('a@example.invalid');
      expect(runtime.store, isNull);
      await session.confirm('123456', recovery: true);
      expect(session.error, isNull);
      expect(session.phase, SessionPhase.reset);
      expect(session.signedIn, isFalse);
      await session.reset('new-password-1');
      expect(session.error, isNull);
      expect(session.message, passwordMessage);
      expect(session.phase, SessionPhase.signedOut);
      expect(session.entry, '/auth/login');
      expect(server.calls('/auth/v1/logout:global'), hasLength(1));
      expect(await stored('session'), isNull);
      await until(() => !copy());
    });

    test('a device names itself with a secret that stays the same', () async {
      await signIn();
      final first = server.calls('register_session').last;
      expect(first['p_name'], 'Realme RMX2103');
      expect(first['p_label'], 'Kitchen phone');
      expect(first['p_os'], 'Android 11');
      expect(first['p_proof'], hasLength(43));
      expect(first['p_device'], 'phone');
      final before = server.calls('register_session').length;
      await runtime.announceSession();
      await runtime.announceSession();
      expect(server.calls('register_session'), hasLength(before));
      await session.logout();
      await session.login('a@example.invalid', 'password-1');
      await until(() => server.calls('register_session').length > before);
      expect(
        server.calls('register_session').last['p_proof'],
        first['p_proof'],
      );
    });

    test('an older server still gets the name', () async {
      server.rpc['register_session'] = (
        404,
        {'code': 'PGRST202', 'message': 'Not found'},
      );
      await signIn();
      await until(() => server.calls('register_session').length > 1);
      expect(
        server.calls('register_session').last.keys,
        isNot(contains('p_proof')),
      );
      expect(server.calls('register_session').last['p_name'], 'Realme RMX2103');
    });

    test('the list names countries and leaves out unknown ones', () async {
      await signIn();
      server.rpc['list_sessions'] = (
        200,
        {
          'status': 'accepted',
          'sessions': [
            {'id': '1', 'current': true, 'country': 'IN', 'label': 'Kitchen'},
            {'id': '2', 'current': false, 'country': 'QQ'},
            {'id': '3', 'current': false},
          ],
        },
      );
      final sessions = await runtime.sessions!.list();
      expect([for (final s in sessions) s.location], ['India', null, null]);
      expect(sessions.first.label, 'Kitchen');
    });
  });

  group('Active sessions', () {
    prepare();

    Future<void> page(
      WidgetTester t,
      List<DeviceSession> sessions, {
      Palette palette = Palette.light,
    }) async {
      final store = AccountStore(
        await MemoryAccountFactory().open('fixture', testOwner),
      );
      for (final (kind, id, body) in <(String, String, Document)>[
        ('device', 'a', {'active': true, 'applied': '1', 'ready': true}),
        ('device', 'b', {'active': false, 'applied': '1', 'ready': true}),
        ('assignment', testOwner, {'device': 'a', 'version': '1'}),
      ]) {
        await store.put('records', NoteKey(kind, id), {'id': id, ...body});
      }
      final session = SessionController(null)
        ..phase = SessionPhase.ready
        ..access = const AccountAccess(testOwner);
      final runtime = SessionsRuntime(session, sessions)..store = store;
      addTearDown(runtime.dispose);
      await t.pumpWidget(
        RepaintBoundary(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dayoraTheme(palette),
            home: Scaffold(body: SessionsPage(runtime, store)),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    final time = DateTime(2026, 12, 27, 21, 1);
    final all = [
      DeviceSession(
        id: '1',
        current: true,
        device: 'a',
        name: 'Motorola edge 70 fusion',
        label: 'Work phone',
        os: 'Android 17',
        app: '0.1.0',
        location: 'India',
        signedIn: time,
        lastActive: time,
      ),
      DeviceSession(
        id: '2',
        current: false,
        device: 'b',
        name: 'Realme RMX2103',
        os: 'Android 11',
        app: '0.1.0',
        signedIn: time,
        lastActive: time,
      ),
      DeviceSession(id: '3', current: false, device: 'a', name: 'Motorola'),
      const DeviceSession(id: '4', current: false),
    ];
    Finder inside(String name, Finder what) => find.descendant(
      of: find.ancestor(
        of: find.text(name),
        matching: find.byType(SurfaceCard),
      ),
      matching: what,
    );

    testWidgets('shows what is known about each session', (t) async {
      shape(t, const Size(393, 1800));
      await page(t, all);
      for (final text in [
        'This device',
        'Active now',
        'Primary alarm device',
        'Delivery enabled',
        'Motorola edge 70 fusion',
        'Android 17 · Dayora 0.1.0',
        'India (approximate location)',
        'Signed in Sun, Dec 27, 9:01 PM',
        'Last active Sun, Dec 27, 9:01 PM',
      ]) {
        expect(
          inside('Work phone', find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      for (final text in [
        'Signed in',
        'Delivery disabled',
        'Android 11 · Dayora 0.1.0',
        'Location unavailable',
      ]) {
        expect(
          inside('Realme RMX2103', find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      expect(inside('Realme RMX2103', find.text('This device')), findsNothing);
      expect(
        inside('Motorola', find.text('Another sign-in on this device')),
        findsOneWidget,
      );
      expect(find.textContaining('Another sign-in'), findsOneWidget);
      expect(
        inside('Unknown device', find.text('Device details unavailable')),
        findsOneWidget,
      );
      expect(find.text('This device'), findsOneWidget);
    });

    for (final palette in Palette.values) {
      testWidgets('${palette.name} fits a small screen and large text', (
        t,
      ) async {
        shape(t, const Size(320, 568), 2);
        await page(t, all, palette: palette);
        expect(t.takeException(), isNull);
        await t.drag(find.byType(Scrollable).first, const Offset(0, -900));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        if (capture) {
          await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          t.platformDispatcher.textScaleFactorTestValue = 1;
          t.view.physicalSize = const Size(393, 1000);
          await t.pumpAndSettle();
          await snap(t, 'sessions-${palette.name}');
        }
      });
    }
  });
}
