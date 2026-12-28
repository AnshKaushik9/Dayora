import 'dart:async';
import 'dart:io';

import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'support/devices.dart';
import 'support/fake_cloud.dart';

const _reminder = <String, Object?>{
  'id': 'r',
  'type': 'reminder',
  'title': 'Pay',
  'message': '',
  'anchor': '2030-01-01T08:00',
  'zone': 'UTC',
  'repeat': 'DAILY',
  'days': <int>[],
  'enabled': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Each installation has its own database.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeCloud cloud;
  late Installation a, b;

  setUp(() {
    cloud = FakeCloud('owner');
    a = Installation(cloud);
    b = Installation(cloud);
  });
  tearDown(() async {
    for (final device in [a, b]) {
      if (device.store.active) await device.store.closeScope();
    }
  });

  Future<void> everyone() async {
    for (final device in [a, b, a, b]) {
      await device.sync();
    }
  }

  Future<String> shared({String title = 'Title', String body = 'Body'}) async {
    final id = await createNote(a.store, title: title, body: body);
    await everyone();
    return id;
  }

  /// Both devices have changed the text of the same note. A is to decide.
  Future<String> clash({String here = 'A1', String there = 'B1'}) async {
    final id = await shared();
    await b.note(id, {'body': there});
    await b.sync();
    await a.note(id, {'body': here});
    await a.sync();
    return id;
  }

  /// Everything arrived everywhere and nobody has anything left to do.
  Future<void> settled() async {
    await everyone();
    for (final device in [a, b]) {
      expect(await device.store.outstanding(), 0);
      expect(await device.store.conflicts(), isEmpty);
      expect(await device.store.syncCounts(), (
        waiting: 0,
        blocked: 0,
        resolving: 0,
      ));
      expect(device.worker.status, isNull);
      for (final MapEntry(:key, :value) in cloud.records.entries) {
        final [kind, id, parent] = key.split('/');
        final here = await device.read(
          kind,
          id,
          parent == 'null' ? '' : parent,
        );
        expect(here?['version'], value['version'], reason: key);
        for (final field in ['title', 'body', 'content', 'name', 'position']) {
          expect(here?[field], value[field], reason: '$key $field');
        }
      }
    }
  }

  group('no decision is needed for', () {
    test('the same edit on two devices', () async {
      final id = await shared();
      for (final device in [b, a]) {
        await device.note(id, {'title': 'Title', 'body': 'Same'});
        await device.sync();
        expect(await device.store.conflicts(), isEmpty);
      }
      expect(cloud.record('note', id)!['version'], '2');
      await settled();
    });

    test('changes to different fields of a note', () async {
      final id = await shared();
      await b.change('note', id, 'note.pin', {'pinned': true});
      await b.archive(id, true);
      await b.note(id, {'title': 'Theirs', 'body': 'Body'});
      await b.sync();
      // The editor always sends title and text together.
      await a.note(id, {'title': 'Title', 'body': 'Mine'});
      await a.note(id, {'color_id': 'blue'});
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
      final note = cloud.record('note', id)!;
      expect(
        [note['title'], note['body'], note['color_id'], note['pinned']],
        ['Theirs', 'Mine', 'blue', true],
      );
      expect(note['archived_at'], isNotNull);
    });

    test('an archived note that was edited elsewhere', () async {
      final id = await shared();
      await b.note(id, {'body': 'Theirs'});
      await b.sync();
      await a.archive(id, true);
      await a.sync();
      await settled();
      expect(cloud.record('note', id)!['body'], 'Theirs');
      expect(cloud.record('note', id)!['archived_at'], isNotNull);
      // And back again on both.
      for (final device in [b, a]) {
        await device.archive(id, false);
        await device.sync();
      }
      await settled();
      expect(cloud.record('note', id)!['archived_at'], isNull);
    });

    test('a deletion or a restoration on both devices', () async {
      final id = await shared();
      final other = await shared(title: 'Other');
      for (final device in [b, a]) {
        await device.trash(id);
        await device.purge(other);
        await device.sync();
        expect(await device.store.conflicts(), isEmpty);
      }
      await everyone();
      for (final device in [b, a]) {
        await device.restore(id);
        await device.sync();
      }
      await settled();
      expect(cloud.record('note', id)!['trashed_at'], isNull);
      expect(cloud.record('note', other), isNull);
      expect(await a.read('note', other), isNull);
    });

    test('different items, text and tick of the same checklist', () async {
      final list = await checklist(a, 'Groceries', ['Milk', 'Bread', 'Eggs']);
      await everyone();
      await b.item(list, 'Milk', {'completed': true});
      await b.item(list, 'Bread', {'content': 'Rye bread'});
      await b.removeItem(list, 'Eggs');
      await b.sync();
      await a.item(list, 'Milk', {'content': 'Oat milk'});
      await a.item(list, 'Eggs', {'position': '10'});
      await a.note(list, {'title': 'Shopping'});
      await a.sync();
      await settled();
      expect(await a.items(list), ['Oat milk', 'Rye bread']);
      expect(cloud.record('item', 'Milk', list)!['completed'], isTrue);
      expect(cloud.record('note', list)!['title'], 'Shopping');
    });

    test('empty items and new items at the same place', () async {
      final list = await checklist(a, '', ['', 'x']);
      await everyone();
      for (final (device, id) in [(a, 'a'), (b, 'b')]) {
        final values = {'content': '', 'completed': false, 'position': '1536'};
        await device.change(
          'item',
          id,
          'item.create',
          values,
          parent: list,
          draft: {...values, 'item_id': id, 'note_id': list},
        );
      }
      await settled();
      expect(await a.items(list), ['', '', '', 'x']);
      expect(await b.items(list), await a.items(list));
    });

    test('the same new label on two devices', () async {
      final id = await shared();
      for (final device in [a, b]) {
        await saveLabel(device.store, 'Work');
      }
      final own = (await a.store.list('label')).single['label_id']! as String;
      await a.link(id, own, true);
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
      final label = (await a.store.list('label')).single['label_id']! as String;
      expect(label, isNot(own));
      expect(cloud.record('membership', label, id)!['linked'], isTrue);
    });

    test('a label that arrives between reading and sending', () async {
      await saveLabel(a.store, 'Work');
      await saveLabel(b.store, 'Work');
      var first = true;
      cloud.before = (name, _) async {
        if (name != 'mutate' || !first) return;
        first = false;
        await b.sync();
      };
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect((await a.store.syncCounts()).waiting, 1);
      await settled();
      expect(await a.store.list('label'), hasLength(1));
    });

    test('a link to a label that was removed elsewhere on both', () async {
      final id = await shared();
      await saveLabel(a.store, 'Work');
      await everyone();
      final label = (await a.store.list('label')).single['label_id']! as String;
      await a.link(id, label, true);
      await everyone();
      await b.change('label', label, 'label.remove', {});
      await b.sync();
      await a.link(id, label, false);
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
      expect(await a.store.list('label'), isEmpty);
    });

    test('ordinary waiting changes, lost answers and repeats', () async {
      final id = await shared();
      await a.note(id, {'body': 'Waiting'});
      a.online = false;
      await a.sync();
      expect((await a.store.syncCounts()), (
        waiting: 1,
        blocked: 0,
        resolving: 0,
      ));
      a.online = true;
      // The change takes effect, but its answer gets lost.
      cloud.answer = (name, _, answer) =>
          name == 'mutate' ? throw const SocketException('lost') : answer;
      await a.sync();
      cloud.answer = null;
      expect(cloud.record('note', id)!['version'], '2');
      expect(await a.conflicts(), isEmpty);
      await settled();
      expect(cloud.record('note', id)!['version'], '2');
    });

    test('a lost answer that a newer change overtook', () async {
      final id = await shared();
      await a.note(id, {'body': 'Mine'});
      cloud.answer = (name, _, answer) =>
          name == 'mutate' ? throw const SocketException('lost') : answer;
      await a.sync();
      cloud.answer = null;
      await b.sync();
      expect((await b.read('note', id))!['body'], 'Mine');
      await b.note(id, {'body': 'After it'});
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect((await a.read('note', id))!['body'], 'After it');
      await settled();
    });

    test('a complete re-read with waiting changes', () async {
      final id = await shared();
      final list = await checklist(a, 'List', ['One', 'Two']);
      await everyone();
      await b.change('note', id, 'note.pin', {'pinned': true});
      await b.sync();
      await a.note(id, {'body': 'Mine'});
      await a.item(list, 'One', {'content': 'First'});
      cloud.restart();
      cloud.answer = (name, _, answer) =>
          name == 'mutate' ? {'status': 'retryable'} : answer;
      await a.sync();
      expect(await a.store.conflicts(), isEmpty);
      expect((await a.read('note', id))!['body'], 'Mine');
      expect(await a.items(list), ['First', 'Two']);
      cloud.answer = null;
      await settled();
      expect(cloud.record('note', id)!['body'], 'Mine');
      expect(cloud.record('note', id)!['pinned'], isTrue);
    });

    test('preferences, which follow the last change', () async {
      await a.change('preferences', '', 'preferences.update', {
        'appearance': 'x',
      });
      cloud.records['preferences/null/null'] = {
        'account_id': 'owner',
        'appearance': 'system_light',
        'version': '1',
      };
      await updateDeliveryPreferences(a.store, {'snooze': 5});
      await updateDeliveryPreferences(b.store, {'vibrate': false});
      await b.sync();
      await everyone();
      expect(await a.conflicts(), isEmpty);
      expect(await readDeliveryPreferences(b.store), containsPair('snooze', 5));
      expect(
        await readDeliveryPreferences(a.store),
        containsPair('vibrate', false),
      );
      expect(cloud.record('preferences', 'null')!['appearance'], 'x');
    });
  });

  group('what is shown', () {
    test('follows later changes on both sides', () async {
      final id = await clash();
      var shown = await a.conflict();
      expect(shown.clash, Clash.edited);
      expect(shown.compared.clashes, {'body'});
      expect((shown.local!['body'], shown.cloud!['body']), ('A1', 'B1'));
      expect(shown.edits.first.body['body'], 'A1');
      expect(shown.edits.first.base!['body'], 'Body');

      await b.note(id, {'body': 'B2'});
      await b.sync();
      await a.sync();
      await a.note(id, {'body': 'A2'});
      shown = await a.conflict();
      expect((shown.local!['body'], shown.cloud!['body']), ('A2', 'B2'));
      expect(shown.edits.first.body['body'], 'A1', reason: 'refused change');
      expect(shown.edits.first.base!['body'], 'Body', reason: 'its base');
      expect(shown.cloudTime, isNotNull);
      expect(shown.localTime, isNotNull);
      expect(await a.store.checkedAt(), isNotNull);
      expect((await a.store.syncCounts()).blocked, 1);
    });

    test('disappears once both sides are equal', () async {
      final id = await clash();
      await b.note(id, {'body': 'A1'});
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
    });

    test('is not made up when the server cannot say', () async {
      final id = await shared();
      await b.note(id, {'body': 'B1'});
      await a.sync();
      await a.note(id, {'body': 'A1'});
      cloud.before = (name, _) async {
        cloud.before = null;
        await b.sync();
      };
      for (final status in ['auth_required', 'rejected', 'retryable']) {
        cloud.answer = (name, _, answer) =>
            name == 'get_entity' ? {'status': status} : answer;
        await a.sync();
        expect(await a.conflicts(), isEmpty, reason: status);
        expect((await a.read('note', id))!['body'], 'A1');
        expect(a.worker.status, isNotNull);
      }
      cloud.answer = null;
      await a.sync();
      expect((await a.conflict()).cloud!['body'], 'B1');
    });

    test('counts records, and only what depends on them waits', () async {
      final list = await checklist(a, 'Groceries', ['Milk', 'Bread']);
      final other = await shared(title: 'Other');
      await b.item(list, 'Milk', {'content': 'Milk B'});
      await b.sync();
      await a.item(list, 'Milk', {'content': 'Milk A'});
      await a.item(list, 'Milk', {'completed': true});
      await a.item(list, 'Bread', {'content': 'Bread A'});
      await a.note(list, {'title': 'Shopping'});
      await a.note(other, {'title': 'Another'});
      await a.trash(list);
      await a.sync();
      expect(await a.store.syncCounts(), (
        waiting: 0,
        blocked: 1,
        resolving: 0,
      ));
      final shown = await a.conflict();
      expect(shown.key.kind, 'item');
      expect(shown.note!['title'], 'Shopping');
      expect(cloud.record('item', 'Bread', list)!['content'], 'Bread A');
      expect(cloud.record('note', list)!['title'], 'Shopping');
      expect(cloud.record('note', other)!['title'], 'Another');
      // Deleting the list would make the open decision impossible.
      expect(cloud.record('note', list)!['trashed_at'], isNull);
      expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
      expect(cloud.record('item', 'Milk', list)!['content'], 'Milk A');
      expect(cloud.record('item', 'Milk', list)!['completed'], isTrue);
      expect(cloud.record('note', list)!['trashed_at'], isNotNull);
      await settled();
    });
  });

  group('a decision', () {
    test('for the local version replaces only what differs', () async {
      final id = await clash();
      await b.change('note', id, 'note.pin', {'pinned': true});
      await b.sync();
      await a.sync();
      expect(
        await a.worker.resolve(await a.conflict(), Keep.local),
        Resolution.confirmed,
      );
      await settled();
      expect(cloud.record('note', id)!['body'], 'A1');
      expect(cloud.record('note', id)!['pinned'], isTrue);
    });

    test('for the cloud version drops only this record', () async {
      final id = await clash();
      expect(
        await a.worker.resolve(await a.conflict(), Keep.cloud),
        Resolution.confirmed,
      );
      expect((await a.read('note', id))!['body'], 'B1');
      await settled();
    });

    test('for both saves a complete copy', () async {
      final list = await checklist(a, 'Groceries', ['Milk', 'Bread']);
      await saveLabel(a.store, 'Work');
      await everyone();
      final label = (await a.store.list('label')).single['label_id']! as String;
      await a.link(list, label, true);
      await everyone();
      await b.note(list, {'title': 'Theirs'});
      await b.sync();
      await a.note(list, {'title': 'Mine'});
      await a.sync();
      final shown = await a.conflict();
      expect(await a.worker.resolve(shown, Keep.both), Resolution.confirmed);
      await settled();
      final notes = {
        for (final note in await b.store.list('note'))
          note['title']: note['note_id']! as String,
      };
      expect(notes.keys, unorderedEquals(['Theirs', 'Mine']));
      expect(notes['Theirs'], list);
      expect(await b.items(notes['Mine']!), ['Milk', 'Bread']);
      expect(await b.items(list), ['Milk', 'Bread']);
      expect(
        (await b.read('membership', label, notes['Mine']!))!['linked'],
        isTrue,
      );
    });

    test('can put both texts together', () async {
      final id = await clash();
      expect((await a.conflict()).canMerge, isTrue);
      expect(
        await a.worker.resolve(
          await a.conflict(),
          Keep.merge,
          values: {'body': 'B1\n\nA1'},
        ),
        Resolution.confirmed,
      );
      await settled();
      expect(cloud.record('note', id)!['body'], 'B1\n\nA1');
    });

    test('is not taken for a version that was not shown', () async {
      final id = await clash();
      final shown = await a.conflict();
      await b.note(id, {'body': 'B2'});
      await b.sync();
      for (final keep in [Keep.local, Keep.cloud, Keep.both, Keep.merge]) {
        expect(await a.worker.resolve(shown, keep), Resolution.changed);
      }
      final again = await a.conflict();
      expect(again.cloud!['body'], 'B2');
      expect((await a.read('note', id))!['body'], 'A1');
      expect(cloud.record('note', id)!['body'], 'B2');
      expect(await a.store.list('note'), hasLength(1));
      // Neither is one for a version of this device that has changed since.
      await a.note(id, {'body': 'A2'});
      expect(await a.worker.resolve(again, Keep.cloud), Resolution.changed);
      expect((await a.read('note', id))!['body'], 'A2');
    });

    test('survives another change while it is being sent', () async {
      final id = await clash();
      final shown = await a.conflict();
      cloud.before = (name, _) async {
        if (name != 'mutate') return;
        cloud.before = null;
        await b.note(id, {'body': 'B2'});
        await b.sync();
      };
      expect(await a.worker.resolve(shown, Keep.local), Resolution.changed);
      expect(cloud.record('note', id)!['body'], 'B2');
      final again = await a.conflict();
      expect((again.local!['body'], again.cloud!['body']), ('A1', 'B2'));
      expect(await a.worker.resolve(again, Keep.local), Resolution.confirmed);
      await settled();
      expect(cloud.record('note', id)!['body'], 'A1');
    });

    test('counts once, however often it is tapped', () async {
      final id = await clash();
      final shown = await a.conflict();
      final results = await Future.wait([
        for (var i = 0; i < 4; i++) a.worker.resolve(shown, Keep.both),
      ]);
      expect(results.where((r) => r == Resolution.confirmed), hasLength(1));
      expect(results.where((r) => r == Resolution.settled), hasLength(3));
      await settled();
      expect(await b.store.list('note'), hasLength(2));
      expect(cloud.record('note', id)!['body'], 'B1');
    });

    test('is one transaction', () async {
      final id = await clash();
      final before = [for (final edit in await a.store.pending()) edit.opId];
      await a.store.db.customStatement('''
        CREATE TEMP TRIGGER fail BEFORE DELETE ON conflicts
        BEGIN SELECT RAISE(ABORT, 'full'); END
      ''');
      for (final keep in [Keep.both, Keep.local, Keep.cloud]) {
        await expectLater(
          a.store.decide(await a.conflict(), keep),
          throwsA(anything),
        );
      }
      expect([for (final e in await a.store.pending()) e.opId], before);
      expect((await a.read('note', id))!['body'], 'A1');
      expect(await a.store.list('note'), hasLength(1));
      await a.store.db.customStatement('DROP TRIGGER fail');
      expect(
        await a.worker.resolve(await a.conflict(), Keep.local),
        Resolution.confirmed,
      );
    });
  });

  group('without a connection', () {
    test('the local version is sent later', () async {
      final id = await clash();
      a.online = false;
      expect(
        await a.worker.resolve(await a.conflict(), Keep.local),
        Resolution.waiting,
      );
      expect(await a.store.syncCounts(), (
        waiting: 0,
        blocked: 0,
        resolving: 1,
      ));
      expect(cloud.record('note', id)!['body'], 'B1');
      a.online = true;
      await settled();
      expect(cloud.record('note', id)!['body'], 'A1');
    });

    test('the cloud version replaces nothing before it was checked', () async {
      final id = await clash();
      a.online = false;
      expect(
        await a.worker.resolve(await a.conflict(), Keep.cloud),
        Resolution.waiting,
      );
      expect((await a.read('note', id))!['body'], 'A1');
      expect(await a.store.syncCounts(), (
        waiting: 0,
        blocked: 0,
        resolving: 1,
      ));
      // It can be taken back.
      await a.store.reconsider((await a.store.syncWork()).decided.single);
      expect((await a.store.syncCounts()).blocked, 1);
      await a.worker.resolve(await a.conflict(), Keep.cloud);
      a.online = true;
      await settled();
      expect((await a.read('note', id))!['body'], 'B1');
    });

    test('looking at the conflicts carries out nothing', () async {
      final id = await clash(), other = await clash();
      a.online = false;
      final shown = (await a.conflicts()).firstWhere((c) => c.key.id == id);
      await a.worker.resolve(shown, Keep.cloud);
      // This ends the other conflict, which the page notices when it opens.
      await a.note(other, {'body': 'B1'});
      await a.store.reviewConflicts();
      expect(await a.conflicts(), isEmpty);
      expect((await a.read('note', id))!['body'], 'A1');
      expect((await a.store.syncCounts()).resolving, 1);
      a.online = true;
      await settled();
      expect((await a.read('note', id))!['body'], 'B1');
    });

    test('a decision for an old cloud version is asked again', () async {
      for (final keep in [Keep.cloud, Keep.local]) {
        final id = await clash();
        a.online = false;
        expect(
          await a.worker.resolve(await a.conflict(), keep),
          Resolution.waiting,
        );
        await b.note(id, {'body': 'B2'});
        await b.sync();
        a.online = true;
        await a.sync();
        final again = await a.conflict();
        expect((again.local!['body'], again.cloud!['body']), ('A1', 'B2'));
        expect(cloud.record('note', id)!['body'], 'B2');
        await a.worker.resolve(again, Keep.cloud);
      }
    });

    test('a decision stays when the app is ended', () async {
      final folder = Directory.systemTemp.createTempSync('dayora-conflict');
      addTearDown(() => folder.deleteSync(recursive: true));
      await a.store.closeScope();
      a = Installation.on(
        cloud.call,
        'owner',
        file: File('${folder.path}/a.sqlite'),
      );
      final kept = await clash(), dropped = await clash();
      await a.restart();
      expect(await a.conflicts(), hasLength(2));
      a.online = false;
      for (final conflict in await a.conflicts()) {
        await a.worker.resolve(
          conflict,
          conflict.key.id == kept ? Keep.local : Keep.cloud,
        );
      }
      await a.restart();
      expect((await a.store.syncCounts()).resolving, 2);
      expect((await a.read('note', dropped))!['body'], 'A1');
      a.online = true;
      await settled();
      expect(cloud.record('note', kept)!['body'], 'A1');
      expect(cloud.record('note', dropped)!['body'], 'B1');
      await a.store.closeScope();
    });

    test('the app is ended while a decision is being sent', () async {
      final folder = Directory.systemTemp.createTempSync('dayora-conflict');
      addTearDown(() => folder.deleteSync(recursive: true));
      await a.store.closeScope();
      a = Installation.on(
        cloud.call,
        'owner',
        file: File('${folder.path}/a.sqlite'),
      );
      final id = await clash();
      final sent = Completer<void>();
      final never = Completer<void>();
      cloud.before = (name, _) async {
        if (name != 'mutate') return;
        cloud.before = null;
        sent.complete();
        await never.future;
      };
      unawaited(
        a.worker
            .resolve(await a.conflict(), Keep.local)
            .then((_) {}, onError: (Object _) {}),
      );
      await sent.future;
      await a.restart();
      expect((await a.store.syncCounts()).resolving, 1);
      await settled();
      expect(cloud.record('note', id)!['body'], 'A1');
      await a.store.closeScope();
    });
  });

  group('deleted on one side', () {
    test('an edited note in Deleted is asked about', () async {
      for (final keep in [Keep.local, Keep.cloud]) {
        final id = await shared();
        await b.trash(id);
        await b.sync();
        await a.note(id, {'body': 'Mine'});
        await a.sync();
        final shown = await a.conflict();
        expect(shown.clash, Clash.trashed);
        expect(shown.canKeepBoth, isFalse);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        final note = cloud.record('note', id)!;
        expect(note['trashed_at'] == null, keep == Keep.local);
        expect(note['body'], keep == Keep.local ? 'Mine' : 'Body');
      }
    });

    test('items of a deleted checklist are one decision', () async {
      for (final keep in [Keep.local, Keep.cloud]) {
        final list = await checklist(a, 'Groceries', [
          'Milk $keep',
          'Bread $keep',
        ]);
        await everyone();
        await b.trash(list);
        await b.sync();
        await a.item(list, 'Milk $keep', {'content': 'Oat milk'});
        await a.removeItem(list, 'Bread $keep');
        await a.sync();
        final shown = await a.conflict();
        expect((shown.key.kind, shown.clash), ('note', Clash.trashed));
        expect(shown.note!['title'], 'Groceries');
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        expect(
          await b.items(list),
          keep == Keep.local ? ['Oat milk'] : ['Milk $keep', 'Bread $keep'],
        );
      }
    });

    test('a checklist deleted for good stays until the decision', () async {
      for (final keep in [Keep.local, Keep.cloud]) {
        final list = await checklist(a, 'Groceries', [
          'Milk $keep',
          'Bread $keep',
        ]);
        await everyone();
        await b.purge(list);
        await b.sync();
        await a.item(list, 'Milk $keep', {'content': 'Oat milk'});
        await a.sync();
        final shown = await a.conflict();
        expect((shown.key.kind, shown.clash), ('note', Clash.gone));
        expect(await a.items(list), ['Oat milk', 'Bread $keep']);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        expect(cloud.record('note', list), isNull);
        final notes = await b.store.list('note');
        expect(notes, hasLength(keep == Keep.local ? 1 : 0));
        if (keep == Keep.cloud) continue;
        expect(await b.items('${notes.single['note_id']}'), [
          'Oat milk',
          'Bread $keep',
        ]);
        await b.purge('${notes.single['note_id']}');
        await everyone();
      }
    });

    test('a device that is behind keeps the whole list', () async {
      for (final page in [1000, 1]) {
        cloud.page = page;
        final list = await checklist(a, 'List $page', ['x$page', 'y$page']);
        await a.sync();
        await b.sync();
        await b.item(list, 'y$page', {'completed': true});
        await b.sync();
        await b.purge(list);
        await b.sync();
        // Reads about its own new items only now, when they are gone.
        await a.sync();
        expect(await a.read('note', list), isNull);

        final other = await checklist(a, 'Other $page', ['1$page', '2$page']);
        await a.sync();
        await b.sync();
        await b.purge(other);
        await b.sync();
        await a.item(other, '1$page', {'completed': true});
        await a.sync();
        final shown = await a.conflict();
        expect((shown.key.id, shown.clash), (other, Clash.gone));
        expect(await a.items(other), ['1$page', '2$page']);
        expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
        await settled();
        final copy = (await b.store.list('note'))
            .singleWhere((note) => note['title'] == 'Other $page');
        expect(await b.items('${copy['note_id']}'), ['1$page', '2$page']);
      }
    });

    test('a complete re-read keeps an edited note that is gone', () async {
      final list = await checklist(a, 'Groceries', ['Milk', 'Bread']);
      await everyone();
      await b.purge(list);
      await b.sync();
      cloud.restart();
      await a.item(list, 'Milk', {'content': 'Oat milk'});
      await a.sync();
      expect((await a.conflict()).clash, Clash.gone);
      expect(await a.items(list), ['Oat milk', 'Bread']);
      await a.worker.resolve(await a.conflict(), Keep.local);
      await settled();
      expect(await b.store.list('note'), hasLength(1));
    });

    test('a note deleted here that has newer changes', () async {
      for (final (keep, forever) in [
        (Keep.local, false),
        (Keep.cloud, false),
        (Keep.local, true),
        (Keep.cloud, true),
      ]) {
        final id = await shared();
        await b.note(id, {'body': 'Newer'});
        await b.sync();
        await (forever ? a.purge(id) : a.trash(id));
        await a.sync();
        final shown = await a.conflict();
        expect(shown.clash, Clash.deletedHere);
        expect(cloud.record('note', id)!['trashed_at'], isNull);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        final note = cloud.record('note', id);
        if (keep == Keep.cloud) {
          expect(note!['trashed_at'], isNull);
          expect((await a.read('note', id))!['body'], 'Newer');
        } else {
          expect(note?['trashed_at'], forever ? isNull : isNotNull);
          expect(note == null, forever);
        }
      }
    });

    test('an edited item that was removed elsewhere', () async {
      final list = await checklist(a, 'Groceries', ['Milk', 'Bread']);
      await everyone();
      await b.removeItem(list, 'Milk');
      await b.sync();
      await a.item(list, 'Milk', {'content': 'Oat milk'});
      await a.sync();
      final shown = await a.conflict();
      expect((shown.key.kind, shown.clash), ('item', Clash.gone));
      expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
      await settled();
      expect(await b.items(list), ['Oat milk', 'Bread']);
      expect(cloud.record('item', 'Milk', list), isNull);
    });

    test('text and a deletion here do not hide the text there', () async {
      final id = await shared();
      await b.note(id, {'body': 'Theirs'});
      await b.trash(id);
      await b.sync();
      await a.note(id, {'title': 'Mine'});
      await a.trash(id);
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
      final note = cloud.record('note', id)!;
      expect((note['title'], note['body']), ('Mine', 'Theirs'));
      expect(note['trashed_at'], isNotNull);
    });
  });

  test('a list reordered on both sides is one decision', () async {
    for (final keep in [Keep.local, Keep.cloud]) {
      final names = ['1$keep', '2$keep', '3$keep'];
      final list = await checklist(a, 'List', names);
      await everyone();
      // Another item, and the same one with a change that has nothing to do
      // with the order.
      await b.item(list, names[2], {'position': '1'});
      await b.item(list, names[0], {'position': '9000'});
      await b.sync();
      await a.item(list, names[2], {'position': '1500'});
      await a.item(list, names[2], {'completed': true});
      await a.item(list, names[0], {'position': '2500'});
      await a.sync();
      final shown = await a.conflict();
      expect((shown.key.id, shown.clash), (list, Clash.order));
      expect(shown.localOrder, [names[2], names[1], names[0]]);
      expect(shown.cloudOrder, [names[2], names[1], names[0]]);
      expect(shown.canKeepBoth || shown.canMerge, isFalse);
      expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
      await settled();
      expect(
        cloud.record('item', names[2], list)!['position'],
        keep == Keep.local ? '1500' : '1',
      );
      expect(cloud.record('item', names[2], list)!['completed'], isTrue);
    }
  });

  group('labels', () {
    test('with the same name in another spelling are asked about', () async {
      for (final (keep, name) in [(Keep.cloud, 'work'), (Keep.local, 'Home')]) {
        final id = await shared();
        final theirs = keep == Keep.cloud ? 'Work' : 'home';
        await saveLabel(b.store, theirs);
        await saveLabel(a.store, name);
        final own =
            (await a.store.list('label'))
                    .firstWhere((l) => l['name'] == name)['label_id']!
                as String;
        await a.link(id, own, true);
        await b.sync();
        await a.sync();
        final shown = await a.conflict();
        expect(shown.clash, Clash.sameName);
        expect(shown.twin!['name'], theirs);
        expect((await a.store.syncCounts()).blocked, 1);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        final label = (await b.store.list('label')).firstWhere(
          (l) => '${l['name']}'.toLowerCase() == name.toLowerCase(),
        );
        expect(label['name'], keep == Keep.cloud ? theirs : name);
        expect(
          (await b.read('membership', '${label['label_id']}', id))!['linked'],
          isTrue,
        );
      }
    });

    test('renamed and removed, or removed and linked', () async {
      final id = await shared();
      await saveLabel(a.store, 'Work');
      await everyone();
      final label = (await a.store.list('label')).single['label_id']! as String;
      await b.change('label', label, 'label.remove', {});
      await b.sync();
      await a.link(id, label, true);
      await a.sync();
      final shown = await a.conflict();
      expect((shown.key.kind, shown.clash), ('label', Clash.gone));
      expect(await a.worker.resolve(shown, Keep.local), Resolution.confirmed);
      await settled();
      final again = (await b.store.list('label')).single;
      expect(again['name'], 'Work');
      expect(again['label_id'], isNot(label));
      expect(
        (await b.read('membership', '${again['label_id']}', id))!['linked'],
        isTrue,
      );
    });

    test('a taken name can be changed instead', () async {
      await saveLabel(a.store, 'One');
      await saveLabel(a.store, 'Two');
      await everyone();
      final one =
          (await a.store.list('label'))
                  .firstWhere((l) => l['name'] == 'One')['label_id']!
              as String;
      final two =
          (await a.store.list('label'))
                  .firstWhere((l) => l['name'] == 'Two')['label_id']!
              as String;
      await b.change('label', two, 'label.update', {'name': 'Three'});
      await b.sync();
      await a.change('label', one, 'label.update', {'name': 'three'});
      await a.sync();
      expect((await a.conflict()).clash, Clash.refused);
      expect((await a.conflict()).canKeepLocal, isFalse);
      await a.change('label', one, 'label.update', {'name': 'Four'});
      await settled();
      expect(cloud.record('label', one)!['name'], 'Four');
    });
  });

  group('reminders', () {
    Future<void> planned() async {
      await Schedules.save(a.store, _reminder);
      await everyone();
    }

    test('keep a new time and a new title', () async {
      await planned();
      await Schedules.save(b.store, {
        ..._reminder,
        'anchor': '2030-01-01T09:00',
      });
      await b.sync();
      await Schedules.save(a.store, {..._reminder, 'title': 'Pay rent'});
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await settled();
      final row = cloud.record('schedule', 'r')!;
      expect((row['title'], row['anchor']), ('Pay rent', '2030-01-01T09:00'));
    });

    test('ask about two times and never mix them', () async {
      for (final keep in [Keep.local, Keep.cloud]) {
        await planned();
        await Schedules.save(b.store, {
          ..._reminder,
          'repeat': 'WEEKLY',
          'message': 'There $keep',
        });
        await b.sync();
        await Schedules.save(a.store, {
          ..._reminder,
          'anchor': '2030-01-01T09:00',
        });
        await a.sync();
        final shown = await a.conflict();
        expect(shown.compared.clashes, {'time'});
        expect(shown.canKeepBoth, isFalse);
        // Until then this device keeps to its own time.
        expect((await a.read('schedule', 'r'))!['anchor'], '2030-01-01T09:00');
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        final row = cloud.record('schedule', 'r')!;
        expect(
          (row['anchor'], row['repeat']),
          keep == Keep.local
              ? ('2030-01-01T09:00', 'DAILY')
              : ('2030-01-01T08:00', 'WEEKLY'),
        );
        expect(row['message'], 'There $keep');
        expect(
          cloud.records.keys.where((key) => key.startsWith('schedule/')),
          hasLength(1),
        );
        await Schedules.save(a.store, _reminder);
        await everyone();
      }
    });

    test('deleted on one or both sides', () async {
      const gone = {'deleted': true, 'enabled': false};
      await planned();
      for (final device in [b, a]) {
        await device.change(
          'schedule',
          'r',
          'schedule.delete',
          {},
          draft: gone,
        );
        await device.sync();
        expect(await device.store.conflicts(), isEmpty);
      }
      await settled();

      for (final keep in [Keep.local, Keep.cloud]) {
        final row = {..._reminder, 'id': 'r-$keep'};
        await Schedules.save(a.store, row);
        await everyone();
        await b.change(
          'schedule',
          'r-$keep',
          'schedule.delete',
          {},
          draft: gone,
        );
        await b.sync();
        await Schedules.save(a.store, {...row, 'title': 'Mine'});
        await a.sync();
        final shown = await a.conflict();
        expect(shown.clash, Clash.gone);
        expect(await a.worker.resolve(shown, keep), Resolution.confirmed);
        await settled();
        final live = [
          for (final row in await b.store.list('schedule'))
            if (row['deleted'] != true) row['title'],
        ];
        expect(live, ['Mine'], reason: 'only the first one was kept');
      }
    });

    test('deleted here and changed elsewhere', () async {
      await planned();
      await Schedules.save(b.store, {
        ..._reminder,
        'anchor': '2030-01-01T09:00',
      });
      await b.sync();
      await a.change(
        'schedule',
        'r',
        'schedule.delete',
        {},
        draft: {'deleted': true, 'enabled': false},
      );
      await a.sync();
      final shown = await a.conflict();
      expect(shown.clash, Clash.deletedHere);
      await a.worker.resolve(shown, Keep.cloud);
      await settled();
      final row = (await a.read('schedule', 'r'))!;
      expect((row['deleted'], row['anchor']), (null, '2030-01-01T09:00'));
    });

    test('a rung single alarm gives way to a new time', () async {
      final alarm = {
        ..._reminder,
        'type': 'alarm',
        'repeat': 'ONCE',
        'anchor': '2026-01-01T08:00',
      };
      for (final (first, second) in [(a, b), (b, a)]) {
        await Schedules.save(a.store, alarm);
        await everyone();
        for (final device in [first, second]) {
          await Schedules.save(device.store, {
            ...alarm,
            if (device == a) 'enabled': false else 'anchor': '2030-01-01T09:00',
          });
        }
        await first.sync();
        await second.sync();
        expect(await second.store.conflicts(), isEmpty);
        await settled();
        final row = cloud.record('schedule', 'r')!;
        expect((row['anchor'], row['enabled']), ('2030-01-01T09:00', true));
      }
    });

    test('what happened to them is settled without a question', () async {
      await planned();
      Future<void> log(
        Installation device,
        String state, {
        bool reopen = false,
      }) => device.change(
        'occurrence',
        'r-1',
        'occurrence.save',
        {'state': state, if (reopen) 'reopen': true},
        parent: 'r',
        draft: {'state': state, 'id': 'r-1', 'parent': 'r'},
      );
      await log(b, 'completed');
      await b.sync();
      await log(a, 'delivered');
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      await everyone();
      expect((await a.read('occurrence', 'r-1', 'r'))!['state'], 'completed');
      // A late report on top of a known completion.
      await log(a, 'delivered');
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect(cloud.record('occurrence', 'r-1', 'r')!['state'], 'completed');
      // Taken back on both.
      for (final device in [b, a]) {
        await log(device, 'delivered', reopen: true);
      }
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect(cloud.record('occurrence', 'r-1', 'r')!['state'], 'delivered');
      // The reminder is gone, and its history with it.
      await b.change(
        'schedule',
        'r',
        'schedule.delete',
        {},
        draft: {'deleted': true, 'enabled': false},
      );
      await b.sync();
      await log(a, 'completed');
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect(await a.store.outstanding(), 0);
    });
  });

  test('two devices at the same time lose nothing', () async {
    final id = await shared();
    final list = await checklist(a, 'List', ['One', 'Two']);
    await everyone();
    await a.note(id, {'title': 'A'});
    await b.note(id, {'body': 'B'});
    await a.item(list, 'One', {'content': 'A'});
    await b.item(list, 'One', {'completed': true});
    await a.item(list, 'Two', {'content': 'A'});
    await b.item(list, 'Two', {'content': 'B'});
    await Future.wait([a.sync(), b.sync()]);
    await Future.wait([a.sync(), b.sync()]);
    final note = cloud.record('note', id)!;
    expect((note['title'], note['body']), ('A', 'B'));
    final one = cloud.record('item', 'One', list)!;
    expect((one['content'], one['completed']), ('A', true));
    final open = [...await a.conflicts(), ...await b.conflicts()];
    expect(open, hasLength(1));
    final asked = (await a.conflicts()).isEmpty ? b : a;
    final mine = asked == a ? 'A' : 'B';
    expect(open.single.local!['content'], mine);
    expect(
      await asked.worker.resolve(open.single, Keep.both),
      Resolution.confirmed,
    );
    await settled();
    expect((await a.items(list)).toSet(), {'A', 'B'});
    expect(await a.items(list), hasLength(3));
  });

  test('a record that never comes to rest does not hold up a run', () async {
    final id = await shared();
    await a.note(id, {'title': 'Mine'});
    var turn = 0;
    cloud.before = (name, params) async {
      if (name == 'mutate' && params['p_id'] == id && b.online) {
        b.online = false;
        final row = cloud.record('note', id)!;
        cloud.records['note/$id/null'] = {
          ...row,
          'body': 'B${turn++}',
          'version': '${int.parse('${row['version']}') + 1}',
        };
        b.online = true;
      }
    };
    await a.sync();
    cloud.before = null;
    expect(turn, lessThan(10));
    expect((await a.read('note', id))!['title'], 'Mine');
    await a.sync();
    expect(cloud.record('note', id)!['title'], 'Mine');
    expect(await a.conflicts(), isEmpty);
  });

  test('the session ends during a decision', () async {
    final id = await clash();
    final shown = await a.conflict();
    cloud.answer = (name, _, _) => {'status': 'auth_required'};
    expect(await a.worker.resolve(shown, Keep.cloud), Resolution.waiting);
    expect((await a.read('note', id))!['body'], 'A1');
    expect(cloud.record('note', id)!['body'], 'B1');
    // The account is closed while the server is being asked.
    cloud.answer = null;
    cloud.before = (_, _) async {
      cloud.before = null;
      await a.store.closeScope();
    };
    await expectLater(a.worker.resolve(shown, Keep.local), throwsA(anything));
    expect(cloud.record('note', id)!['body'], 'B1');
  });

  test('accounts never see each other’s conflicts', () async {
    final id = await clash();
    final other = Installation(FakeCloud('other'));
    addTearDown(other.store.closeScope);
    await createNote(other.store, id: id, title: 'Other account');
    await other.sync();
    expect(await other.conflicts(), isEmpty);
    expect(
      await other.store.decide(await a.conflict(), Keep.cloud),
      Decision.settled,
    );
    expect((await other.read('note', id))!['title'], 'Other account');
    expect(await a.conflicts(), hasLength(1));
    // Answers for another account are not taken over either.
    cloud.answer = (_, _, answer) => {...answer, 'account_id': 'other'};
    final shown = await a.conflict();
    expect(await a.worker.resolve(shown, Keep.cloud), Resolution.waiting);
    expect((await a.read('note', id))!['body'], 'A1');
  });

  test('conflicts of the previous version are repaired', () async {
    final folder = Directory.systemTemp.createTempSync('dayora-upgrade');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/a.sqlite');
    await a.store.closeScope();
    a = Installation.on(cloud.call, 'owner', file: file);
    final asked = await clash();
    final equal = await shared(title: 'Equal');
    final pinned = await shared(title: 'Pinned');
    final waiting = await shared(title: 'Waiting');
    await a.sync();
    await a.note(waiting, {'body': 'Later'});
    await a.store.closeScope();

    // As M5.3.2 leaves it: no base, an old snapshot, and a working copy that a
    // complete re-read has replaced.
    final db = sqlite.sqlite3.open(file.path)..execute('PRAGMA user_version=2');
    for (final (table, columns) in [
      ('outbox', ['base', 'made', 'resolves']),
      ('conflicts', ['choice', 'seen']),
      ('sync_state', ['checked']),
    ]) {
      for (final column in columns) {
        db.execute('ALTER TABLE $table DROP COLUMN $column');
      }
    }
    void blocked(String note, String field, String command, Object value) {
      final json = value is String ? '"$value"' : '$value';
      db
        ..execute(
          "INSERT INTO outbox(owner,op,cmd,kind,id,parent,group_id,expected,body,draft,blocked) "
          "VALUES('owner','op-$note','$command','note','$note','','$note','0','{\"$field\":$json}',"
          "'{\"note_id\":\"$note\",\"title\":\"Kept\",\"$field\":$json,\"version\":\"0\"}',1)",
        )
        ..execute(
          "INSERT INTO conflicts VALUES('owner','op-$note','{\"$field\":$json}',NULL,'recovery')",
        );
    }

    blocked(equal, 'body', 'note.update', 'Body');
    blocked(pinned, 'pinned', 'note.pin', true);
    db
      ..execute(
        "UPDATE records SET payload=(SELECT payload FROM shadow s WHERE s.id=records.id) WHERE id='$asked'",
      )
      ..close();

    a.open();
    final base = (await a.store.pending())
        .firstWhere((edit) => edit.key.id == waiting)
        .base;
    expect(base!['body'], 'Body');
    await a.sync();
    final shown = await a.conflict();
    expect(shown.key.id, asked);
    expect((shown.local!['body'], shown.cloud!['body']), ('A1', 'B1'));
    expect(cloud.record('note', pinned)!['pinned'], isTrue);
    expect(cloud.record('note', waiting)!['body'], 'Later');
    await a.worker.resolve(shown, Keep.local);
    await settled();
    expect(cloud.record('note', asked)!['body'], 'A1');
    await a.store.closeScope();
  });

  test('a change on a text without an earlier version is sent', () async {
    final store = AccountStore(
      AccountDatabase(NativeDatabase.memory(), 'owner'),
    );
    addTearDown(store.closeScope);
    await createNote(store, title: 'New');
    final edit = (await store.pending()).single;
    expect((edit.base, edit.expected, edit.resolves), (null, null, false));
    expect(edit.made, isNotNull);
  });
}
