import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/features/updates/release.dart';
import 'package:dayora/features/updates/updater.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/devices.dart';
import 'support/fake_cloud.dart';
import 'support/releases.dart';

void main() {
  late Directory folder;
  late ReleaseServer server;
  late FakeAndroid android;
  late DateTime now;
  final open = <Updater>[];

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('dayora_updates_');
    server = await ReleaseServer.start();
    android = FakeAndroid(folder);
    now = DateTime.utc(2026, 12, 28, 12);
  });
  tearDown(() async {
    for (final updater in open) {
      updater.dispose();
    }
    open.clear();
    await server.stop();
    await folder.delete(recursive: true);
  });

  /// The app starts, or starts again with what is stored on the device.
  Future<Updater> launch({FakeAndroid? on, UpdateSource? source}) async {
    final updater = Updater(
      on ?? android,
      source ?? server.source,
      now: () => now,
      patience: const Duration(seconds: 2),
    );
    open.add(updater);
    await updater.start();
    return updater;
  }

  group('manifest', () {
    test('a complete one is read', () {
      final it = release(3, {'priority': 'required', 'reason': 'security'});
      expect(it.name, '1.0.3');
      expect(it.code, 3);
      expect(it.apk.host, 'github.com');
      expect(it.notes, hasLength(2));
      expect(it.reason, Cause.security);
    });

    test('an incomplete or foreign one is refused', () {
      final apk = manifestRow(3)['apk']! as Map<String, Object?>;
      for (final change in <Map<String, Object?>>[
        {'format': 2},
        {'applicationId': 'com.example.other'},
        {'channel': 'draft'},
        {'channel': 'prerelease'},
        {'versionName': '1.0.3-beta'},
        {'versionCode': 0},
        {'versionCode': '3'},
        {'minimumVersionCode': 4},
        {'priority': 'urgent'},
        {'priority': 'required'},
        {'reason': 'marketing'},
        {'expires': '2026-12-19T00:00:00Z'},
        {'expires': null},
        {'released': '2026-12-20'},
        {'notes': 'one text'},
        {
          'notes': ['x' * 301],
        },
        {'apk': null},
        {
          'apk': {...apk, 'size': 0},
        },
        {
          'apk': {...apk, 'sha256': 'A' * 64},
        },
        {
          'apk': {...apk, 'url': null},
        },
      ]) {
        expect(
          () => release(3, change),
          throwsA(anyOf(isA<FormatException>(), isA<Error>())),
          reason: '$change',
        );
      }
    });

    test('only an unexpired one can require an update', () {
      final from = DateTime.utc(2027), late = DateTime.utc(2027, 4);
      expect(release(3).priorityFor(1, from), Priority.optional);
      expect(
        release(3, {'priority': 'recommended'}).priorityFor(1, from),
        Priority.recommended,
      );
      final required = release(3, {
        'priority': 'required',
        'reason': 'security',
      });
      expect(required.priorityFor(1, from), Priority.required);
      expect(required.priorityFor(1, late), Priority.recommended);
      final left = release(3, {'minimumVersionCode': 2});
      expect(left.priorityFor(1, from), Priority.required);
      expect(left.priorityFor(2, from), Priority.optional);
      expect(left.reason, Cause.compatibility);
    });

    test('only the source and GitHub may deliver', () {
      const source = UpdateSource('https://github.com/x/y/z.json', 'key');
      bool trusts(String uri) => source.trusts(Uri.parse(uri));
      expect(source.configured, isTrue);
      expect(trusts('https://release-assets.githubusercontent.com/a'), isTrue);
      expect(trusts('https://github.com/x/y/releases'), isTrue);
      expect(trusts('http://github.com/x'), isFalse);
      expect(trusts('https://github.com:8443/x'), isFalse);
      expect(trusts('https://github.com@evil.example/x'), isFalse);
      expect(trusts('https://user@github.com/x'), isFalse);
      expect(trusts('https://github.com.evil.example/x'), isFalse);
      expect(trusts('http://127.0.0.1/x'), isFalse);
      for (final (address, key) in [
        ('', ''),
        ('https://github.com/x', ''),
        ('', 'key'),
        ('http://example.org/x', 'key'),
        ('no address', 'key'),
      ]) {
        expect(UpdateSource(address, key).configured, isFalse);
      }
      // As long as nothing is entered, this build has no source.
      expect(UpdateSource.app.configured, isFalse);
    });
  });

  group('check', () {
    test('the same or an older version is up to date', () async {
      server.publish(1);
      final updater = await launch();
      expect(updater.phase, UpdatePhase.upToDate);
      expect(updater.offer, isNull);
      expect(updater.checked, now);
      server.publish(3);
      final newer = await launch(on: FakeAndroid(folder, code: 4));
      expect(newer.offer, isNull);
      expect(newer.announces, isFalse);
    });

    test('version codes decide, not names', () async {
      server.publish(10, change: {'versionName': '1.0.10'});
      final updater = await launch(
        on: FakeAndroid(await folder.createTemp('nine'), code: 9),
      );
      expect(updater.phase, UpdatePhase.available);
      expect(updater.offer!.name, '1.0.10');
    });

    test('runs once a day, and at any time by hand', () async {
      server.publish(1);
      final updater = await launch();
      expect(server.requests, hasLength(1));
      now = now.add(const Duration(hours: 23));
      await updater.resumed();
      expect(server.requests, hasLength(1));
      await updater.check(manual: true);
      expect(server.requests, hasLength(2));
      now = now.add(const Duration(hours: 24));
      await updater.resumed();
      expect(server.requests, hasLength(3));
      // The time is remembered, and a clock that was set back is no excuse.
      await launch();
      expect(server.requests, hasLength(3));
      now = now.subtract(const Duration(days: 30));
      await launch();
      expect(server.requests, hasLength(4));
    });

    test('two at the same time are one request', () async {
      server.publish(2);
      final updater = await launch();
      await Future.wait([
        updater.check(manual: true),
        updater.check(manual: true),
        updater.resumed(),
      ]);
      expect(server.requests, hasLength(2));
    });

    test('a start without network goes on and tries again later', () async {
      server.publish(2);
      final source = server.source;
      await server.stop();
      final updater = await launch(source: source);
      expect(updater.phase, UpdatePhase.offline);
      expect(updater.checked, isNull);
      final told = <UpdatePhase>[];
      updater.addListener(() => told.add(updater.phase));
      now = now.add(const Duration(minutes: 29));
      await updater.resumed();
      expect(told, isEmpty);
      now = now.add(const Duration(minutes: 1));
      await updater.resumed();
      expect(told, [UpdatePhase.checking, UpdatePhase.offline]);
      // The second pause is twice as long.
      now = now.add(const Duration(minutes: 59));
      await updater.resumed();
      expect(told, hasLength(2));
    });

    test('without a source it never claims to be up to date', () async {
      final updater = await launch(source: const UpdateSource('', ''));
      expect(updater.phase, UpdatePhase.unavailable);
      expect(updater.problem, contains('no update source'));
      await updater.check(manual: true);
      expect(updater.phase, UpdatePhase.unavailable);
      expect(server.requests, isEmpty);
    });

    test('an invalid answer is no answer', () async {
      server.publish(2);
      final good = server.manifest;
      for (final (name, text) in [
        ('a sign-in page', '<html>Welcome to our Wi-Fi</html>'),
        ('nothing', ''),
        ('a list', '[]'),
        ('another format', good.replaceFirst('"format":1', '"format":9')),
        ('no signature', '{"format":1,"manifest":"e30="}'),
        ('too much', '$good${' ' * SignedManifest.largest}'),
        ('a draft', signed({...manifestRow(2), 'channel': 'draft'})),
      ]) {
        server.manifest = text;
        final updater = await launch(
          on: FakeAndroid(await folder.createTemp('invalid')),
        );
        expect(updater.phase, UpdatePhase.unavailable, reason: name);
        expect(updater.offer, isNull, reason: name);
        expect(updater.checked, isNull, reason: name);
      }
    });

    test('a manifest of another key is refused, also a changed one', () async {
      server.publish(2, key: 'someone else');
      expect((await launch()).phase, UpdatePhase.unavailable);
      server.publish(2);
      final row = jsonDecode(server.manifest) as Map<String, dynamic>;
      row['manifest'] = base64Encode(
        utf8.encode(jsonEncode({...manifestRow(9), 'priority': 'optional'})),
      );
      server.manifest = jsonEncode(row);
      final updater = await launch(
        on: FakeAndroid(await folder.createTemp('changed')),
      );
      expect(updater.phase, UpdatePhase.unavailable);
      expect(updater.offer, isNull);
    });

    test('a redirect to a foreign server is not followed', () async {
      final other = await ReleaseServer.start();
      addTearDown(other.stop);
      other.publish(2);
      server.special['/manifest'] = (request) async {
        request.response.statusCode = 302;
        request.response.headers.set('location', '${other.home}/manifest');
      };
      expect((await launch()).phase, UpdatePhase.unavailable);
      expect(other.requests, isEmpty);
      // Within the trusted ones it is.
      server
        ..publish(2)
        ..special['/manifest'] = (request) async {
          request.response.statusCode = 302;
          request.response.headers.set('location', '/moved');
        }
        ..special['/moved'] = (request) async {
          request.response.write(server.manifest);
        };
      final updater = await launch(
        on: FakeAndroid(await folder.createTemp('moved')),
      );
      expect(updater.phase, UpdatePhase.available);
    });

    test('a found version survives failures and older answers', () async {
      server.publish(3);
      final updater = await launch();
      expect(updater.offer!.code, 3);
      server.manifest = 'broken';
      await updater.check(manual: true);
      expect(updater.phase, UpdatePhase.unavailable);
      expect(updater.offer!.code, 3);
      server.publish(2);
      await updater.check(manual: true);
      expect(updater.phase, UpdatePhase.available);
      expect(updater.offer!.code, 3);
      // After a restart it is known without a request.
      server.requests.clear();
      expect((await launch()).offer!.code, 3);
      expect(server.requests, isEmpty);
    });

    test('a changed record on the device means nothing', () async {
      server.publish(3);
      await launch();
      final records = jsonDecode(await android.records.readAsString()) as Map;
      records['manifest'] = signed(manifestRow(9), key: 'someone else');
      await android.records.writeAsString(jsonEncode(records));
      expect((await launch()).offer, isNull);
      await android.records.writeAsString('not even JSON');
      expect((await launch()).offer!.code, 3);
    });

    test('a version for a newer Android is only mentioned', () async {
      server.publish(
        2,
        apk: {'minimumSdk': 37},
        change: {'minimumVersionCode': 2},
      );
      // The change above replaces nothing of the package.
      final updater = await launch();
      expect(updater.offer, isNotNull);
      expect(updater.supported, isFalse);
      expect(updater.problem, contains('newer version of Android'));
      expect(updater.announces, isFalse);
      expect(updater.holdsSync, isFalse);
      await updater.download();
      expect(server.requests, ['/manifest']);
    });
  });

  group('offer', () {
    test('opens by itself once, then stays quiet for days', () async {
      for (final (change, days) in [
        (<String, Object?>{}, 7),
        ({'priority': 'recommended'}, 2),
        ({'priority': 'required', 'reason': 'security'}, 1),
      ]) {
        final phone = FakeAndroid(await folder.createTemp('quiet'));
        final start = now;
        server.publish(2, change: change);
        final updater = await launch(on: phone);
        expect(updater.announces, isTrue);
        await updater.told();
        expect(updater.announces, isFalse);
        expect((await launch(on: phone)).announces, isFalse);
        now = now.add(Duration(days: days) - const Duration(minutes: 1));
        expect((await launch(on: phone)).announces, isFalse, reason: '$days');
        now = now.add(const Duration(minutes: 1));
        expect((await launch(on: phone)).announces, isTrue, reason: '$days');
        // Another version is news again.
        await updater.told();
        server.publish(3, change: change);
        await updater.check(manual: true);
        expect(updater.announces, isTrue);
        now = start;
      }
    });

    test('only a valid need for compatibility holds the sync', () async {
      server.publish(2, change: {'priority': 'required', 'reason': 'security'});
      final updater = await launch();
      expect(updater.priority, Priority.required);
      expect(updater.holdsSync, isFalse);
      server.publish(2, change: {'minimumVersionCode': 2});
      await updater.check(manual: true);
      expect(updater.holdsSync, isTrue);
      // The server of the updates is gone. What it asked for ends by itself.
      await server.stop();
      await updater.check(manual: true);
      expect(updater.holdsSync, isTrue);
      now = DateTime.utc(2027, 3, 20);
      expect(updater.holdsSync, isFalse);
      expect(updater.priority, Priority.recommended);
    });

    test('a held sync keeps every change for later', () async {
      final cloud = FakeCloud('owner');
      final device = Installation(cloud);
      addTearDown(device.store.closeScope);
      await device.sync();
      final id = await createNote(device.store, title: 'Title', body: 'Body');
      final held = SyncWorker(
        device.store,
        (_, _) async => throw AccountRuntime.updateFirst,
      );
      await held.run(force: true);
      expect(held.status, AccountRuntime.updateFirst.message);
      expect(await device.store.read(NoteKey('note', id)), isNotNull);
      expect((await device.store.syncWork()).waiting, isNotEmpty);
      await device.sync();
      expect((await device.store.syncWork()).waiting, isEmpty);
    });
  });

  group('download', () {
    Future<Updater> offered({FakeAndroid? on}) async {
      server.publish(2);
      final updater = await launch(on: on);
      server.requests.clear();
      return updater;
    }

    test('starts only when asked, shows progress and is verified', () async {
      final updater = await offered();
      expect(await Directory('${folder.path}/downloads').exists(), isFalse);
      final seen = <int>{};
      updater.addListener(() => seen.add(updater.received));
      await updater.download();
      expect(updater.phase, UpdatePhase.ready);
      expect(seen.length, greaterThan(2));
      expect(
        await android.file('2.apk').readAsBytes(),
        orderedEquals(server.package),
      );
      expect(server.requests, ['/v2/Dayora.apk']);
      // It is there already, also after a restart.
      await updater.download();
      expect((await launch()).phase, UpdatePhase.ready);
      expect(server.requests, hasLength(1));
    });

    test('two at the same time are one', () async {
      final updater = await offered();
      await Future.wait([updater.download(), updater.download()]);
      expect(server.requests, hasLength(1));
      expect(updater.phase, UpdatePhase.ready);
    });

    test('a wrong file is removed and never installed', () async {
      final updater = await offered();
      server.package[1000] ^= 1;
      await updater.download();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.problem, contains('couldn’t be verified'));
      expect(await android.file('2.apk').exists(), isFalse);
      expect(await android.file('2.part').exists(), isFalse);
      await updater.install();
      expect(android.installs, 0);
      expect(updater.installable, isFalse);
      server.package[1000] ^= 1;
      await updater.download();
      expect(updater.phase, UpdatePhase.ready);
    });

    test('a file of another length is not even stored', () async {
      final updater = await offered();
      server.package = server.package.sublist(1);
      await updater.download();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.received, 0);
    });

    test('a package that Android refuses is removed', () async {
      for (final reason in [
        'package',
        'certificate',
        'older',
        'version',
        'android',
        'unreadable',
      ]) {
        final phone = FakeAndroid(await folder.createTemp('refused'))
          ..wrong = reason;
        final updater = await offered(on: phone);
        await updater.download();
        expect(updater.phase, UpdatePhase.failed, reason: reason);
        expect(updater.installable, isFalse, reason: reason);
        expect(await phone.file('2.apk').exists(), isFalse, reason: reason);
      }
    });

    test('cancelling stops it and leaves nothing behind', () async {
      final updater = await offered();
      final release = Completer<void>();
      server.special['/v2/Dayora.apk'] = (request) async {
        server.serve(request, 100 * 1000);
        await request.response.flush();
        await release.future;
      };
      final running = updater.download();
      while (updater.received < 90 * 1000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      updater.cancelDownload();
      await running;
      release.complete();
      expect(updater.phase, UpdatePhase.available);
      expect(updater.received, 0);
      expect(await android.file('2.part').exists(), isFalse);
    });

    test('an interrupted one goes on where it stopped', () async {
      final updater = await offered();
      server.special['/v2/Dayora.apk'] = (request) async {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write(
          'HTTP/1.1 200 OK\r\ncontent-length: ${server.package.length}\r\n\r\n',
        );
        socket.add(server.package.sublist(0, 150 * 1000));
        await socket.flush();
        socket.destroy();
      };
      await updater.download();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.problem, contains('interrupted'));
      final there = await android.file('2.part').length();
      expect(there, greaterThan(0));
      server.special.clear();
      // Even after a restart. Nothing starts by itself.
      final again = await launch();
      expect(again.phase, UpdatePhase.available);
      expect(server.requests, hasLength(1));
      await again.download();
      expect(again.phase, UpdatePhase.ready);
      expect(server.requests.last, '/v2/Dayora.apk bytes=$there-');
    });

    test('a silent server is an interruption', () async {
      final updater = await offered();
      final release = Completer<void>();
      server.special['/v2/Dayora.apk'] = (request) async {
        server.serve(request, 100 * 1000);
        await request.response.flush();
        await release.future;
      };
      await updater.download();
      release.complete();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.problem, contains('interrupted'));
    });

    test('a missing file on the server is said as such', () async {
      final updater = await offered();
      server.special['/v2/Dayora.apk'] = (request) async {
        request.response.statusCode = 404;
      };
      await updater.download();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.problem, contains('from its source'));
    });

    test('without enough storage nothing is loaded', () async {
      final updater = await offered();
      android.space = 20 * 1000 * 1000;
      await updater.download();
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.problem, contains('Free up about 14 MB'));
      expect(server.requests, isEmpty);
      android.space = 1 << 40;
      await updater.download();
      expect(updater.phase, UpdatePhase.ready);
    });

    test('a newer version or the finished update clears old files', () async {
      final updater = await offered();
      await updater.download();
      server.publish(3);
      await updater.check(manual: true);
      expect(updater.phase, UpdatePhase.available);
      expect(await android.file('2.apk').exists(), isFalse);
      await updater.download();
      expect(await android.file('3.apk').exists(), isTrue);
      final updated = await launch(on: FakeAndroid(folder, code: 3));
      expect(updated.offer, isNull);
      expect(await android.file('3.apk').exists(), isFalse);
    });
  });

  group('installation', () {
    Future<Updater> ready() async {
      server.publish(2);
      final updater = await launch();
      await updater.download();
      expect(updater.phase, UpdatePhase.ready);
      return updater;
    }

    test('Android decides, and a no changes nothing', () async {
      final updater = await ready();
      await updater.install();
      expect(updater.phase, UpdatePhase.installing);
      await updater.install();
      expect(android.installs, 1);
      android.answer!('cancelled');
      expect(updater.phase, UpdatePhase.cancelled);
      expect(updater.installable, isTrue);
      await updater.install();
      android.answer!('blocked');
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.installable, isTrue);
      await updater.install();
      final refused = Completer<void>();
      updater.addListener(() {
        if (!updater.phase.busy && !refused.isCompleted) refused.complete();
      });
      android.answer!('certificate');
      // The refused file is removed first.
      await refused.future;
      expect(updater.phase, UpdatePhase.failed);
      expect(updater.installable, isFalse);
    });

    test('the package is verified once more before Android gets it', () async {
      final updater = await ready();
      await android.file('2.apk').writeAsBytes(server.package.sublist(5));
      await updater.install();
      expect(updater.phase, UpdatePhase.failed);
      expect(await android.file('2.apk').exists(), isFalse);
    });

    test('the permission is asked for once, when it is needed', () async {
      android.permission = false;
      final updater = await ready();
      expect(updater.needsPermission, isFalse);
      await updater.install();
      expect(updater.needsPermission, isTrue);
      expect(android.asked, 0);
      await updater.openPermission();
      expect(android.asked, 1);
      // Refused: said, and not asked again.
      await updater.resumed();
      expect(updater.needsPermission, isFalse);
      expect(updater.problem, contains('isn’t allowed'));
      await updater.resumed();
      expect(android.asked, 1);
      expect(android.installs, 0);
      // Allowed the next time: it goes on by itself.
      await updater.install();
      await updater.openPermission();
      android.permission = true;
      await updater.resumed();
      expect(android.installs, 1);
      expect(updater.phase, UpdatePhase.installing);
    });

    test('a start after the permission offers the installation', () async {
      android.permission = false;
      final updater = await ready();
      await updater.told();
      await updater.install();
      await updater.openPermission();
      // Android ends the process when this permission changes.
      android.permission = true;
      final again = await launch();
      expect(again.phase, UpdatePhase.ready);
      expect(again.announces, isTrue);
      await again.told();
      expect(again.announces, isFalse);
    });
  });
}
