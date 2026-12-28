import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

ProviderContainer scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(DayoraApp)), listen: false);
AccountStore storeOf(WidgetTester t) =>
    scope(t).read(accountRuntimeProvider)!.store!;
String pathOf(WidgetTester t) =>
    scope(t).read(routerProvider).routerDelegate.currentConfiguration.uri.path;

Future<AccountStore> openNotes(WidgetTester t) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(393, 852);
  addTearDown(t.view.reset);
  await startWorkspace(t);
  await t.tap(find.byKey(const ValueKey('nav-notes')));
  await t.pumpAndSettle();
  return storeOf(t);
}

Future<void> hit(WidgetTester t, Finder target) async {
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> hold(WidgetTester t, String text) async {
  await t.longPress(find.text(text));
  await t.pumpAndSettle();
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

/// A note with a fixed age. Higher days are newer.
Future<String> note(
  AccountStore store,
  String title, {
  int created = 1,
  int modified = 1,
  bool pinned = false,
}) async {
  final id = await createNote(store, title: title, pinned: pinned);
  final key = NoteKey('note', id);
  await store.put('records', key, {
    ...(await store.read(key))!,
    'created_at': '2026-12-${'$created'.padLeft(2, '0')}T08:00:00Z',
    'updated_at': '2026-12-${'$modified'.padLeft(2, '0')}T08:00:00Z',
  });
  store.changed();
  return id;
}

Future<void> archive(AccountStore store, String id) => store.edit(
  NoteKey('note', id),
  'note.archive',
  {'archived': true},
  {'archived_at': '2026-12-20T08:00:00Z'},
);

Future<String> label(
  AccountStore store,
  String name, [
  List<String> notes = const [],
]) async {
  expect(await saveLabel(store, name), isNull);
  final id =
      (await store.list('label'))
              .firstWhere((l) => l['name'] == name)['label_id']!
          as String;
  await labelNotes(store, notes, id, true);
  return id;
}

Future<Document> read(AccountStore store, String id) async =>
    (await store.read(NoteKey('note', id)))!;

/// Titles from top to bottom in the list layout.
List<String> order(WidgetTester t, List<String> titles) =>
    titles.where((s) => find.text(s).evaluate().isNotEmpty).toList()..sort(
      (a, b) => t
          .getTopLeft(find.text(a))
          .dy
          .compareTo(t.getTopLeft(find.text(b)).dy),
    );

void main() {
  testWidgets('top bar holds menu, search, layout and exactly three orders', (
    t,
  ) async {
    final store = await openNotes(t);
    store.showNotesGrid(false);
    final saved = <(NoteSort, List<String>)>[];
    store.saveNotesSort = (sort, order) async => saved.add((sort, order));
    await note(store, 'Old edit', created: 9, modified: 2);
    await note(store, 'New edit', created: 3, modified: 8);
    await t.pumpAndSettle();
    const titles = ['Old edit', 'New edit'];
    expect(find.byTooltip('More options'), findsNothing);
    expect(order(t, titles), ['New edit', 'Old edit']);

    await hit(t, find.byTooltip('Sort notes'));
    expect(find.text('Sort by'), findsOneWidget);
    for (final sort in ['Custom', 'Date created', 'Date modified']) {
      expect(find.text(sort), findsOneWidget);
    }
    await hit(t, find.text('Date created'));
    expect(order(t, titles), ['Old edit', 'New edit']);
    expect(saved.single.$1, NoteSort.created);
  });

  testWidgets('custom order starts as shown, can be dragged and is kept', (
    t,
  ) async {
    final store = await openNotes(t);
    store.showNotesGrid(false);
    for (final (i, title) in ['One', 'Two', 'Three'].indexed) {
      await note(store, title, modified: 9 - i);
    }
    await t.pumpAndSettle();
    await hit(t, find.byTooltip('Sort notes'));
    await hit(t, find.text('Custom'));
    const titles = ['One', 'Two', 'Three'];
    expect(order(t, titles), titles);

    final finger = await t.startGesture(t.getCenter(find.text('Three')));
    await t.pump(const Duration(milliseconds: 600));
    await finger.moveTo(t.getCenter(find.text('One').first));
    await t.pump(const Duration(milliseconds: 200));
    await finger.up();
    await t.pumpAndSettle();
    expect(order(t, titles), ['Three', 'One', 'Two']);
    expect(find.byTooltip('Close selection'), findsNothing);
    // Holding without moving selects instead.
    await hold(t, 'Two');
    expect(find.byTooltip('Close selection'), findsOneWidget);
    await back(t);
    // An edit does not move a note. A new note goes to the top.
    final two = (await store.list('note'))
        .firstWhere((n) => n['title'] == 'Two');
    await colorNotes(store, [two['note_id']! as String], NoteColor.blue);
    await note(store, 'Four');
    await t.pumpAndSettle();
    expect(order(t, [...titles, 'Four']), ['Four', 'Three', 'One', 'Two']);
  });

  testWidgets('drawer has the requested entries, order and closing', (t) async {
    final store = await openNotes(t);
    await label(store, 'Work');
    await label(store, 'Home');
    await t.pumpAndSettle();
    await hit(t, find.byTooltip('Open menu'));
    const entries = [
      'Dayora',
      'Notes',
      'Labels',
      'Home',
      'Work',
      'Create new label',
      'Archive',
      'Deleted',
    ];
    expect(order(t, entries), entries);
    for (final other in ['Reminders', 'Settings', 'Help & feedback']) {
      expect(find.text(other), findsNothing);
    }
    // The menu covers the navigation bar too.
    await t.tapAt(const Offset(380, 830));
    await t.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing);
    expect(pathOf(t), '/notes');

    await hit(t, find.byTooltip('Open menu'));
    await t.fling(find.text('Dayora'), const Offset(-250, 0), 1200);
    await t.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing);
    // A small drag springs back open.
    await hit(t, find.byTooltip('Open menu'));
    await t.timedDrag(
      find.text('Dayora'),
      const Offset(-40, 0),
      const Duration(seconds: 1),
    );
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Dayora')).dx, greaterThan(0));
    await back(t);
    expect(find.text('Deleted'), findsNothing);

    await hit(t, find.byTooltip('Open menu'));
    await hit(t, find.text('Create new label'));
    expect(find.text('Edit labels'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await back(t);
    expect(pathOf(t), '/notes');
  });

  testWidgets('a label shows all of its notes, archived ones included', (
    t,
  ) async {
    final store = await openNotes(t);
    final one = await note(store, 'Active one');
    final two = await note(store, 'Archived one');
    await note(store, 'Unrelated');
    await archive(store, two);
    await label(store, 'Both', [one, two]);
    await label(store, 'Stored', [two]);
    await label(store, 'Unused');
    await t.pumpAndSettle();

    Future<void> choose(String name) async {
      await hit(t, find.byTooltip('Open menu'));
      await hit(
        t,
        find.descendant(of: find.byType(ListView), matching: find.text(name)),
      );
    }

    // An earlier search must not hide the notes of a label.
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pumpAndSettle();
    await choose('Both');
    expect(find.text('Active one'), findsOneWidget);
    expect(find.text('Archived one'), findsOneWidget);
    expect(find.text('Unrelated'), findsNothing);

    // This is the case that used to say "No notes yet".
    await choose('Stored');
    expect(find.text('Archived one'), findsOneWidget);
    expect(find.textContaining('No notes'), findsNothing);

    await choose('Unused');
    expect(find.text('No notes with this label yet'), findsOneWidget);
    await back(t);
    expect(pathOf(t), '/notes');
    expect(find.text('Unrelated'), findsOneWidget);
    expect(find.text('Archived one'), findsNothing);

    // From another screen, and again after opening a note.
    await choose('Archive');
    expect(pathOf(t), '/notes/archive');
    await choose('Both');
    expect(find.text('Active one'), findsOneWidget);
    await hit(t, find.text('Active one'));
    expect(find.byType(NoteEditor), findsOneWidget);
    await back(t);
    expect(find.text('Unrelated'), findsNothing);
    await choose('Notes');
    expect(find.text('Unrelated'), findsOneWidget);
  });

  testWidgets('labels are renamed and deleted in place on every note', (
    t,
  ) async {
    final store = await openNotes(t);
    final id = await note(store, 'Tagged');
    await label(store, 'Old', [id]);
    await t.pumpAndSettle();
    await hit(t, find.byTooltip('Open menu'));
    await hit(t, find.text('Edit'));
    await hit(t, find.text('Old'));
    await t.enterText(find.byType(TextField), 'New');
    // Going back saves a name that was typed.
    await back(t);
    expect(pathOf(t), '/notes');
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Old'), findsNothing);

    await hit(t, find.byTooltip('Open menu'));
    await hit(t, find.text('Edit'));
    await hit(t, find.byTooltip('Rename label'));
    await hit(t, find.byTooltip('Delete label'));
    await hit(t, find.text('Delete'));
    expect(await store.list('label'), isEmpty);
    await back(t);
    expect(find.text('Tagged'), findsOneWidget);
    expect(find.text('New'), findsNothing);
  });

  testWidgets('swiping archives at once and Undo restores place and state', (
    t,
  ) async {
    final store = await openNotes(t);
    store.showNotesGrid(false);
    final titles = ['Top', 'Middle', 'Bottom'];
    final ids = [
      for (final (i, title) in titles.indexed)
        await note(store, title, modified: 9 - i),
    ];
    await t.pumpAndSettle();
    final before = await read(store, ids[1]);
    final edits = (await store.pending()).length;
    for (final offset in [const Offset(350, 0), const Offset(-350, 0)]) {
      await t.longPress(find.text('Middle'));
      await t.pumpAndSettle();
      await t.drag(find.text('Middle'), offset);
      await t.pumpAndSettle();
      expect(find.text('Middle'), findsNothing);
      expect(find.text('Note archived'), findsOneWidget);
      expect((await read(store, ids[1]))['archived_at'], isNotNull);
      await hit(t, find.text('Undo'));
      expect(order(t, titles), titles);
      expect(await read(store, ids[1]), before);
      // Nothing is left to send.
      expect(await store.pending(), hasLength(edits));
    }
    // A short pull does nothing.
    await t.longPress(find.text('Middle'));
    await t.pumpAndSettle();
    await t.drag(find.text('Middle'), const Offset(60, 0));
    await t.pumpAndSettle();
    expect(find.text('Middle'), findsOneWidget);
    expect((await read(store, ids[1]))['archived_at'], isNull);
  });

  test('Undo after the change was sent reverses it on the server', () async {
    final store = AccountStore(
      AccountDatabase(NativeDatabase.memory(), testOwner),
    );
    addTearDown(store.closeScope);
    final id = await note(store, 'Sent', modified: 5);
    final time = (await read(store, id))['updated_at'];
    for (final (command, body, key, reverse) in [
      ('note.archive', {'archived': true}, 'archived_at', 'note.archive'),
      ('note.trash', <String, Object?>{}, 'trashed_at', 'note.restore'),
    ]) {
      final moves = await store.moveNotes(
        [id],
        command,
        body,
        {key: '2026-12-20T00:00:00Z'},
      );
      // It waits long enough for Undo.
      expect(
        (await store.pending()).last.row['due'],
        greaterThan(DateTime.now().millisecondsSinceEpoch + 6000),
      );
      await store.db.customStatement("UPDATE outbox SET epoch='1'");
      await store.undoMoves(moves);
      expect((await store.pending()).last.command, reverse);
      final now = await read(store, id);
      expect(now[key], isNull);
      expect(now['updated_at'], time);
      // A second Undo finds nothing to do.
      final count = (await store.pending()).length;
      await store.undoMoves(moves);
      expect(await store.pending(), hasLength(count));
    }
  });

  testWidgets('selection counts, toggles and leaves with X and Back', (
    t,
  ) async {
    final store = await openNotes(t);
    await note(store, 'A');
    await note(store, 'B');
    await t.pumpAndSettle();
    await hold(t, 'A');
    expect(find.text('1'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('New note'), findsNothing);
    await hit(t, find.text('B'));
    expect(find.text('2'), findsOneWidget);
    expect(
      t
          .widgetList<SurfaceCard>(find.byType(SurfaceCard))
          .where((c) => c.stroke > 1),
      hasLength(2),
    );
    await hit(t, find.text('B'));
    expect(find.text('1'), findsOneWidget);
    await hit(t, find.text('A'));
    expect(find.byTooltip('Open menu'), findsOneWidget);
    await hold(t, 'A');
    await hit(t, find.byTooltip('Close selection'));
    expect(find.byTooltip('Open menu'), findsOneWidget);
    await hold(t, 'A');
    await back(t);
    expect(find.byTooltip('Open menu'), findsOneWidget);
    expect(pathOf(t), '/notes');
    expect(find.byType(NoteEditor), findsNothing);
  });

  testWidgets('selected notes can be pinned, coloured, labelled and copied', (
    t,
  ) async {
    final store = await openNotes(t);
    final a = await note(store, 'A', pinned: true);
    final b = await note(store, 'B');
    final tag = await label(store, 'Tag', [a]);
    await t.pumpAndSettle();
    Future<void> both() async {
      await hold(t, 'A');
      await hit(t, find.text('B'));
    }

    await hold(t, 'A');
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.byTooltip('Unpin'), findsOneWidget);
    await hit(t, find.text('B'));
    // A mixed choice is pinned.
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
    await hit(t, find.byTooltip('Pin'));
    expect((await read(store, b))['pinned'], isTrue);
    await both();
    await hit(t, find.byTooltip('Unpin'));
    expect((await read(store, a))['pinned'], isFalse);

    await both();
    await hit(t, find.byTooltip('Note colour'));
    expect(find.text('Note colour'), findsOneWidget);
    await hit(t, find.byTooltip('Green'));
    for (final id in [a, b]) {
      expect((await read(store, id))['color_id'], 'green');
    }

    await both();
    await hit(t, find.byTooltip('Label'));
    final box = find.byType(CheckboxListTile);
    expect(t.widget<CheckboxListTile>(box).value, isNull);
    await hit(t, box);
    expect(t.widget<CheckboxListTile>(box).value, isTrue);
    await hit(t, find.text('Create new label'));
    await t.enterText(find.byType(TextField), 'Fresh');
    await hit(t, find.text('Save'));
    expect(box, findsNWidgets(2));
    await back(t);
    expect(find.byTooltip('Open menu'), findsOneWidget);
    final pairs = await store.list('membership');
    expect(pairs.where((m) => m['linked'] == true), hasLength(4));
    expect(pairs.where((m) => m['label_id'] == tag), hasLength(2));

    await hold(t, 'A');
    await hit(t, find.byTooltip('More options'));
    for (final action in ['Archive', 'Delete', 'Make a copy', 'Send']) {
      expect(find.text(action), findsOneWidget);
    }
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(4));
    await hit(t, find.text('Make a copy'));
    final copies = (await store.list('note')).where((n) => n['title'] == 'A');
    expect(copies, hasLength(2));
    expect(copies.every((n) => n['color_id'] == 'green'), isTrue);
    expect(
      (await store.list('membership')).where((m) => m['linked'] == true),
      hasLength(6),
    );
  });

  testWidgets('archive, unarchive and delete work together with Undo', (
    t,
  ) async {
    final store = await openNotes(t);
    final ids = [await note(store, 'A'), await note(store, 'B')];
    await t.pumpAndSettle();
    Future<void> choose(String action) async {
      await hold(t, 'A');
      await hit(t, find.text('B'));
      await hit(t, find.byTooltip('More options'));
      await hit(t, find.text(action));
    }

    await choose('Delete');
    expect(find.text('2 notes moved to Deleted'), findsOneWidget);
    expect(find.text('A'), findsNothing);
    await hit(t, find.text('Undo'));
    expect(find.text('A'), findsOneWidget);
    await choose('Archive');
    expect(find.text('2 notes archived'), findsOneWidget);

    await hit(t, find.byTooltip('Open menu'));
    await hit(t, find.text('Archive'));
    expect(find.byTooltip('Sort notes'), findsNothing);
    expect(find.byTooltip('Switch to list view'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'b');
    await t.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    await hit(t, find.byTooltip('Clear search'));
    await choose('Unarchive');
    expect(find.text('No archived notes'), findsOneWidget);
    for (final id in ids) {
      expect((await read(store, id))['archived_at'], isNull);
    }
  });

  testWidgets('Send passes readable text to Android only', (t) async {
    final store = await openNotes(t);
    final sent = <MethodCall>[];
    const channel = MethodChannel('dayora/private_storage');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      sent.add(call);
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final id = await createNote(store, title: 'Shop', kind: 'checklist');
    for (final (i, item) in ['Milk', 'Eggs'].indexed) {
      final values = {
        'content': item,
        'position': '${i + 1}',
        'completed': i == 1,
      };
      await store.edit(NoteKey('item', '$i', id), 'item.create', values, {
        ...values,
        'item_id': '$i',
        'note_id': id,
      });
    }
    await t.pumpAndSettle();
    await hold(t, 'Shop');
    await hit(t, find.byTooltip('More options'));
    await hit(t, find.text('Send'));
    final call = sent.singleWhere((c) => c.method == 'shareText');
    expect(call.arguments, {'text': 'Shop\n\n[ ] Milk\n[x] Eggs'});
  });

  testWidgets('the selection bar offers no reminder', (t) async {
    final store = await openNotes(t);
    await note(store, 'A');
    await t.pumpAndSettle();
    await hold(t, 'A');
    expect(find.byTooltip('Label'), findsOneWidget);
    expect(find.byTooltip('Add reminder'), findsNothing);
  });

  testWidgets('narrow screens, large text and reduced motion', (t) async {
    final store = await openNotes(t);
    final id = await note(store, 'A');
    await label(store, 'A very long label name that has to wrap somewhere', [
      id,
    ]);
    final trashed = await note(store, 'Gone');
    await store.edit(NoteKey('note', trashed), 'note.trash', {}, {
      'trashed_at': '2026-12-01T00:00:00Z',
    });
    t.platformDispatcher.textScaleFactorTestValue = 2;
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    for (final size in const [
      Size(320, 568),
      Size(852, 393),
      Size(1024, 768),
    ]) {
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      await hit(t, find.byTooltip('Sort notes'));
      await back(t);
      await hold(t, 'A');
      await hit(t, find.byTooltip('Note colour'));
      await back(t);
      await hit(t, find.byTooltip('Close selection'));
      await hit(t, find.byTooltip('Open menu'));
      await t.scrollUntilVisible(
        find.text('Deleted'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.ensureVisible(find.text('Deleted'));
      await t.pumpAndSettle();
      await hit(t, find.text('Deleted'));
      expect(find.text('Gone'), findsOneWidget);
      await back(t);
      expect(pathOf(t), '/notes');
      expect(t.takeException(), isNull, reason: '$size');
    }
  });
}
