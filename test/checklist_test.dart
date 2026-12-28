import 'dart:io';

import 'package:dayora/core/tokens.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/checklist.dart';
import 'package:dayora/features/notes/checklist_view.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/shared/live.dart';
import 'package:drift/native.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

/// Counts what is written and can refuse one command.
class WatchedStore extends AccountStore {
  WatchedStore([NativeDatabase? db])
    : super(AccountDatabase(db ?? NativeDatabase.memory(), testOwner));
  final written = <String>[];
  String? failing;

  @override
  Future<void> edit(
    NoteKey key,
    String command,
    Document body,
    Document projection,
  ) {
    if (command == failing) throw StateError('disk');
    written.add('$command ${body.keys.join(',')}'.trim());
    return super.edit(key, command, body, projection);
  }
}

const note = '44444444-4444-4444-8444-444444444444';

Future<void> go(WidgetTester t, String path) async {
  GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
  await t.pumpAndSettle();
}

String item(int i) => '55555555-5555-4555-8555-${'$i'.padLeft(12, '0')}';

Future<void> seed(
  AccountStore store,
  List<String> texts, {
  Set<int> done = const {},
  int step = 1024,
}) async {
  await createNote(store, id: note, title: 'Shop', kind: 'checklist');
  for (final (i, text) in texts.indexed) {
    final body = {
      'content': text,
      'position': '${(i + 1) * step}',
      'completed': done.contains(i),
    };
    await store.edit(NoteKey('item', item(i), note), 'item.create', body, {
      ...body,
      'item_id': item(i),
      'note_id': note,
    });
  }
}

Future<WatchedStore> list(
  WidgetTester t,
  List<String> texts, {
  Set<int> done = const {},
  int step = 1024,
  WatchedStore? store,
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(393, 852);
  addTearDown(t.view.reset);
  final target = store ?? WatchedStore();
  await seed(target, texts, done: done, step: step);
  await startWorkspace(t, store: target);
  await go(t, '/notes/edit/$note');
  target.written.clear();
  return target;
}

Future<List<Document>> rows(AccountStore store) async =>
    await store.list('item', parent: note)
      ..sort(
        (a, b) =>
            BigInt.parse(a['position']! as String)
                .compareTo(BigInt.parse(b['position']! as String)),
      );
Future<List<Object?>> stored(AccountStore store) async => [
  for (final row in await rows(store)) row['content'],
];

final fields = find.descendant(
  of: find.byType(ChecklistView),
  matching: find.byType(TextField),
);
List<String> shown(WidgetTester t) => [
  for (final field in t.widgetList<TextField>(fields)) field.controller!.text,
];
int focused(WidgetTester t) => t
    .widgetList<TextField>(fields)
    .toList()
    .indexWhere((field) => field.focusNode!.hasFocus);
final title = find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == 'Title',
);

/// What Android sends for Enter in a field with many lines.
Future<void> enter(WidgetTester t, Finder field) async {
  await t.showKeyboard(field);
  final value = t.widget<TextField>(field).controller!.value;
  final text = value.text, at = value.selection.baseOffset;
  final cursor = at < 0 ? text.length : at;
  t.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text.replaceRange(cursor, cursor, '\n'),
      selection: TextSelection.collapsed(offset: cursor + 1),
    ),
  );
}

