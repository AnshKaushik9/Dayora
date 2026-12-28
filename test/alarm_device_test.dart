import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/devices/alarm_device.dart';
import 'package:dayora/features/devices/devices_page.dart';
import 'package:dayora/features/devices/sessions.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/shared/controls.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';
import 'support/fake_cloud.dart';
import 'support/fake_sessions.dart';
import 'support/pages.dart';

const capture = bool.fromEnvironment('DAYORA_CAPTURE');

/// One installation: its phone, its own database, engine and connection.
class Device {
  Device(this.cloud, this.phone);
  final FakeCloud cloud;
  final FakePhone phone;
  late AccountStore store = AccountStore(db);
  late final db = AccountDatabase(NativeDatabase.memory(), cloud.owner);
  late Schedules engine;
  late SyncWorker worker;
  bool online = true;

  Future<void> open() async {
    FakePhone.next(phone);
    engine = Schedules(store);
    await engine.start();
    worker = SyncWorker(store, (name, params) {
      if (!online) throw StateError('offline');
      return cloud.call(name, params);
    });
    await settle();
  }

  Future<void> sync() async {
    await worker.run(force: true);
    await settle();
  }

  bool get rings => phone.alarms.containsKey('alarm');
  bool get reminds => phone.alarms.containsKey('reminder');
  Future<Document?> registration(String id) =>
      store.read(NoteKey('device', id));
}

/// Waits until no phone is asked anything more.
Future<void> settle() async {
  int before;
  do {
    before = FakePhone.calls;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  } while (FakePhone.calls != before);
}

