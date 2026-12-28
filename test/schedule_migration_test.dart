import 'dart:io';

import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/synchronization/conflicts.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/devices.dart';
import 'support/fake_cloud.dart';

void main() {
  test('v1 migration preserves pending notes and scopes occurrences', () async {
    final directory = await Directory.systemTemp.createTemp('dayora-v1-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/account.sqlite');
    const owner = '81000000-0000-4000-8000-000000000001';
    final previous = sqlite3.open(file.path);
    previous.execute('''
      CREATE TABLE owner(id TEXT PRIMARY KEY NOT NULL);
      INSERT INTO owner VALUES ('$owner');
      CREATE TABLE records(
        owner TEXT NOT NULL REFERENCES owner(id),
        kind TEXT NOT NULL CHECK(kind IN ('profile','preferences','note','item','label','membership')),
        id TEXT NOT NULL, parent TEXT NOT NULL, payload TEXT NOT NULL,
        version TEXT, retired INTEGER NOT NULL DEFAULT 0 CHECK(retired IN (0,1)),
        note_kind TEXT GENERATED ALWAYS AS (CASE WHEN kind IN ('item','membership') THEN 'note' END),
        note_id TEXT GENERATED ALWAYS AS (CASE WHEN kind IN ('item','membership') THEN parent END),
        label_kind TEXT GENERATED ALWAYS AS (CASE WHEN kind='membership' THEN 'label' END),
        label_id TEXT GENERATED ALWAYS AS (CASE WHEN kind='membership' THEN id END),
        dependency_parent TEXT GENERATED ALWAYS AS (''),
        PRIMARY KEY(owner,kind,id,parent),
        FOREIGN KEY(owner,note_kind,note_id,dependency_parent) REFERENCES records(owner,kind,id,parent) ON DELETE CASCADE,
        FOREIGN KEY(owner,label_kind,label_id,dependency_parent) REFERENCES records(owner,kind,id,parent) ON DELETE CASCADE
      );
      CREATE INDEX records_parent ON records(owner,kind,parent);
      INSERT INTO records VALUES ('$owner','note','n','','{"title":"draft"}',NULL,0);
      INSERT INTO records VALUES ('$owner','item','i','n','{"content":"milk"}',NULL,0);
      CREATE TABLE outbox(
        seq INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT NOT NULL REFERENCES owner(id),
        op TEXT NOT NULL UNIQUE, cmd TEXT NOT NULL, kind TEXT NOT NULL,
        id TEXT NOT NULL, parent TEXT NOT NULL, group_id TEXT NOT NULL,
        expected TEXT, epoch TEXT, body TEXT NOT NULL, draft TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0, due INTEGER NOT NULL DEFAULT 0,
        blocked INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE conflicts(
        owner TEXT NOT NULL REFERENCES owner(id), op TEXT PRIMARY KEY NOT NULL,
        local TEXT NOT NULL, remote TEXT, reason TEXT NOT NULL
      );
      CREATE TABLE shadow(
        owner TEXT NOT NULL REFERENCES owner(id), kind TEXT NOT NULL, id TEXT NOT NULL,
        parent TEXT NOT NULL, payload TEXT NOT NULL, version TEXT, retired INTEGER NOT NULL,
        PRIMARY KEY(owner,kind,id,parent)
      );
      CREATE TABLE sync_state(
        owner TEXT PRIMARY KEY NOT NULL REFERENCES owner(id), epoch TEXT, cursor TEXT NOT NULL DEFAULT '0'
      );
      INSERT INTO sync_state(owner,epoch,cursor) VALUES ('$owner','7','42');
      INSERT INTO outbox(owner,op,cmd,kind,id,parent,group_id,body,draft)
        VALUES ('$owner','pending','note.create','note','n','','n','{}','{"title":"draft"}');
      PRAGMA user_version=1;
    ''');
    previous.close();
    final store = AccountStore(AccountDatabase(NativeDatabase(file), owner));
    addTearDown(store.closeScope);
    expect((await store.list('note')).single['title'], 'draft');
    expect((await store.list('item')).single['content'], 'milk');
    expect((await store.pending()).single.opId, 'pending');
    final state = await store.db.customSelect('SELECT * FROM sync_state').get();
    expect(state.single.data, {
      'owner': owner,
      'epoch': '7',
      'cursor': '42',
      'checked': null,
    });
    const occurrence = NoteKey('occurrence', 'o', 's');
    await expectLater(
      store.edit(occurrence, 'occurrence.record', {}, {}),
      throwsA(isA<SqliteException>()),
    );
    expect(await store.outstanding(), 1);
    await store.edit(const NoteKey('schedule', 's'), 'schedule.create', {}, {
      'title': 'Morning',
    });
    await store.edit(occurrence, 'occurrence.record', {}, {'status': 'missed'});
    expect((await store.read(occurrence))?['status'], 'missed');
    expect(await store.outstanding(), 3);
  });

  test('v2 update keeps a conflict and every waiting change', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final directory = await Directory.systemTemp.createTemp('dayora-v2-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/account.sqlite');
    final cloud = FakeCloud('81000000-0000-4000-8000-000000000001');
    final here = Installation.on(cloud.call, cloud.owner, file: file);
    final there = Installation(cloud);
    addTearDown(() async {
      await here.store.closeScope();
      await there.store.closeScope();
    });
    final trip = await createNote(here.store, title: 'Trip', body: 'Plan');
    final shop = await createNote(here.store, title: 'Shop', body: 'Milk');
    await here.sync();
    await there.sync();
    await there.note(trip, {'body': 'By car'});
    await there.sync();
    await here.note(trip, {'body': 'By train'});
    await here.sync();
    expect((await here.conflict()).cloud!['body'], 'By car');
    here.online = false;
    await here.note(shop, {'body': 'Milk and bread'});
    await here.note(shop, {'title': 'Shopping'});
    final offline = await createNote(here.store, title: 'Written offline');
    final before = await here.store.pending();
    await here.store.closeScope();

    // The file as version 2 left it: the same tables without the new columns.
    final old = sqlite3.open(file.path);
    for (final column in [
      'outbox DROP COLUMN base',
      'outbox DROP COLUMN made',
      'outbox DROP COLUMN resolves',
      'conflicts DROP COLUMN choice',
      'conflicts DROP COLUMN seen',
      'sync_state DROP COLUMN checked',
    ]) {
      old.execute('ALTER TABLE $column');
    }
    old
      ..execute('PRAGMA user_version=2')
      ..close();

    here.open();
    final after = await here.store.pending();
    expect(
      [for (final e in after) (e.opId, e.expected, e.blocked, '${e.draft}')],
      [for (final e in before) (e.opId, e.expected, e.blocked, '${e.draft}')],
    );
    expect(after.where((e) => e.blocked).single.key.id, trip);
    // Only the first change to a note is known to rest on the cloud's copy.
    expect(
      [for (final e in after.where((e) => e.key.id == shop)) e.base?['body']],
      ['Milk', null],
    );
    expect(await here.store.checkedAt(), isNull);
    expect((await here.read('note', trip))!['body'], 'By train');

    // The other device went on. The old conflict now shows the real version.
    await there.note(trip, {'body': 'By plane'});
    await there.sync();
    here.online = true;
    await here.sync();
    final conflict = await here.conflict();
    expect(conflict.local!['body'], 'By train');
    expect(conflict.cloud!['body'], 'By plane');
    expect(cloud.record('note', shop)!['body'], 'Milk and bread');
    expect(cloud.record('note', shop)!['title'], 'Shopping');
    expect(cloud.record('note', offline)!['title'], 'Written offline');
    expect(await here.store.checkedAt(), isNotNull);
  });
}