void main() {
  group('title', () {
    testWidgets('has one line and Next goes to the first item', (t) async {
      final store = await list(t, ['Milk', 'Eggs']);
      await t.showKeyboard(title);
      final field = t.widget<TextField>(title);
      expect(field.maxLines, 1);
      expect(field.textInputAction, TextInputAction.next);
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      expect(focused(t), 0);
      expect(t.testTextInput.isVisible, isTrue);
      expect(shown(t), ['Milk', 'Eggs']);
      expect(store.written, isEmpty);
    });

    testWidgets('Next in a list without items opens one', (t) async {
      final store = await list(t, []);
      expect(fields, findsNothing);
      await t.showKeyboard(title);
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      expect(shown(t), ['']);
      expect(focused(t), 0);
      expect(await stored(store), ['']);
    });

    testWidgets('pasted lines are joined with spaces and saved', (t) async {
      final store = await list(t, ['Milk']);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': 'for\nthe \r\n party\n'}
            : null,
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await t.showKeyboard(title);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Shop ',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      await t.pump();
      Actions.invoke(
        primaryFocus!.context!,
        const PasteTextIntent(SelectionChangedCause.keyboard),
      );
      await t.pumpAndSettle();
      final text = t.widget<TextField>(title).controller!;
      expect(text.text, 'Shop for the party');
      expect(text.selection.extentOffset, text.text.length);
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect((await store.list('note')).single['title'], text.text);
    });

    testWidgets('an older title with several lines is kept', (t) async {
      final store = WatchedStore();
      await seed(store, ['Milk']);
      await store.edit(
        const NoteKey('note', note),
        'note.update',
        {'title': 'One\nTwo'},
        {'title': 'One\nTwo'},
      );
      await startWorkspace(t, store: store);
      await go(t, '/notes/edit/$note');
      store.written.clear();
      expect(t.widget<TextField>(title).controller!.text, 'One Two');
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(store.written, isEmpty);
    });
  });

  group('Enter', () {
    testWidgets('asks Android for the Enter key', (t) async {
      await list(t, ['Milk']);
      await t.showKeyboard(fields.first);
      final asked = t.testTextInput.setClientArgs!;
      expect(asked['inputAction'], 'TextInputAction.newline');
      expect((asked['inputType'] as Map)['name'], 'TextInputType.multiline');
    });

    testWidgets('opens an empty item right below, between two others', (
      t,
    ) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea'], done: {0});
      final before = t
          .stateList<EditableTextState>(
            find.descendant(of: fields, matching: find.byType(EditableText)),
          )
          .toList();
      await enter(t, fields.at(0));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(t.testTextInput.isVisible, isTrue, reason: 'frame $i');
        expect(find.byType(QuietProgress), findsNothing);
        expect(shown(t), ['Milk', '', 'Eggs', 'Tea']);
      }
      await t.pumpAndSettle();
      expect(focused(t), 1);
      expect(await stored(store), ['Milk', '', 'Eggs', 'Tea']);
      final kept = await rows(store);
      expect(kept.map((r) => r['completed']), [true, false, false, false]);
      expect([kept[0], kept[2], kept[3]].map((r) => r['item_id']), [
        item(0),
        item(1),
        item(2),
      ]);
      // Only the new item was written.
      expect(store.written, ['item.create content,position,completed']);
      final after = t
          .stateList<EditableTextState>(
            find.descendant(of: fields, matching: find.byType(EditableText)),
          )
          .toList();
      expect([after[0], after[2], after[3]], before);
    });

    testWidgets('keeps the text around the cursor in its item', (t) async {
      final store = await list(t, ['Milk and eggs', 'Tea']);
      await t.showKeyboard(fields.first);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Milk and eggs',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await t.pump();
      await enter(t, fields.first);
      await t.pumpAndSettle();
      expect(await stored(store), ['Milk and eggs', '', 'Tea']);
    });

    testWidgets('reported twice adds one item', (t) async {
      final store = await list(t, ['Milk']);
      await enter(t, fields.first);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Milk\n',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      await t.testTextInput.receiveAction(TextInputAction.newline);
      await t.pumpAndSettle();
      expect(await stored(store), ['Milk', '']);
    });

    testWidgets('typing goes on in the new item', (t) async {
      final store = await list(t, ['Milk']);
      for (final text in ['Eggs', 'Tea', 'Rice']) {
        await enter(t, fields.at(focused(t).clamp(0, 9)));
        await t.pump();
        await t.pump();
        t.testTextInput.enterText(text);
        await t.pump();
      }
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 400));
      expect(await stored(store), ['Milk', 'Eggs', 'Tea', 'Rice']);
    });

    testWidgets('text that is still being composed is not split', (t) async {
      await list(t, ['']);
      await t.showKeyboard(fields.first);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'に',
          selection: TextSelection.collapsed(offset: 1),
          composing: TextRange(start: 0, end: 1),
        ),
      );
      await t.pump();
      final field = t.widget<TextField>(fields.first).controller!;
      expect(field.value.composing, const TextRange(start: 0, end: 1));
      expect(shown(t), ['に']);
    });

    testWidgets('pasted lines become items', (t) async {
      final store = await list(t, ['', 'Tea']);
      await t.showKeyboard(fields.first);
      t.testTextInput.enterText('Milk\nEggs\r\n\nRice');
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 400));
      expect(await stored(store), ['Milk', 'Eggs', 'Rice', 'Tea']);
      expect(focused(t), 2);
    });

    testWidgets('nothing jumps while the space opens', (t) async {
      await list(t, ['Milk', 'Eggs', 'Tea']);
      await t.showKeyboard(fields.first);
      await t.pumpAndSettle();
      double top(String text) =>
          t.getTopLeft(find.widgetWithText(TextField, text)).dy;
      final milk = top('Milk'), eggs = top('Eggs');
      await enter(t, fields.first);
      var last = eggs;
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(top('Milk'), milk);
        expect(top('Eggs'), greaterThanOrEqualTo(last));
        expect(top('Tea') - top('Eggs'), Space.target);
        last = top('Eggs');
      }
      expect(last, eggs + Space.target);
    });

    testWidgets('at the end of a long list the new item is in view', (t) async {
      await list(t, [for (var i = 0; i < 40; i++) 'Item $i']);
      t.view.viewInsets = const FakeViewPadding(bottom: 320);
      await t.ensureVisible(fields.last);
      await enter(t, fields.last);
      await t.pumpAndSettle();
      expect(focused(t), 40);
      expect(t.getBottomLeft(fields.last).dy, lessThanOrEqualTo(852 - 320));
    });

    testWidgets('no other item is built again', (t) async {
      await list(t, [for (var i = 0; i < 12; i++) 'Item $i']);
      await t.showKeyboard(fields.at(3));
      await t.pumpAndSettle();
      final built = <Element>{};
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget case TextField(:final controller)
            when controller?.text != 'Shop') {
          built.add(element);
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await enter(t, fields.at(3));
      await t.pumpAndSettle();
      debugOnRebuildDirtyWidget = null;
      expect(focused(t), 4);
      // The new item, and the one the cursor left.
      expect(built.length, lessThanOrEqualTo(2));
    });

    testWidgets('its box is named after the text while typing', (t) async {
      await list(t, ['Milk']);
      await t.enterText(fields.first, 'Oat milk');
      await t.pump();
      expect(
        t.widget<Checkbox>(find.byType(Checkbox)).semanticLabel,
        'Done: Oat milk',
      );
    });

    testWidgets('without animations it is there at once', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await list(t, ['Milk', 'Eggs']);
      final eggs = t.getTopLeft(fields.at(1)).dy;
      await enter(t, fields.first);
      await t.pump();
      expect(t.getTopLeft(fields.at(2)).dy, eggs + Space.target);
    });
  });

  group('empty items', () {
    testWidgets('stay until they are removed', (t) async {
      final store = await list(t, ['Milk', '', 'Tea']);
      await t.tap(find.text('Add item'));
      await t.pumpAndSettle();
      await t.showKeyboard(title);
      await t.pumpAndSettle();
      expect(shown(t), ['Milk', '', 'Tea', '']);
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(await stored(store), ['Milk', '', 'Tea', '']);
      await go(t, '/notes/edit/$note');
      expect(shown(t), ['Milk', '', 'Tea', '']);
      // They are not something to do.
      expect(find.text('0 of 2 done'), findsOneWidget);
      await t.tap(find.byTooltip('Remove item').at(1));
      await t.pumpAndSettle();
      expect(await stored(store), ['Milk', 'Tea', '']);
      expect(store.written.last, 'item.remove');
    });

    testWidgets('an item whose text was deleted stays too', (t) async {
      final store = await list(t, ['Milk', 'Tea']);
      await t.enterText(fields.first, '');
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(await stored(store), ['', 'Tea']);
    });

    testWidgets('a new list keeps the ones added by hand', (t) async {
      final store = await list(t, []);
      await go(
        t,
        '/notes/edit/66666666-6666-4666-8666-666666666666?new=checklist',
      );
      expect(shown(t), ['']);
      expect(store.written, isEmpty);
      await enter(t, fields.first);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      final items = await store.list(
        'item',
        parent: '66666666-6666-4666-8666-666666666666',
      );
      expect(items.map((i) => i['content']), ['', '']);
    });

    testWidgets('survive a restart, in order', (t) async {
      final folder = Directory.systemTemp.createTempSync('dayora-list');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/notes.db');
      var store = await list(t, [
        'Milk',
        'Tea',
      ], store: WatchedStore(NativeDatabase(file)));
      await enter(t, fields.first);
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      store = WatchedStore(NativeDatabase(file));
      await startWorkspace(t, store: store);
      await go(t, '/notes/edit/$note');
      expect(shown(t), ['Milk', '', 'Tea']);
    });

    test('are sent to the server as they are', () async {
      final store = WatchedStore();
      addTearDown(store.closeScope);
      await seed(store, ['Milk', '']);
      final sent = <Document>[];
      Document ok(Document data) => {
        'status': 'accepted',
        'account_id': testOwner,
        'epoch': '1',
        ...data,
      };
      final worker = SyncWorker(store, (name, params) async {
        if (name == 'mutate') {
          sent.add(Map.of(params));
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
          _ => ok({
            'after': '1',
            'upper': '1',
            'more': false,
            'groups': <Object?>[],
          }),
        };
      });
      await worker.run();
      final items = sent.where((p) => p['p_command'] == 'item.create').toList();
      expect(items.map((p) => (p['p_body'] as Document)['content']), [
        'Milk',
        '',
      ]);
    });
  });

  group('dragging', () {
    final handles = find.byTooltip('Reorder item');

    testWidgets('moves an item, and only its position is stored once', (
      t,
    ) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea', 'Rice'], done: {0});
      await t.showKeyboard(fields.first);
      await t.pumpAndSettle();
      double top(String text) =>
          t.getTopLeft(find.widgetWithText(TextField, text)).dy;
      final eggs = top('Eggs'), rice = top('Rice');
      final finger = await t.startGesture(t.getCenter(handles.first));
      await t.pump();
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, 11));
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.pump(const Duration(milliseconds: 300));
      // The finger is 110 px lower: past Tea, not past Rice.
      expect(top('Milk'), closeTo(eggs - Space.target + 110, .01));
      expect(top('Eggs'), eggs - Space.target);
      expect(top('Rice'), rice);
      expect(store.written, isEmpty);
      await finger.up();
      await t.pumpAndSettle();
      expect(shown(t), ['Eggs', 'Tea', 'Milk', 'Rice']);
      expect(top('Milk'), eggs + Space.target);
      expect(store.written, ['item.update position']);
      expect(await stored(store), ['Eggs', 'Tea', 'Milk', 'Rice']);
      final kept = await rows(store);
      expect(kept.map((r) => r['completed']), [false, false, true, false]);
      expect(kept[2]['item_id'], item(0));
      // The cursor stayed in the item that moved.
      expect(focused(t), 2);
      expect(t.testTextInput.isVisible, isTrue);
    });

    testWidgets('no frame shows a wrong place after letting go', (t) async {
      await list(t, ['Milk', 'Eggs', 'Tea']);
      double top(String text) =>
          t.getTopLeft(find.widgetWithText(TextField, text)).dy;
      final finger = await t.startGesture(t.getCenter(handles.last));
      for (var i = 0; i < 9; i++) {
        await finger.moveBy(const Offset(0, -10));
        await t.pump(const Duration(milliseconds: 16));
      }
      await t.pump(const Duration(milliseconds: 300));
      final milk = top('Milk'), eggs = top('Eggs');
      await finger.up();
      var tea = top('Tea');
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(top('Milk'), milk);
        expect(top('Eggs'), eggs);
        expect(top('Tea'), lessThanOrEqualTo(tea + .01));
        tea = top('Tea');
      }
      expect(shown(t), ['Tea', 'Milk', 'Eggs']);
      expect(tea, milk - Space.target);
    });

    testWidgets('holding the handle still allows the move', (t) async {
      final store = await list(t, ['Milk', 'Eggs']);
      final finger = await t.startGesture(t.getCenter(handles.first));
      await t.pump(const Duration(seconds: 2));
      await finger.moveBy(const Offset(0, 60));
      await t.pump();
      await finger.up();
      await t.pumpAndSettle();
      expect(await stored(store), ['Eggs', 'Milk']);
    });

    testWidgets('no shadow shows through the row that is lifted', (t) async {
      await list(t, ['Milk', 'Eggs']);
      final finger = await t.startGesture(t.getCenter(handles.first));
      var seen = 0;
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(const Offset(0, 2));
        await t.pump(const Duration(milliseconds: 16));
        for (final box in t.widgetList<DecoratedBox>(
          find.ancestor(of: handles.first, matching: find.byType(DecoratedBox)),
        )) {
          final look = box.decoration;
          if (look is! BoxDecoration) continue;
          for (final shadow in look.boxShadow ?? const <BoxShadow>[]) {
            seen++;
            expect(shadow.blurStyle, BlurStyle.outer);
          }
        }
      }
      expect(seen, greaterThan(0));
      await finger.up();
      await t.pumpAndSettle();
    });

    testWidgets('a tap on the handle changes nothing', (t) async {
      final store = await list(t, ['Milk', 'Eggs']);
      await t.tap(handles.first);
      await t.pumpAndSettle();
      expect(store.written, isEmpty);
      expect(focused(t), -1);
      expect(t.widget<Checkbox>(find.byType(Checkbox).first).value, isFalse);
    });

    testWidgets('scrolls a long list at the edge', (t) async {
      final store = await list(t, [for (var i = 0; i < 40; i++) 'Item $i']);
      final finger = await t.startGesture(t.getCenter(handles.at(2)));
      await finger.moveTo(const Offset(30, 780));
      for (var i = 0; i < 120; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await t.pumpAndSettle();
      final at = (await stored(store)).indexOf('Item 2');
      expect(at, greaterThan(20));
      expect(shown(t)[at], 'Item 2');
      expect(store.written, ['item.update position']);
    });

    testWidgets('another finger cannot tick an item meanwhile', (t) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      final finger = await t.startGesture(t.getCenter(handles.first));
      await finger.moveBy(const Offset(0, 10));
      await t.pump();
      await t.tap(find.byType(Checkbox).last, warnIfMissed: false);
      await t.pump();
      expect(store.written, isEmpty);
      await finger.up();
      await t.pumpAndSettle();
    });

    testWidgets('screen readers and keyboards can move items', (t) async {
      final semantics = t.ensureSemantics();
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      final id = CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Move down'),
      );
      final node = t.getSemantics(handles.first);
      expect(node.getSemanticsData().customSemanticsActionIds, contains(id));
      node.owner!.performAction(node.id, SemanticsAction.customAction, id);
      await t.pumpAndSettle();
      expect(await stored(store), ['Eggs', 'Milk', 'Tea']);
      await t.showKeyboard(fields.last);
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await t.pumpAndSettle();
      expect(await stored(store), ['Eggs', 'Tea', 'Milk']);
      semantics.dispose();
    });

    testWidgets('numbers the list again when there is no room', (t) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea'], step: 1);
      final finger = await t.startGesture(t.getCenter(handles.last));
      await finger.moveBy(const Offset(0, -100));
      await t.pump();
      await finger.up();
      await t.pumpAndSettle();
      expect(await stored(store), ['Tea', 'Milk', 'Eggs']);
      expect((await rows(store)).map((r) => r['position']), [
        '1024',
        '2048',
        '3072',
      ]);
    });

    testWidgets('a failure puts the item back', (t) async {
      final store = await list(t, ['Milk', 'Eggs']);
      store.failing = 'item.update';
      final finger = await t.startGesture(t.getCenter(handles.first));
      await finger.moveBy(const Offset(0, 60));
      await t.pump();
      await finger.up();
      await t.pumpAndSettle();
      expect(shown(t), ['Milk', 'Eggs']);
      expect(find.textContaining('Couldn’t move this item'), findsOneWidget);
      expect(await stored(store), ['Milk', 'Eggs']);
    });
  });

  group('changes from another device', () {
    Future<void> remote(
      WidgetTester t,
      WatchedStore store,
      int i,
      String values,
    ) async {
      await store.db.customStatement(
        "UPDATE records SET payload=json_patch(payload,?) WHERE kind='item' AND id=?",
        [values, item(i)],
      );
      store.changed();
      await t.pump();
      await t.pump();
    }

    testWidgets('appear without touching the item being typed', (t) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      await t.showKeyboard(fields.first);
      t.testTextInput.enterText('Milk 2 l');
      await t.pump();
      await remote(t, store, 0, '{"content":"Other"}');
      await remote(t, store, 1, '{"content":"Six eggs"}');
      await remote(t, store, 2, '{"position":"1","completed":true}');
      await t.pumpAndSettle();
      expect(shown(t), ['Tea', 'Milk 2 l', 'Six eggs']);
      expect(focused(t), 1);
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(await stored(store), ['Tea', 'Milk 2 l', 'Six eggs']);
    });

    testWidgets('wait until a move is over', (t) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      final finger = await t.startGesture(
        t.getCenter(find.byTooltip('Reorder item').first),
      );
      await finger.moveBy(const Offset(0, 60));
      await t.pump();
      await remote(t, store, 2, '{"content":"Green tea"}');
      expect(shown(t), ['Milk', 'Eggs', 'Tea']);
      await finger.up();
      await t.pumpAndSettle();
      expect(shown(t), ['Eggs', 'Milk', 'Green tea']);
    });
  });

  test('line breaks never reach the text', () {
    final lines = <String>[];
    var enters = 0;
    final breaks = LineBreaks(onEnter: () => enters++, onLines: lines.addAll);
    TextEditingValue at(String text, int cursor) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
    expect(breaks.formatEditUpdate(at('ab', 1), at('a\nb', 2)), at('ab', 1));
    expect((enters, lines.length), (1, 0));
    expect(breaks.formatEditUpdate(at('', 0), at('a\nb\n c ', 7)), at('a', 1));
    expect(enters, 1);
    expect(lines, ['b', ' c ']);
    // Text that came from elsewhere with a break in it can still be edited.
    expect(
      breaks.formatEditUpdate(at('a\nb', 3), at('a\nbc', 4)),
      at('a\nbc', 4),
    );
  });

  testWidgets('items without text stay in the list only', (t) async {
    final store = WatchedStore();
    await seed(store, ['Milk', '', 'Bread', ''], done: {0});
    await store.edit(
      const NoteKey('note', note),
      'note.update',
      {'pinned': true},
      {'pinned': true},
    );
    await startWorkspace(t, store: store);
    expect(find.text('Milk, Bread'), findsOneWidget);
    expect(find.text('1 of 2 done'), findsOneWidget);
    await go(t, '/notes');
    expect(find.text('Bread'), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(await notesAsText(store, [note]), 'Shop\n\n[x] Milk\n[ ] Bread');
    await go(t, '/notes/edit/$note');
    expect(find.byType(EditableText), findsNWidgets(5));
    expect(await store.list('item', parent: note), hasLength(4));
  });
}
