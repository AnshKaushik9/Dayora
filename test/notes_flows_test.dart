import 'dart:async';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/app/shell.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

/// Fails or holds one command so error and in-flight states can be checked.
class TrickyStore extends AccountStore {
  TrickyStore() : super(AccountDatabase(NativeDatabase.memory(), testOwner));
  String? failing;
  Completer<void>? hold;

  @override
  Future<void> edit(
    NoteKey key,
    String command,
    Document body,
    Document projection,
  ) async {
    if (command == failing) throw StateError('disk');
    await hold?.future;
    return super.edit(key, command, body, projection);
  }
}

ProviderContainer scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(DayoraApp)), listen: false);
AccountStore storeOf(WidgetTester t) =>
    scope(t).read(accountRuntimeProvider)!.store!;
GoRouter routerOf(WidgetTester t) => scope(t).read(routerProvider);
String pathOf(WidgetTester t) =>
    routerOf(t).routerDelegate.currentConfiguration.uri.path;

Future<void> openNotes(WidgetTester t, {AccountStore? store}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(393, 852);
  addTearDown(t.view.reset);
  await startWorkspace(t, store: store);
  await t.tap(find.byKey(const ValueKey('nav-notes')));
  await t.pumpAndSettle();
}

Future<void> hit(WidgetTester t, Finder target) async {
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> openLabels(WidgetTester t, {AccountStore? store}) async {
  await openNotes(t, store: store);
  await hit(t, find.byTooltip('Open menu'));
  await hit(t, find.text('Edit'));
}

/// Opens an editor through the plus menu.
Future<void> create(WidgetTester t, String kind) async {
  await hit(t, find.byTooltip('New note'));
  await hit(t, find.text(kind));
}

Future<void> open(WidgetTester t, String id) async {
  routerOf(t).go('/notes/edit/$id');
  await t.pumpAndSettle();
}

Finder field(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
);

Future<void> expectNothingStored(AccountStore store) async {
  for (final kind in ['note', 'item', 'membership']) {
    final rows = await store.db
        .customSelect("SELECT id FROM records WHERE kind='$kind'")
        .get();
    expect(rows, isEmpty, reason: kind);
  }
  expect(await store.pending(), isEmpty);
}

void main() {
  group('01 labels', () {
    Future<void> submit(WidgetTester t, String name) async {
      await hit(t, find.text('Create new label'));
      await t.enterText(find.byType(TextField), name);
      await hit(t, find.byTooltip('Save label'));
    }

    testWidgets('creating one closes the field and keeps Back working', (
      t,
    ) async {
      await openLabels(t);
      await submit(t, '  Home  ');
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Home'), findsOneWidget);
      expect((await storeOf(t).list('label')).single['name'], 'Home');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(pathOf(t), '/notes');
    });

    testWidgets('empty, duplicate, cancel and reopen', (t) async {
      await openLabels(t);
      await submit(t, '   ');
      expect(find.text('Enter a label name.'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Work');
      await t.pump();
      expect(find.text('Enter a label name.'), findsNothing);
      await hit(t, find.byTooltip('Save label'));
      await submit(t, ' WORK ');
      expect(
        find.text('You already have a label with this name.'),
        findsOneWidget,
      );
      await hit(t, find.byTooltip('Cancel'));
      await hit(t, find.text('Create new label'));
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(await storeOf(t).list('label'), hasLength(1));
      expect((await storeOf(t).pending()).map((e) => e.command), [
        'label.create',
      ]);
    });

    testWidgets('rapid taps save once and show progress', (t) async {
      final store = TrickyStore()..hold = Completer();
      await openLabels(t, store: store);
      await hit(t, find.text('Create new label'));
      await t.enterText(find.byType(TextField), 'Once');
      await t.tap(find.byTooltip('Save label'));
      await t.tap(find.byTooltip('Save label'), warnIfMissed: false);
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      store.hold!.complete();
      store.hold = null;
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(await store.list('label'), hasLength(1));
    });

    testWidgets('going back during the save still saves', (t) async {
      final store = TrickyStore()..hold = Completer();
      await openLabels(t, store: store);
      await hit(t, find.text('Create new label'));
      await t.enterText(find.byType(TextField), 'Late');
      await t.tap(find.byTooltip('Save label'));
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 20));
      store.hold!.complete();
      store.hold = null;
      await t.pumpAndSettle();
      expect(pathOf(t), '/notes');
      expect((await store.list('label')).single['name'], 'Late');
    });

    testWidgets('a failed save keeps the text and explains', (t) async {
      final store = TrickyStore()..failing = 'label.create';
      await openLabels(t, store: store);
      await submit(t, 'Keep me');
      expect(
        find.text('Couldn’t save this label. Please try again.'),
        findsOneWidget,
      );
      store.failing = null;
      await hit(t, find.byTooltip('Save label'));
      expect(find.text('Keep me'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('renaming and the display name dialog close cleanly', (
      t,
    ) async {
      await openLabels(t);
      await submit(t, 'Old');
      await hit(t, find.byTooltip('Rename label'));
      await t.enterText(find.byType(TextField), 'New');
      await hit(t, find.byTooltip('Save label'));
      expect(find.text('New'), findsOneWidget);
      expect(find.text('Old'), findsNothing);
      routerOf(t).go('/settings/profile');
      await t.pumpAndSettle();
      await t.ensureVisible(find.textContaining('isplay name').first);
      await hit(t, find.textContaining('isplay name').first);
      await t.enterText(find.byType(TextField), 'Sam');
      await hit(t, find.text('Save'));
      expect(find.text('Sam'), findsWidgets);
    });

    test('labels stay with their account', () async {
      final one = AccountStore(AccountDatabase(NativeDatabase.memory(), 'a'));
      final two = AccountStore(AccountDatabase(NativeDatabase.memory(), 'b'));
      addTearDown(two.closeScope);
      expect(await saveLabel(one, 'Private'), isNull);
      expect(await two.list('label'), isEmpty);
      expect(await saveLabel(two, 'Private'), isNull);
      await one.closeScope();
      expect(await saveLabel(one, 'After sign-out'), isNotNull);
      expect(await two.list('label'), hasLength(1));
    });
  });

  group('02 archive', () {
    testWidgets('returns to Notes above the bar and Undo restores it', (
      t,
    ) async {
      await openNotes(t);
      final store = storeOf(t);
      final other = await createNote(store, title: 'Other');
      final id = await createNote(
        store,
        title: 'Trip',
        body: 'Pack',
        color: 'blue',
        pinned: true,
      );
      expect(await saveLabel(store, 'Travel'), isNull);
      final label = (await store.list('label')).single['label_id']! as String;
      await store.edit(
        NoteKey('membership', label, id),
        'membership.link',
        {},
        {'note_id': id, 'label_id': label, 'linked': true},
      );
      final before = await store.read(NoteKey('note', id));
      // Entered from Home.
      routerOf(t).go('/home');
      await t.pumpAndSettle();
      await open(t, id);
      await t.enterText(field('Title'), 'Trip to Rome');
      await hit(t, find.byTooltip('Archive'));
      expect(pathOf(t), '/notes');
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.text('Note archived'), findsOneWidget);
      expect(find.text('Trip to Rome'), findsNothing);
      expect(
        t.getRect(find.byType(SnackBar)).bottom,
        lessThanOrEqualTo(t.getRect(find.byType(BranchNavigation)).top + 6),
      );
      // A second archive replaces the message instead of stacking it.
      await hit(t, find.text('Undo'));
      expect(find.text('Trip to Rome'), findsOneWidget);
      final after = await store.read(NoteKey('note', id));
      expect(after!['archived_at'], isNull);
      for (final key in ['body', 'color_id', 'pinned', 'kind']) {
        expect(after[key], before![key], reason: key);
      }
      expect(
        (await store.list('membership', parent: id)).single['linked'],
        isTrue,
      );
      expect(await store.list('note'), hasLength(2));
      expect((await store.read(NoteKey('note', other)))!['title'], 'Other');
      expect(
        (await store.pending())
            .where((e) => e.group == id)
            .map((e) => e.command),
        [
          'note.create',
          'membership.link',
          'note.update',
          'note.archive',
          'note.archive',
        ],
      );
    });

    testWidgets('a checklist keeps its unsaved item and the notice expires', (
      t,
    ) async {
      await openNotes(t);
      final store = storeOf(t);
      await create(t, 'List');
      await t.enterText(field('Title'), 'Shop');
      await t.enterText(field('List item'), 'Milk');
      await hit(t, find.byTooltip('Archive'));
      expect(find.text('Note archived'), findsOneWidget);
      expect((await store.list('item')).single['content'], 'Milk');
      expect((await store.list('note')).single['archived_at'], isNotNull);
      await t.pump(const Duration(seconds: 7));
      await t.pumpAndSettle();
      expect(find.text('Note archived'), findsNothing);
      expect((await store.list('note')).single['archived_at'], isNotNull);
    });

    testWidgets('a failure keeps the note open and claims nothing', (t) async {
      final store = TrickyStore();
      await openNotes(t, store: store);
      final id = await createNote(store, title: 'Stay');
      await open(t, id);
      store.failing = 'note.archive';
      await hit(t, find.byTooltip('Archive'));
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(find.text('Note archived'), findsNothing);
      expect(
        find.text('Couldn’t archive this note. Please try again.'),
        findsOneWidget,
      );
      store.failing = null;
      await hit(t, find.byTooltip('Archive'));
      expect(find.text('Note archived'), findsOneWidget);
      expect(
        find.text('Couldn’t archive this note. Please try again.'),
        findsNothing,
      );
    });

    test('Undo leaves newer states alone', () async {
      final store = AccountStore(
        AccountDatabase(NativeDatabase.memory(), 'owner'),
      );
      final id = await createNote(store, title: 'Moved on');
      final key = NoteKey('note', id);
      await undoArchive(store, id);
      await store.edit(
        key,
        'note.archive',
        {'archived': true},
        {'archived_at': '2026-01-01T00:00:00Z'},
      );
      await store.edit(key, 'note.trash', {}, {
        'trashed_at': '2026-01-02T00:00:00Z',
      });
      final edits = (await store.pending()).length;
      await undoArchive(store, id);
      await undoArchive(store, 'missing');
      expect(await store.pending(), hasLength(edits));
      await store.closeScope();
      await expectLater(undoArchive(store, id), throwsStateError);
    });
  });

  group('05 empty notes', () {
    for (final kind in ['Text', 'List']) {
      testWidgets('$kind leaves nothing behind, however it is closed', (
        t,
      ) async {
        await openNotes(t);
        final store = storeOf(t);
        for (final system in [false, true, false]) {
          await create(t, kind);
          expect(find.byType(NoteEditor), findsOneWidget);
          await expectNothingStored(store);
          if (system) {
            await t.binding.handlePopRoute();
            await t.pumpAndSettle();
          } else {
            await hit(t, find.byTooltip('Back'));
          }
          expect(pathOf(t), '/notes');
          expect(find.text('No notes yet'), findsOneWidget);
        }
        await t.pump(const Duration(seconds: 2));
        await expectNothingStored(store);
      });
    }

    testWidgets('spaces, colour, pin and label are not content', (t) async {
      await openNotes(t);
      final store = storeOf(t);
      await saveLabel(store, 'Ideas');
      final label = (await store.pending()).length;
      await create(t, 'Text');
      await t.enterText(field('Title'), '   ');
      await t.enterText(field('Write your note...'), ' \n\n ');
      await hit(t, find.byTooltip('Pin'));
      await hit(t, find.byTooltip('Assign label'));
      await hit(t, find.text('Ideas'));
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      expect(await store.pending(), hasLength(label));
      // Content brings the earlier choices with it.
      await t.enterText(field('Title'), 'Idea');
      await hit(t, find.byTooltip('Back'));
      final note = (await store.list('note')).single;
      expect(note['title'], 'Idea');
      expect(note['pinned'], isTrue);
      expect((await store.list('membership')).single['linked'], isTrue);
    });

    testWidgets('text typed and removed again leaves nothing', (t) async {
      await openNotes(t);
      final store = storeOf(t);
      await create(t, 'Text');
      await t.enterText(field('Title'), 'Oops');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(await store.list('note'), hasLength(1));
      await t.enterText(field('Title'), '');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      await expectNothingStored(store);
      expect(find.text('No notes yet'), findsOneWidget);
    });

    testWidgets('a checklist whose items were cleared leaves nothing', (
      t,
    ) async {
      await openNotes(t);
      final store = storeOf(t);
      await create(t, 'List');
      await t.enterText(field('List item'), 'Milk');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(await store.list('item'), hasLength(1));
      await t.enterText(field('List item'), '  ');
      await hit(t, find.byTooltip('Back'));
      await t.pump(const Duration(seconds: 1));
      await expectNothingStored(store);
    });

    testWidgets('title, body and one item are each enough to keep it', (
      t,
    ) async {
      await openNotes(t);
      final store = storeOf(t);
      await create(t, 'Text');
      await t.enterText(field('Title'), 'Title only');
      await hit(t, find.byTooltip('Back'));
      await create(t, 'Text');
      await t.enterText(field('Write your note...'), 'Body only');
      // System Back straight after typing, before the autosave delay.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await create(t, 'List');
      await t.enterText(field('List item'), 'Typed, not added');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(await store.list('note'), hasLength(3));
      expect((await store.list('item')).single['content'], 'Typed, not added');
      expect(find.text('Title only'), findsOneWidget);
      expect(find.text('Body only'), findsOneWidget);
    });

    testWidgets('an existing note is kept even when emptied', (t) async {
      await openNotes(t);
      final store = storeOf(t);
      final id = await createNote(store, title: 'Existing');
      await open(t, id);
      await hit(t, find.byTooltip('Back'));
      expect(await store.pending(), hasLength(1));
      await open(t, id);
      await t.enterText(field('Title'), '');
      await hit(t, find.byTooltip('Back'));
      expect((await store.list('note')).single['title'], '');
    });

    testWidgets('archiving or deleting an empty note discards it', (t) async {
      await openNotes(t);
      final store = storeOf(t);
      await create(t, 'Text');
      await hit(t, find.byTooltip('Archive'));
      expect(pathOf(t), '/notes');
      expect(find.text('Note archived'), findsNothing);
      expect(find.text('Empty note discarded'), findsOneWidget);
      await create(t, 'List');
      await hit(t, find.byTooltip('Note actions'));
      await hit(t, find.text('Delete'));
      expect(find.byType(AlertDialog), findsNothing);
      await expectNothingStored(store);
    });

    testWidgets('a save that fails keeps the note open', (t) async {
      final store = TrickyStore()..failing = 'note.create';
      await openNotes(t, store: store);
      await create(t, 'Text');
      await t.enterText(field('Title'), 'Important');
      await hit(t, find.byTooltip('Back'));
      expect(find.byType(NoteEditor), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      store.failing = null;
      await hit(t, find.byTooltip('Back'));
      expect((await store.list('note')).single['title'], 'Important');
    });

    test(
      'a draft the server may know is retired through its commands',
      () async {
        final store = AccountStore(
          AccountDatabase(NativeDatabase.memory(), testOwner),
        );
        addTearDown(store.closeScope);
        final id = await createNote(store, title: 'Sent');
        await store.db.customStatement("UPDATE outbox SET epoch='1'");
        expect(await store.discardEmptyNote(id), isFalse);
        await store.edit(
          NoteKey('note', id),
          'note.update',
          {'title': ''},
          {'title': ''},
        );
        expect(await store.discardEmptyNote(id), isTrue);
        expect((await store.pending()).map((e) => e.command), [
          'note.create',
          'note.update',
          'note.trash',
          'note.purge',
        ]);
        expect(await store.list('note'), isEmpty);
      },
    );

    test('a draft discarded during a sync is never sent', () async {
      final store = AccountStore(
        AccountDatabase(NativeDatabase.memory(), testOwner),
      );
      addTearDown(store.closeScope);
      await store.edit(const NoteKey('label', 'first'), 'label.create', {
        'name': 'First',
      }, {});
      final id = await createNote(store);
      final sent = <Object?>[];
      Document ok(Document data) => {
        'status': 'accepted',
        'account_id': testOwner,
        'epoch': '1',
        ...data,
      };
      final worker = SyncWorker(store, (name, params) async {
        if (name == 'mutate') {
          sent.add(params['p_command']);
          // The user closes the empty note while the first edit is on its way.
          expect(await store.discardEmptyNote(id), isTrue);
          return ok({'version': '1'});
        }
        return switch (name) {
          'sync_state' => ok({'head': '1', 'floor': '0'}),
          'snapshot_page' => ok({
            'start': '1',
            'kind': params['p_kind'],
            'more': false,
            'records': <Object?>[],
          }),
          'pull' => ok({
            'after': '1',
            'upper': '1',
            'more': false,
            'groups': <Object?>[],
          }),
          _ => throw StateError(name),
        };
      });
      await worker.run();
      expect(sent, ['label.create']);
      expect(await store.pending(), isEmpty);
    });
  });

  group('06 Delete All', () {
    Future<String> trashed(AccountStore store, String title) async {
      final id = await createNote(store, title: title);
      await store.edit(NoteKey('note', id), 'note.trash', {}, {
        'trashed_at': '2026-12-01T00:00:00Z',
      });
      return id;
    }

    Future<void> openTrash(WidgetTester t) async {
      routerOf(t).go('/notes/trash');
      await t.pumpAndSettle();
    }

    testWidgets('has no search, needs confirmation and keeps other notes', (
      t,
    ) async {
      await openNotes(t);
      final store = storeOf(t);
      await openTrash(t);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Delete All'), findsNothing);
      await createNote(store, title: 'Active', pinned: true);
      final archived = await createNote(store, title: 'Archived');
      await store.edit(
        NoteKey('note', archived),
        'note.archive',
        {'archived': true},
        {'archived_at': '2026-12-01T00:00:00Z'},
      );
      await trashed(store, 'One');
      final restored = await trashed(store, 'Two');
      await trashed(store, 'Three');
      await t.pumpAndSettle();
      final target = find.widgetWithText(FilledButton, 'Delete All');
      expect(t.getSize(target).height, greaterThanOrEqualTo(48));

      await hit(t, target);
      expect(find.text('Delete all notes?'), findsOneWidget);
      await hit(t, find.text('Cancel'));
      expect(await store.list('note'), hasLength(5));

      await hit(t, target);
      // Changes while the dialog is open: one restored, one newly trashed.
      await store.edit(NoteKey('note', restored), 'note.restore', {}, {
        'trashed_at': null,
      });
      await trashed(store, 'Later');
      await hit(t, find.text('Delete all'));
      expect(find.text('2 notes permanently deleted'), findsOneWidget);
      expect((await store.list('note')).map((n) => n['title']).toSet(), {
        'Active',
        'Archived',
        'Two',
        'Later',
      });
      expect(
        (await store.pending()).where((e) => e.command == 'note.purge'),
        hasLength(2),
      );
      routerOf(t).go('/notes/archive');
      await t.pumpAndSettle();
      expect(field('Search archive'), findsOneWidget);
    });

    testWidgets('shows progress, stays honest and reports failures', (t) async {
      final store = TrickyStore();
      await openNotes(t, store: store);
      await trashed(store, 'One');
      await openTrash(t);
      store.hold = Completer();
      await hit(t, find.text('Delete All'));
      await t.tap(find.text('Delete all'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Deleting…'), findsOneWidget);
      expect(find.text('No deleted notes'), findsNothing);
      await t.tap(find.text('Deleting…'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsNothing);
      store.hold!.complete();
      store.hold = null;
      await t.pumpAndSettle();
      expect(find.text('No deleted notes'), findsOneWidget);

      await trashed(store, 'Two');
      await t.pumpAndSettle();
      store.failing = 'note.purge';
      await hit(t, find.text('Delete All'));
      await hit(t, find.text('Delete all'));
      expect(
        find.text(
          '0 notes deleted. 1 note couldn’t be deleted. Please try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Two'), findsOneWidget);
    });

    test('a closed account deletes nothing', () async {
      final store = TrickyStore();
      final id = await trashed(store, 'Private');
      await store.closeScope();
      expect((await store.purgeTrash([id])).deleted, 0);
    });
  });

  group('07 plus menu', () {
    testWidgets('dismissing it writes nothing', (t) async {
      await openNotes(t);
      await hit(t, find.byTooltip('New note'));
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('List'), findsOneWidget);
      await t.tapAt(const Offset(200, 60));
      await t.pumpAndSettle();
      expect(find.text('Text'), findsNothing);
      expect(pathOf(t), '/notes');
      await expectNothingStored(storeOf(t));
    });

    testWidgets('rapid taps open one menu and one editor of that kind', (
      t,
    ) async {
      await openNotes(t);
      final plus = find.byTooltip('New note');
      await t.tap(plus);
      await t.tap(plus);
      await t.pumpAndSettle();
      expect(find.text('Text'), findsOneWidget);
      await t.tap(find.text('List'));
      await t.tap(find.text('Text'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.byType(NoteEditor), findsOneWidget);
      expect(find.text('Add item'), findsOneWidget);
      await hit(t, find.byTooltip('Back'));
      expect(pathOf(t), '/notes');
      expect(find.byType(NoteEditor), findsNothing);
    });
  });
}