Document row(String type) => {
  'id': type,
  'type': type,
  'title': 'Synthetic $type',
  'anchor': '2027-01-01T08:00',
  'zone': 'UTC',
  'repeat': 'DAILY',
  'days': <int>[],
  'enabled': true,
};

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  // Each phone has its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  void phones() {
    messenger
      ..setMockMethodCallHandler(
        const MethodChannel('dayora/schedules/v1'),
        FakePhone.handle,
      )
      ..setMockMethodCallHandler(
        const MethodChannel('dayora/private_storage'),
        FakePhone.storage,
      );
  }

  group('transfer', () {
    late FakeCloud cloud;
    late Device a, b, c;
    late List<Device> all;

    Future<void> everyone([int rounds = 2]) async {
      for (var i = 0; i < rounds; i++) {
        for (final device in all) {
          if (device.online) await device.sync();
        }
      }
    }

    Future<AlarmDevice?> choice(Device d) => AlarmDevice.read(d.store);
    Future<bool> confirmedOn(Device seenBy, Device chosen) async {
      final now = await choice(seenBy);
      return now?.device == chosen.phone.id &&
          now!.confirmed(await seenBy.registration(chosen.phone.id));
    }

    setUp(() async {
      phones();
      cloud = FakeCloud('owner');
      a = Device(cloud, FakePhone('a', name: 'Phone A'));
      b = Device(cloud, FakePhone('b', name: 'Phone B'));
      c = Device(cloud, FakePhone('c', name: 'Tablet C'));
      all = [a, b, c];
      for (final device in all) {
        await device.open();
      }
      await Schedules.save(a.store, row('alarm'));
      await Schedules.save(a.store, row('reminder'));
      await everyone();
      await AlarmDevice.choose(a.store, 'a');
      await everyone(3);
      expect([a.rings, b.rings, c.rings], [true, false, false]);
    });
    tearDown(() async {
      await settle();
      for (final device in all) {
        if (device.store.active) await device.store.closeScope();
      }
    });

    test('goes both ways, from any device, and keeps reminders', () async {
      expect((await c.registration('a'))!['name'], 'Phone A');
      for (final (chooser, target) in [
        (a, b),
        (b, a),
        (c, b),
        (a, c),
        (c, a),
      ]) {
        await AlarmDevice.choose(chooser.store, target.phone.id);
        // Choice, confirmation, release, and the news of the release.
        await everyone(5);
        for (final device in all) {
          expect(
            device.rings,
            device == target,
            reason: '${device.phone.name} after choosing ${target.phone.name}',
          );
          expect(device.engine.primary, device == target);
          expect(await confirmedOn(device, target), isTrue);
          expect(device.reminds, isTrue, reason: 'reminders stay everywhere');
          expect(await device.store.conflicts(), isEmpty);
          expect(await device.store.pending(), isEmpty);
        }
      }
      expect(
        cloud.records.keys.where((key) => key.startsWith('assignment/')),
        hasLength(1),
      );
    });

    test('the previous device rings until the new one has confirmed', () async {
      b.online = false;
      await AlarmDevice.choose(a.store, 'b');
      expect(a.engine.primary, isTrue, reason: 'the server has not agreed yet');
      await everyone(3);
      expect((await choice(a))!.device, 'b');
      expect(a.engine.primary, isFalse);
      expect([a.rings, b.rings], [true, false]);
      expect(await confirmedOn(a, b), isFalse);
      expect(await confirmedOn(c, b), isFalse);
      b.online = true;
      await b.sync();
      // Both, but never none: A has not heard of it yet.
      expect([a.rings, b.rings], [true, true]);
      await everyone(3);
      expect([a.rings, b.rings], [false, true]);
      expect(await confirmedOn(a, b), isTrue);
      expect((await c.registration('a'))!['rings'], isFalse);
    });

    test('an offline previous device rings until it synchronizes', () async {
      a.online = false;
      await AlarmDevice.choose(c.store, 'b');
      await everyone(3);
      expect([a.rings, b.rings], [true, true]);
      expect(await confirmedOn(c, b), isTrue);
      expect((await c.registration('a'))!['rings'], isTrue);
      a.online = true;
      await everyone();
      expect([a.rings, b.rings], [false, true]);
    });

    test(
      'a transfer chosen offline changes nothing until it is sent',
      () async {
        a.online = false;
        await AlarmDevice.choose(a.store, 'b');
        a.engine.refresh();
        await settle();
        expect(await AlarmDevice.waiting(a.store), 'b');
        expect((await choice(a))!.device, 'a');
        expect(a.rings, isTrue);
        expect(a.engine.primary, isTrue);
        await everyone();
        expect(b.rings, isFalse);
        a.online = true;
        await everyone(3);
        expect(await AlarmDevice.waiting(a.store), isNull);
        expect([a.rings, b.rings], [false, true]);
      },
    );

    test('of two transfers at once the server takes exactly one', () async {
      await AlarmDevice.choose(b.store, 'b');
      await AlarmDevice.choose(c.store, 'c');
      // Both know the same version, and both requests are on their way.
      await Future.wait([b.worker.run(force: true), c.worker.run(force: true)]);
      await settle();
      final winner = cloud.record('assignment', 'owner')!['device'];
      expect(cloud.record('assignment', 'owner')!['version'], '2');
      expect(winner, isIn(['b', 'c']));
      await everyone(3);
      for (final device in all) {
        expect(device.rings, device.phone.id == winner);
        expect((await choice(device))!.device, winner);
        // Nobody is asked to resolve anything, and nothing stays stuck.
        expect(await device.store.conflicts(), isEmpty);
        expect(await device.store.pending(), isEmpty);
      }
      final loser = winner == 'b' ? c : b;
      await AlarmDevice.choose(loser.store, loser.phone.id);
      await everyone(3);
      expect(loser.rings, isTrue);
    });

    test('an old choice made offline does not undo a newer one', () async {
      a.online = false;
      await AlarmDevice.choose(a.store, 'b');
      await AlarmDevice.choose(b.store, 'c');
      await everyone(3);
      a.online = true;
      await everyone(3);
      expect(cloud.record('assignment', 'owner')!['device'], 'c');
      expect([a.rings, b.rings, c.rings], [false, false, true]);
      expect(await a.store.conflicts(), isEmpty);
    });

    test('a device that may not ring does not confirm', () async {
      b.phone.allowed = false;
      await AlarmDevice.choose(a.store, 'b');
      await everyone(3);
      final now = await choice(a);
      final seen = (await a.registration('b'))!;
      expect(now!.applied(seen), isTrue);
      expect(now.confirmed(seen), isFalse);
      expect(a.rings, isTrue);
      b.phone.allowed = true;
      await everyone(3);
      expect(await confirmedOn(a, b), isTrue);
      expect(a.rings, isFalse);
    });

    test('a device whose alarm engine fails does not confirm', () async {
      b.phone.failing = true;
      await AlarmDevice.choose(a.store, 'b');
      await everyone(3);
      expect(await confirmedOn(a, b), isFalse);
      expect(a.rings, isTrue);
      b.phone.failing = false;
      await everyone(3);
      expect([a.rings, b.rings], [false, true]);
    });

    test('a ringing or snoozed alarm is not cut off by a transfer', () async {
      a.phone.deliver('alarm', 'playing', 2000);
      a.engine.refresh();
      await settle();
      await AlarmDevice.choose(c.store, 'b');
      await everyone(3);
      expect([a.rings, b.rings], [true, true], reason: 'still ringing on A');
      a.phone.deliver('alarm', 'snoozed', 3000);
      a.engine.refresh();
      await everyone(3);
      expect(a.rings, isTrue, reason: 'snoozed on A');
      // Dayora is closed and opened again meanwhile.
      a.store.removeListener(a.engine.refresh);
      await a.open();
      await everyone();
      expect(a.rings, isTrue, reason: 'still snoozed after a restart');
      a.phone.deliver('alarm', 'stopped', 4000);
      a.engine.refresh();
      await everyone(3);
      expect([a.rings, b.rings], [false, true]);
      expect((await c.registration('a'))!['rings'], isFalse);
    });

    test('a server that refuses the device changes nothing', () async {
      cloud.records['device/c/null']!['active'] = false;
      await AlarmDevice.choose(a.store, 'c');
      await everyone(3);
      expect((await choice(a))!.device, 'a');
      expect([a.rings, c.rings], [true, false]);
      expect(await a.store.conflicts(), isEmpty);
      expect(await a.store.pending(), isEmpty);
    });

    test('an older version that chose itself is believed as before', () async {
      final key = NoteKey('device', 'old');
      cloud.records['device/old/null'] = {'id': 'old', 'active': true};
      for (final device in all) {
        await device.store.put('records', key, {'id': 'old', 'active': true});
      }
      expect(AlarmDevice.reports(await a.store.read(key)), isFalse);
      await AlarmDevice.choose(c.store, 'old');
      await everyone(3);
      expect([a.rings, b.rings, c.rings], [false, false, false]);
    });

    test('nothing is written again without a change', () async {
      final before = cloud.records.values.map((r) => r['version']).toList();
      await everyone(3);
      for (final device in all) {
        device.engine.refresh();
      }
      await everyone();
      expect(cloud.records.values.map((r) => r['version']).toList(), before);
    });

    test('two devices that log the same alert need no decision', () async {
      Object? state() =>
          cloud.record('occurrence', 'reminder-today', 'reminder')?['state'];
      for (final (first, second, kept) in [
        ('posted', 'posted', 'delivered'),
        ('missed', 'dismissed', 'dismissed'),
        ('dismissed', 'missed', 'dismissed'),
      ]) {
        cloud.records.removeWhere((key, _) => key.startsWith('occurrence/'));
        for (final (device, status) in [(a, first), (b, second)]) {
          await device.db.customStatement(
            "DELETE FROM records WHERE kind='occurrence'",
          );
          await device.db.customStatement(
            "DELETE FROM shadow WHERE kind='occurrence'",
          );
          device.phone.deliver('reminder', status, 2000);
          device.engine.refresh();
        }
        await settle();
        await everyone();
        expect(state(), kept, reason: '$first, then $second');
        for (final device in all) {
          expect(await device.store.conflicts(), isEmpty);
          expect(await device.store.pending(), isEmpty);
        }
      }
      // Completing wins over what another device logged meanwhile.
      final key = NoteKey('occurrence', 'reminder-today', 'reminder');
      a.online = false;
      await a.engine.outcome(key, 'completed', 5000, 1000);
      b.phone.deliver('reminder', 'dismissed', 6000);
      b.engine.refresh();
      await everyone();
      a.online = true;
      await everyone();
      expect(state(), 'completed');
      expect(await a.store.conflicts(), isEmpty);
    });
  });

  group('page', () {
    prepare();

    Document registration(
      String id, {
      String? name,
      bool active = true,
      String? applied = '3',
      bool rings = false,
      bool ready = true,
    }) => {
      'id': id,
      'active': active,
      'name': ?name,
      if (applied != null) ...{
        'applied': applied,
        'rings': rings,
        'ready': ready,
      },
    };

    Future<AccountStore> page(
      WidgetTester t,
      List<Document> devices, {
      String chosen = 'local',
      List<DeviceSession>? sessions,
      Palette palette = Palette.light,
    }) async {
      final store = AccountStore(
        await MemoryAccountFactory().open('fixture', testOwner),
      );
      Schedules.instances[store] = Schedules(store)..info = {'device': 'local'};
      for (final device in devices) {
        await store.put(
          'records',
          NoteKey('device', device['id']! as String),
          device,
        );
      }
      for (final table in ['records', 'shadow']) {
        await store.put(table, const NoteKey('assignment', testOwner), {
          'id': testOwner,
          'device': chosen,
          'version': '3',
        });
      }
      final session = SessionController(null)
        ..phase = SessionPhase.ready
        ..access = AccountAccess(testOwner, online: sessions != null);
      final runtime = SessionsRuntime(session, sessions)..store = store;
      addTearDown(runtime.dispose);
      await t.pumpWidget(
        RepaintBoundary(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dayoraTheme(palette),
            home: Scaffold(body: DevicesPage(runtime, store)),
          ),
        ),
      );
      await t.pumpAndSettle();
      return store;
    }

    Finder card(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(SurfaceCard));
    Finder inside(String name, Finder what) =>
        find.descendant(of: card(name), matching: what);
    const make = 'Make primary alarm device';

    testWidgets('every eligible device can be chosen', (t) async {
      shape(t, const Size(393, 1400));
      await page(
        t,
        [
          registration('local', name: 'My phone', rings: true),
          registration('b', name: 'Tablet'),
          registration('c', name: 'Old phone', applied: null),
          registration('d', name: 'Lent phone'),
          registration('e', name: 'Quiet phone', active: false),
        ],
        sessions: [
          for (final id in ['local', 'b', 'c', 'e'])
            DeviceSession(id: 's$id', current: id == 'local', device: id),
        ],
      );
      expect(find.text('Primary alarm device'), findsOneWidget);
      expect(
        inside('My phone', find.text('Primary alarm device')),
        findsOneWidget,
      );
      expect(find.text(make), findsOneWidget);
      expect(inside('Tablet', find.text(make)), findsOneWidget);
      expect(
        inside(
          'Old phone',
          find.text(
            'Update and open Dayora on this device to choose it for alarms.',
          ),
        ),
        findsOneWidget,
      );
      expect(inside('Lent phone', find.text('Signed out')), findsOneWidget);
      expect(
        inside('Quiet phone', find.text('Delivery disabled')),
        findsOneWidget,
      );
    });

    testWidgets('one phone is listed once, with its details', (t) async {
      shape(t, const Size(393, 1400));
      Document of(String id, String name, String hardware, String at) => {
        ...registration(id, name: name),
        'hardware': hardware,
        'updated_at': at,
        'os': 'Android 11',
        'app': '0.1.0',
      };
      final store = await page(t, [
        of('local', 'My phone', 'h1', '2026-12-27T10:00:00Z'),
        of('old', 'My phone, first installation', 'h1', '2026-12-28T10:00:00Z'),
        {
          ...of('b', 'Realme RMX2103', 'h2', '2026-12-27T10:00:00Z'),
          'label': 'Kitchen phone',
        },
        of('c', 'Realme RMX2103', 'h3', '2026-12-27T10:00:00Z'),
      ]);
      expect(find.text('My phone'), findsOneWidget);
      expect(find.text('My phone, first installation'), findsNothing);
      expect(inside('My phone', find.text('This device')), findsOneWidget);
      expect(find.text('This device'), findsOneWidget);
      // Two phones of the same model are two devices.
      expect(
        inside('Kitchen phone', find.text('Realme RMX2103')),
        findsOneWidget,
      );
      expect(find.text('Realme RMX2103'), findsNWidgets(2));
      expect(find.textContaining('Android 11'), findsNWidgets(3));
      // Hidden is not deleted.
      expect(await store.list('device'), hasLength(4));
    });

    testWidgets('an earlier entry that alarms still use stays', (t) async {
      shape(t, const Size(393, 1400));
      await page(t, [
        {...registration('local', name: 'My phone'), 'hardware': 'h1'},
        {...registration('old', name: 'Before'), 'hardware': 'h1'},
      ], chosen: 'old');
      expect(find.text('Before'), findsOneWidget);
      expect(find.text('My phone'), findsOneWidget);
    });

    testWidgets('choosing asks first and sends the chosen device', (t) async {
      shape(t, const Size(393, 1400));
      final store = await page(t, [
        registration('local', name: 'My phone', rings: true),
        registration('b', name: 'Tablet'),
      ]);
      await t.tap(find.text(make));
      await t.pumpAndSettle();
      expect(find.text('Transfer alarms?'), findsOneWidget);
      expect(
        find.textContaining('Until then the previous device keeps ringing.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('offline may keep ringing until it synchronizes.'),
        findsNWidgets(2),
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(await store.pending(), isEmpty);
      await t.tap(find.text(make));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm transfer'));
      await t.pumpAndSettle();
      final edit = (await store.pending()).single;
      expect(edit.body, {'device': 'b', 'confirm_transfer': true});
      // Offline: not reported as done anywhere.
      expect(
        find.textContaining('It’s sent when this device is online.'),
        findsOneWidget,
      );
      expect(
        inside('My phone', find.text('Primary alarm device')),
        findsOneWidget,
      );
      expect(
        inside('Tablet', find.textContaining('waits for a connection')),
        findsOneWidget,
      );
    });

    testWidgets('a transfer is shown as open until it is confirmed', (t) async {
      shape(t, const Size(393, 1400));
      final store = await page(t, [
        registration('local', name: 'My phone', applied: '2', rings: true),
        registration('b', name: 'Tablet', applied: '2'),
      ], chosen: 'b');
      expect(find.text('Primary alarm device'), findsNothing);
      expect(
        inside('Tablet', find.text('Primary · not confirmed')),
        findsOneWidget,
      );
      expect(
        inside(
          'Tablet',
          find.text(
            'Open Dayora on this device to finish the transfer. The previous device keeps ringing until then.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        inside('My phone', find.textContaining('May still ring')),
        findsOneWidget,
      );
      Future<void> now(Document device) async {
        await store.put(
          'records',
          NoteKey('device', device['id']! as String),
          device,
        );
        store.changed();
        await t.pumpAndSettle();
      }

      await now(registration('b', name: 'Tablet', rings: true, ready: false));
      expect(find.text('Primary alarm device'), findsNothing);
      expect(
        inside('Tablet', find.textContaining('Allow notifications')),
        findsOneWidget,
      );
      await now(registration('b', name: 'Tablet', rings: true));
      expect(
        inside('Tablet', find.text('Primary alarm device')),
        findsOneWidget,
      );
      expect(
        inside('My phone', find.textContaining('May still ring')),
        findsOneWidget,
      );
      await now(registration('local', name: 'My phone'));
      expect(find.textContaining('May still ring'), findsNothing);
    });

    testWidgets('a signed-out primary device is pointed out', (t) async {
      shape(t, const Size(393, 1400));
      await page(
        t,
        [
          registration('local', name: 'My phone'),
          registration('b', name: 'Tablet', rings: true),
        ],
        chosen: 'b',
        sessions: [
          const DeviceSession(id: 's', current: true, device: 'local'),
        ],
      );
      expect(find.text('Primary alarm device'), findsNothing);
      expect(
        inside('Tablet', find.textContaining('signed out and can’t ring')),
        findsOneWidget,
      );
      expect(inside('My phone', find.text(make)), findsOneWidget);
    });

    testWidgets('a signed-out previous device is not said to ring on', (
      t,
    ) async {
      shape(t, const Size(393, 1400));
      await page(
        t,
        [
          registration('local', name: 'My phone', applied: '2'),
          registration('b', name: 'Tablet', applied: '2'),
          registration('c', name: 'Lent phone', applied: '2', rings: true),
        ],
        chosen: 'b',
        sessions: [
          for (final id in ['local', 'b'])
            DeviceSession(id: 's$id', current: id == 'local', device: id),
        ],
      );
      expect(
        inside(
          'Tablet',
          find.text('Open Dayora on this device to finish the transfer.'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('keeps ringing until then'), findsNothing);
      expect(find.textContaining('May still ring'), findsNothing);
    });

    testWidgets('an unnamed session accuses nobody of being signed out', (
      t,
    ) async {
      shape(t, const Size(393, 1400));
      await page(
        t,
        [
          registration('local', name: 'My phone', rings: true),
          registration('b', name: 'Tablet'),
        ],
        sessions: [
          const DeviceSession(id: 's', current: true, device: 'local'),
          const DeviceSession(id: 'x', current: false),
        ],
      );
      expect(find.text('Signed out'), findsNothing);
      expect(inside('Tablet', find.text(make)), findsOneWidget);
    });

    for (final palette in Palette.values) {
      testWidgets('${palette.name} fits a small screen and large text', (
        t,
      ) async {
        shape(t, const Size(320, 568), 2);
        final handle = t.ensureSemantics();
        await page(
          t,
          [
            registration(
              'local',
              name: 'Motorola edge',
              applied: '2',
              rings: true,
            ),
            registration('b', name: 'Samsung Galaxy Tab', applied: '2'),
            registration('c', name: 'Pixel'),
          ],
          chosen: 'b',
          palette: palette,
        );
        expect(t.takeException(), isNull);
        expect((await labeledTapTargetGuideline.evaluate(t)).passed, isTrue);
        final button = find.widgetWithText(ActionButton, make).last;
        await t.ensureVisible(button);
        await t.pumpAndSettle();
        await t.tap(button);
        await t.pumpAndSettle();
        expect(find.text('Transfer alarms?'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        handle.dispose();
        if (capture) {
          t.platformDispatcher.textScaleFactorTestValue = 1;
          t.view.physicalSize = const Size(393, 852);
          await t.pumpAndSettle();
          await snap(t, 'devices-${palette.name}');
        }
      });
    }
  });
}
