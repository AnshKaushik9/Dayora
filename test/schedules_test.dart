import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only enabled primary alarms and enabled unmuted reminders qualify', () {
    const alarm = {'type': 'alarm', 'enabled': true};
    expect(canDeliver(alarm, false), isFalse);
    expect(canDeliver(alarm, true), isTrue);
    expect(canDeliver({...alarm, 'deleted': true}, true), isFalse);
    expect(canDeliver({...alarm, 'enabled': false}, true), isFalse);
    const reminder = {'type': 'reminder', 'enabled': true};
    expect(canDeliver(reminder, false), isTrue);
    expect(canDeliver({...reminder, 'muted': true}, true), isFalse);
  });

  test('delivery, dismissal and snooze never imply completion', () {
    expect(eventState('playing'), 'delivered');
    expect(eventState('posted'), 'delivered');
    expect(eventState('stopped'), 'dismissed');
    expect(eventState('snoozed'), 'snoozed');
    expect(eventState('completed'), 'completed');
    expect(eventState('busy'), 'missed');
    expect(eventState('notificationsDenied'), 'blocked');
  });

  test(
    'schedule edits enqueue in order and history keeps its parent',
    () async {
      final store = AccountStore(
        AccountDatabase(NativeDatabase.memory(), 'owner'),
      );
      addTearDown(store.closeScope);
      const row = {
        'id': 'series',
        'type': 'reminder',
        'enabled': true,
        'title': 'Walk',
      };
      await Schedules.save(store, row);
      await Schedules.save(store, {...row, 'enabled': false});
      await Schedules(store).outcome(
        const NoteKey('occurrence', 'today', 'series'),
        'completed',
        9,
        8,
      );
      final pending = await store.pending();
      expect(pending.map((op) => op.command), [
        'schedule.save',
        'schedule.save',
        'occurrence.save',
      ]);
      expect(pending.last.group, 'series');
      expect(
        (await store.list('occurrence', parent: 'series')).single['state'],
        'completed',
      );
      expect((await store.list('schedule')).single['enabled'], isFalse);
    },
  );

  test('a completion can be taken back to the state before it', () async {
    final store = AccountStore(
      AccountDatabase(NativeDatabase.memory(), 'owner'),
    );
    addTearDown(store.closeScope);
    final engine = Schedules(store);
    await Schedules.save(store, {
      'id': 'series',
      'type': 'reminder',
      'enabled': true,
      'title': 'Walk',
    });
    final now = DateTime.now().millisecondsSinceEpoch;
    Future<Document> stored(String id) async =>
        (await store.read(NoteKey('occurrence', id, 'series')))!;

    const past = NoteKey('occurrence', 'past', 'series');
    await engine.outcome(past, 'missed', now - 5000, now - 9000);
    await engine.outcome(past, 'completed', now - 100, now - 9000);
    // A second completion must not replace the state to return to.
    await engine.outcome(past, 'completed', now, now - 9000);
    expect((await stored('past'))['at'], now - 100);
    await engine.reopen(past);
    expect((await stored('past'))['state'], 'missed');
    final sent = (await store.pending()).length;
    await engine.reopen(past);
    expect(await store.pending(), hasLength(sent), reason: 'already open');

    const next = NoteKey('occurrence', 'next', 'series');
    await engine.outcome(next, 'completed', now, now + 3600000);
    await engine.reopen(next);
    expect((await stored('next'))['state'], 'scheduled');
    expect((await store.pending()).last.body['reopen'], isTrue);
  });
}
