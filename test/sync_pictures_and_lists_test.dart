import 'dart:convert';
import 'dart:io';

import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/note_images.dart';
import 'package:dayora/features/notes/note_picture.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/reminders/pages.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'support/account_fixture.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

AccountStore memory() =>
    AccountStore(AccountDatabase(NativeDatabase.memory(), testOwner));

Future<AccountStore> start(WidgetTester t, [String path = '/notes']) async {
  t.view
    ..physicalSize = const Size(452, 985)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final store = memory();
  await startWorkspace(t, store: store);
  await go(t, path);
  return store;
}

Future<void> go(WidgetTester t, String path) async {
  GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
  await t.pumpAndSettle();
}

Future<void> hit(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Server that accepts everything unless [answer] says otherwise.
class FakeServer {
  String epoch = '1';
  final sent = <Document>[];
  final entities = <String, Document>{};
  Future<Document?> Function(Document params)? answer;

  Document scoped(Document fields) => {
    'status': 'accepted',
    'account_id': testOwner,
    'epoch': epoch,
    ...fields,
  };

  Future<Document> call(String name, Document params) async {
    switch (name) {
      case 'sync_state':
        return scoped({'head': '0', 'floor': '0'});
      case 'snapshot_page':
        return scoped({
          'start': '0',
          'kind': params['p_kind'],
          'more': false,
          'records': <Object?>[],
        });
      case 'pull':
        return scoped({
          'after': '0',
          'upper': '0',
          'more': false,
          'groups': <Object?>[],
        });
      case 'get_entity':
        return {'value': entities[params['p_id']]};
      case 'mutate':
        sent.add(params);
        return await answer?.call(params) ??
            {'status': 'accepted', 'version': '9'};
    }
    throw StateError(name);
  }
}

void main() {
  group('sync now', () {
    late AccountStore store;
    late FakeServer server;
    late SyncWorker worker;
    setUp(() async {
      store = memory();
      server = FakeServer();
      worker = SyncWorker(store, server.call);
      await worker.run();
    });
    tearDown(() => store.closeScope());

    test('sends more than one page of changes in one go', () async {
      for (var i = 0; i < 120; i++) {
        await createNote(store, title: 'Note $i');
      }
      await worker.run(force: true);
      expect(await store.outstanding(), 0);
      expect(server.sent, hasLength(120));
      expect(worker.status, isNull);
    });

    test('sends changes that were waiting for another attempt', () async {
      await createNote(store, title: 'Later');
      final later = DateTime.now().millisecondsSinceEpoch + 100000;
      await store.db.customStatement('UPDATE outbox SET due=$later,attempts=3');
      await worker.run();
      expect(await store.outstanding(), 1);
      expect(worker.status, isNotNull, reason: 'it must not claim success');
      await worker.run(force: true);
      expect(await store.outstanding(), 0);
      expect(worker.status, isNull);
    });

    test('one refused change does not hold back other notes', () async {
      final bad = await createNote(store, title: 'Bad');
      final good = await createNote(store, title: 'Good');
      server.answer = (p) async => p['p_id'] == bad
          ? throw const PostgrestException(message: 'no', code: '22023')
          : null;
      final before = worker.lastSuccessfulSync;
      await worker.run(force: true);
      expect(server.sent.map((p) => p['p_id']), contains(good));
      expect((await store.pending()).single.key.id, bad);
      expect(worker.status, contains('could not be sent'));
      expect(worker.lastSuccessfulSync, before);
      server.answer = null;
      await worker.run(force: true);
      expect(await store.outstanding(), 0);
    });

    test('a lost connection keeps every change', () async {
      await createNote(store, title: 'One');
      await createNote(store, title: 'Two');
      server.answer = (_) async => throw const SocketException('offline');
      await worker.run(force: true);
      expect(server.sent, hasLength(1));
      expect(await store.outstanding(), 2);
      expect(worker.status, startsWith('Saved on this device'));
    });

    test('a tap during a run is followed by another run', () async {
      await createNote(store, title: 'First');
      server.answer = (_) async {
        server.answer = null;
        await createNote(store, title: 'Second');
        await store.db.customStatement(
          'UPDATE outbox SET due=${DateTime.now().millisecondsSinceEpoch + 90000} '
          "WHERE draft LIKE '%Second%'",
        );
        return null;
      };
      final first = worker.run();
      expect(worker.synchronizing, isTrue);
      await Future.wait([first, worker.run(force: true)]);
      expect(await store.outstanding(), 0);
    });

    test('a new server epoch is not shown as a conflict', () async {
      await createNote(store, title: 'Moved');
      server.answer = (p) async {
        if (p['p_epoch'] == '2') return null;
        server.epoch = '2';
        return {'status': 'stale_epoch'};
      };
      await worker.run(force: true);
      expect(await store.conflicts(), isEmpty);
      expect(await store.outstanding(), 0);
    });

    Future<String> clash(Document remote) async {
      final id = await createNote(store, title: 'Mine', body: 'Old');
      await worker.run(force: true);
      server.entities[id] = {
        'account_id': testOwner,
        'note_id': id,
        'kind': 'text',
        'color_id': 'plain',
        'pinned': false,
        'version': '5',
        ...remote,
      };
      await store.edit(
        NoteKey('note', id),
        'note.update',
        {'title': 'Mine too'},
        {'title': 'Mine too'},
      );
      server.answer = (_) async => {'status': 'conflict'};
      await worker.run(force: true);
      server.answer = null;
      return id;
    }

    test('my version can be sent over the newer server copy', () async {
      final id = await clash({'title': 'Theirs', 'body': 'New'});
      final op = (await store.conflicts()).single['op']! as String;
      expect((await store.syncCounts()).blocked, 1);
      final conflict = (await store.syncConflicts()).single;
      expect(conflict.edits.map((edit) => edit.opId), contains(op));
      expect(conflict.canKeepLocal, isTrue);
      expect(await store.decide(conflict, Keep.local), Decision.done);
      final note = await store.read(NoteKey('note', id));
      expect(note?['title'], 'Mine too');
      expect(
        note?['body'],
        'New',
        reason: 'untouched fields follow the server',
      );
      await worker.run(force: true);
      expect(server.sent.last['p_expected'], '5');
      expect(server.sent.last['p_op_id'], isNot(op));
      expect(await store.outstanding(), 0);
      expect(await store.conflicts(), isEmpty);
    });

    test('the server state replaces the blocked change', () async {
      final id = await clash({'title': 'Theirs', 'body': 'New'});
      await store.discardConflict(
        (await store.conflicts()).single['op']! as String,
      );
      expect((await store.read(NoteKey('note', id)))?['title'], 'Theirs');
      expect(await store.outstanding(), 0);
      expect(await store.conflicts(), isEmpty);
      await worker.run(force: true);
      expect(worker.status, isNull);
    });

    test('identical edits on both sides resolve themselves', () async {
      await clash({'title': 'Mine too', 'body': 'New'});
      expect(await store.conflicts(), isEmpty);
      expect(await store.outstanding(), 0);
    });
  });

  group('note pictures', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('dayora-images'));
    tearDown(() => root.deleteSync(recursive: true));
    const a = '11111111-1111-4111-8111-111111111111';
    const b = '22222222-2222-4222-8222-222222222222';

    File source(String name) =>
        File('${root.path}/$name')..writeAsBytesSync(_png);

    test('are kept in order, reopened, removed and swept', () async {
      final folder = Directory('${root.path}/images');
      final images = await NoteImages.open(folder);
      await images.add(a, [source('one.png'), source('two.jpg')]);
      await images.add(a, [source('three.heic')]);
      await images.add(b, [source('four.png')]);
      final again = await NoteImages.open(folder);
      expect(again.of(a).map((f) => f.path.split('.').last), [
        'png',
        'jpg',
        'img',
      ]);
      await again.remove(a, again.of(a).first);
      expect(again.of(a), hasLength(2));
      await again.keepOnly({a});
      expect(again.of(b), isEmpty);
      expect(Directory('${folder.path}/$b').existsSync(), isFalse);
      expect((await NoteImages.open(folder)).of(a), hasLength(2));
      await expectLater(
        again.add('../x', [source('x.png')]),
        throwsArgumentError,
      );
    });

    test('a picture is content, and goes when its note is purged', () async {
      final store = memory()
        ..images = await NoteImages.open(Directory('${root.path}/images'));
      addTearDown(store.closeScope);
      final id = await createNote(store);
      await store.images!.add(id, [source('one.png')]);
      expect(await store.discardEmptyNote(id), isFalse);
      await copyNotes(store, [id]);
      final copy = (await store.list('note'))
          .map((n) => n['note_id']! as String)
          .firstWhere((n) => n != id);
      expect(store.images!.of(copy), hasLength(1));
      await store.edit(NoteKey('note', id), 'note.purge', {}, {});
      await store.sweepImages();
      // The notes of the server are not known before the first synchronization.
      expect(store.images!.of(id), hasLength(1));
      await store.db.customStatement("UPDATE sync_state SET epoch='1'");
      await store.sweepImages();
      expect(store.images!.of(id), isEmpty);
      expect(store.images!.of(copy), hasLength(1));
    });

    testWidgets('show on the card and in the editor', (t) async {
      final store = await start(t);
      final id = await createNote(store, title: 'Holiday');
      await t.runAsync(() async {
        store.images = await NoteImages.open(Directory('${root.path}/images'));
        await store.images!.add(id, [source('one.png'), source('two.png')]);
      });
      store.changed();
      await t.pumpAndSettle();
      expect(find.byType(NotePicture), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      await go(t, '/notes/edit/$id');
      expect(find.byTooltip('Remove picture'), findsNWidgets(2));
      await hit(t, find.byTooltip('Add to note'));
      expect(find.text('Image'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('lists', () {
    testWidgets('add item opens an item with the cursor in it', (t) async {
      final store = await start(t);
      await hit(t, find.byTooltip('New note'));
      expect(find.text('Text'), findsOneWidget);
      final menu = find.ancestor(
        of: find.text('Text'),
        matching: find.byType(Material),
      );
      expect(t.getSize(menu.first).width, lessThan(200));
      await hit(t, find.text('List'));
      final boxes = find.byType(Checkbox);
      // A new list already has its first item.
      expect(boxes, findsOneWidget);
      expect(find.text('New item'), findsNothing);
      expect(t.testTextInput.hasAnyClients, isTrue);
      t.testTextInput.enterText('Milk');
      await t.pump();
      await hit(t, find.text('Add item'));
      expect(boxes, findsNWidgets(2));
      t.testTextInput.enterText('Tea\n');
      await t.pumpAndSettle();
      // Enter keeps going with a new, focused item.
      expect(boxes, findsNWidgets(3));
      t.testTextInput.enterText('Eggs');
      await t.pump();
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      final items = await store.list('item')
        ..sort(
          (a, b) => '${a['position']}'
              .padLeft(9)
              .compareTo('${b['position']}'.padLeft(9)),
        );
      expect(items.map((i) => i['content']), ['Milk', 'Tea', 'Eggs']);
    });

    testWidgets('an empty item stays when it loses focus', (t) async {
      final store = await start(t);
      await go(
        t,
        '/notes/edit/33333333-3333-4333-8333-333333333333?new=checklist',
      );
      await t.showKeyboard(find.byType(TextField).first);
      await t.pumpAndSettle();
      // The first one stays, so a new list is never bare.
      expect(find.byType(Checkbox), findsOneWidget);
      expect(await store.list('note'), isEmpty);
      await t.enterText(find.byType(TextField).last, 'Milk');
      await hit(t, find.text('Add item'));
      expect(find.byType(Checkbox), findsNWidgets(2));
      await t.showKeyboard(find.byType(TextField).first);
      await t.pumpAndSettle();
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect((await store.list('item')).map((i) => i['content']), ['Milk', '']);
    });
  });

  testWidgets('the selection bar has no reminder action', (t) async {
    final store = await start(t);
    await createNote(store, title: 'Pick me');
    await t.pumpAndSettle();
    await t.longPress(find.text('Pick me'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Pin'), findsOneWidget);
    expect(find.byTooltip('Add reminder'), findsNothing);
  });

  testWidgets('the sort menu grows and fades', (t) async {
    await start(t);
    await t.tap(find.byTooltip('Sort notes'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final heading = find.text('Sort by');
    final box = find.ancestor(of: heading, matching: find.byType(Material));
    final part = t.getSize(box.first).height;
    await t.pumpAndSettle();
    final full = t.getSize(box.first).height;
    expect(part, lessThan(full));
    await t.tapAt(const Offset(20, 900));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    expect(t.getSize(box.first).height, lessThan(full));
    await t.pumpAndSettle();
    expect(heading, findsNothing);
  });

  testWidgets('the notes count on Home opens the library', (t) async {
    final store = await start(t, '/home');
    await hit(t, find.text('Notes').first);
    expect(find.byType(NotesLibrary), findsOneWidget);
    expect(find.byType(NoteEditor), findsNothing);
    expect(await store.list('note'), isEmpty);
  });

  testWidgets('settings icons all use the accent', (t) async {
    await start(t, '/settings');
    for (final label in [
      'Appearance',
      'Alarm preferences',
      'Device management',
      'Permission management',
      'Synchronization',
      'Export data',
      'Profile and account',
    ]) {
      final row = find.widgetWithText(RowTile, label);
      await t.ensureVisible(row);
      expect(
        t.widget<RowTile>(row).iconColor,
        t.element(row).palette.action,
        reason: label,
      );
    }
  });

  testWidgets('alarm and reminder cards share one shape', (t) async {
    final store = memory();
    addTearDown(store.closeScope);
    final shapes = <(double, EdgeInsets, double)>[];
    for (final type in ['alarm', 'reminder']) {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: dayoraTheme(Palette.light),
            home: Scaffold(
              body: ListView(
                children: [
                  ScheduleTile(store, {
                    'id': type,
                    'type': type,
                    'title': type == 'alarm' ? 'Alarm' : 'Water plants',
                    'enabled': false,
                    'repeat': 'DAILY',
                    'days': <int>[],
                    'anchor': '2026-12-27T07:30',
                    'priority': 'Normal',
                  }),
                ],
              ),
            ),
          ),
        ),
      );
      final card = find.byType(SurfaceCard);
      final w = t.widget<SurfaceCard>(card);
      shapes.add((w.radius, w.padding, t.getSize(card).height));
    }
    expect(shapes.first, shapes.last);
  });
}
