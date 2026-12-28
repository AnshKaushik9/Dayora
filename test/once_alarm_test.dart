import 'dart:convert';

import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Follows the native bridge: a delivery record is kept only while the saved
/// row is unchanged, and events are repeated until they are acknowledged.
class FakeAndroid {
  final records = <String, Document>{};
  final events = <Document>[];
  var _seq = 0;
  var _clock = 1000;
  Future<void> Function()? beforeReply;

  void deliver(String id, String status, {int? next}) {
    final record = records[id]!;
    record['status'] = status;
    final at = record['at'];
    events.add({
      'seq': ++_seq,
      'schedule': id,
      'occurrence': '$id-$at',
      'status': status,
      'at': ++_clock,
      'target': at,
    });
    // Snooze keeps the occurrence and arms it again.
    if (status == 'snoozed') record['status'] = 'scheduled';
    if (next != null) {
      records['$id/next'] = {...record, 'status': 'scheduled', 'at': next};
    }
  }

  Future<String> handle(MethodCall call) async {
    final args = decodeDocument(call.arguments as String);
    if (call.method != 'sync') return jsonEncode({'device': 'phone'});
    events.removeWhere((e) => (e['seq']! as int) <= (args['ack']! as int));
    final rows = {
      for (final row in args['rows']! as List)
        (row as Map)['id']! as String: row,
    };
    records.removeWhere(
      (_, r) => jsonEncode(rows[r['id']]) != jsonEncode(r['row']),
    );
    for (final MapEntry(key: id, value: row) in rows.entries) {
      records.putIfAbsent(
        id,
        () => {'id': id, 'row': row, 'status': 'scheduled', 'at': 100},
      );
    }
    final reply = jsonEncode({
      'device': 'phone',
      'events': events,
      'states': [
        for (final r in records.values)
          {'id': r['id'], 'status': r['status'], 'at': r['at']},
      ],
    });
    await beforeReply?.call();
    return reply;
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('dayora/schedules/v1');
  late FakeAndroid android;
  late AccountStore store;
  late Schedules schedules;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));
  Future<Document> row(String id) async =>
      (await store.read(NoteKey('schedule', id)))!;
  Future<bool> on(String id) async => (await row(id))['enabled'] == true;
  Document alarm(String id, String repeat) => {
    'id': id,
    'type': 'alarm',
    'title': 'Synthetic',
    'anchor': '2027-01-01T08:00',
    'zone': 'UTC',
    'repeat': repeat,
    'days': repeat == 'CUSTOM' ? [1, 3] : <int>[],
    'enabled': true,
    'muted': false,
  };
  Future<void> reconcile() async {
    schedules.refresh();
    await settle();
  }

  setUp(() async {
    android = FakeAndroid();
    messenger.setMockMethodCallHandler(channel, android.handle);
    store = AccountStore(AccountDatabase(NativeDatabase.memory(), 'owner'));
    // An admitted primary device.
    await store.put('records', const NoteKey('device', 'phone'), {
      'id': 'phone',
      'active': true,
    });
    await store.put('records', const NoteKey('assignment', 'owner'), {
      'device': 'phone',
      'version': '1',
    });
    schedules = Schedules(store);
    await schedules.start();
    await settle();
  });
  tearDown(() async {
    await settle();
    if (store.active) await store.closeScope();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'a Once alarm turns off when stopped and the change is queued',
    () async {
      await Schedules.save(store, alarm('a', 'ONCE'));
      await settle();
      expect(await on('a'), isTrue, reason: 'not delivered yet');
      android.deliver('a', 'playing');
      await reconcile();
      expect(await on('a'), isTrue, reason: 'still ringing');
      android.deliver('a', 'stopped');
      await reconcile();
      expect(await on('a'), isFalse);
      expect(android.records, isEmpty);
      final saves = (await store.pending())
          .where((e) => e.command == 'schedule.save')
          .toList();
      expect(saves, hasLength(2));
      expect(saves.last.body['enabled'], isFalse);
      // The occurrence is dismissed, never completed.
      expect((await store.list('occurrence')).single['state'], 'dismissed');
      await reconcile();
      expect(
        (await store.pending()).where((e) => e.command == 'schedule.save'),
        hasLength(2),
      );
    },
  );

  test('automatic stop also ends a Once alarm', () async {
    await Schedules.save(store, alarm('a', 'ONCE'));
    await settle();
    android.deliver('a', 'timedOut');
    await reconcile();
    expect(await on('a'), isFalse);
  });

  test('Snooze keeps a Once alarm on until the final Stop', () async {
    await Schedules.save(store, alarm('a', 'ONCE'));
    await settle();
    android.deliver('a', 'snoozed');
    await reconcile();
    expect(await on('a'), isTrue);
    expect(android.records['a']!['status'], 'scheduled');
    android.deliver('a', 'stopped');
    await reconcile();
    expect(await on('a'), isFalse);
  });

  test('repeating alarms stay on with their next occurrence', () async {
    const repeats = ['DAILY', 'WEEKLY', 'MONTHLY', 'CUSTOM'];
    for (final repeat in repeats) {
      await Schedules.save(store, alarm(repeat, repeat));
    }
    await settle();
    for (final repeat in repeats) {
      android.deliver(repeat, 'stopped', next: 200);
    }
    await reconcile();
    for (final repeat in repeats) {
      expect(await on(repeat), isTrue, reason: repeat);
      expect(schedules.states[repeat]!['status'], 'scheduled');
      final saved = await row(repeat);
      expect(saved['repeat'], repeat);
      expect(saved['days'], repeat == 'CUSTOM' ? [1, 3] : isEmpty);
    }
  });

  test('a reminder set to Once is not changed', () async {
    await Schedules.save(store, {...alarm('r', 'ONCE'), 'type': 'reminder'});
    await settle();
    android.deliver('r', 'dismissed');
    await reconcile();
    expect(await on('r'), isTrue);
  });

  test(
    'a stop while Flutter was closed is applied on the next start',
    () async {
      await Schedules.save(store, alarm('a', 'ONCE'));
      await settle();
      store.removeListener(schedules.refresh);
      android.deliver('a', 'stopped');
      expect(await on('a'), isTrue);
      schedules = Schedules(store);
      await schedules.start();
      await settle();
      expect(await on('a'), isFalse);
      // Android repeats the event after another start. Nothing changes.
      final edits = (await store.pending()).length;
      store.removeListener(schedules.refresh);
      schedules = Schedules(store);
      await schedules.start();
      await settle();
      expect(await on('a'), isFalse);
      expect(await store.pending(), hasLength(edits));
    },
  );

  test('a stop from a notification reaches the open app', () async {
    await Schedules.save(store, alarm('a', 'ONCE'));
    await settle();
    android.deliver('a', 'stopped');
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('changed')),
      (_) {},
    );
    await settle();
    expect(await on('a'), isFalse);
  });

  test('an old stop never turns off an edited or re-enabled alarm', () async {
    await Schedules.save(store, alarm('a', 'ONCE'));
    await settle();
    android.deliver('a', 'stopped');
    // Rescheduled while Android was answering with the old state.
    final moved = {...alarm('a', 'ONCE'), 'anchor': '2027-02-02T09:30'};
    android.beforeReply = () async {
      android.beforeReply = null;
      await Schedules.save(store, moved);
    };
    await reconcile();
    expect(await on('a'), isTrue);
    expect((await row('a'))['anchor'], '2027-02-02T09:30');
    // Its new occurrence rings, is stopped, and it can be set again.
    android.deliver('a', 'stopped');
    await reconcile();
    expect(await on('a'), isFalse);
    await Schedules.save(store, {
      ...alarm('a', 'ONCE'),
      'anchor': '2027-03-03T07:00',
    });
    await settle();
    await reconcile();
    expect(await on('a'), isTrue);
    expect(android.records['a']!['status'], 'scheduled');
  });

  test('a stop is not applied to another account', () async {
    await Schedules.save(store, alarm('a', 'ONCE'));
    await settle();
    android.deliver('a', 'stopped');
    final other = AccountStore(
      AccountDatabase(NativeDatabase.memory(), 'other'),
    );
    addTearDown(other.closeScope);
    await store.closeScope();
    schedules.refresh();
    await settle();
    expect(await other.list('schedule'), isEmpty);
    expect(await other.pending(), isEmpty);
  });
}
