import 'package:dayora/core/tokens.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/reminders/pages.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/reminders/today.dart';
import 'package:dayora/shared/day_clock.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

/// Store that is slow or fails for one command.
class SlowStore extends AccountStore {
  SlowStore() : super(AccountDatabase(NativeDatabase.memory(), testOwner));
  String? failing;

  @override
  Future<void> edit(
    NoteKey key,
    String command,
    Document body,
    Document projection,
  ) {
    if (command == failing) throw StateError('storage');
    return super.edit(key, command, body, projection);
  }
}

/// Android is not reached here. Its deliveries are set by each test.
class QuietSchedules extends Schedules {
  QuietSchedules(super.store);
  int refreshed = 0;

  @override
  void refresh() => refreshed++;
}

final _real = DateTime.now();
DateTime at(int hour, [int minute = 0, int days = 0]) =>
    DateTime(_real.year, _real.month, _real.day + days, hour, minute);
int ms(DateTime time) => time.millisecondsSinceEpoch;

Future<void> go(WidgetTester t, String path) async {
  GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
  await t.pumpAndSettle();
}

String pathOf(WidgetTester t) =>
    GoRouter.of(t.element(find.byType(Scaffold).first)).state.uri.toString();

Future<void> hit(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<SlowStore> start(
  WidgetTester t, {
  DateTime Function()? clock,
  String path = '/home',
}) async {
  t.view
    ..physicalSize = const Size(452, 985)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final store = SlowStore();
  Schedules.instances[store] = QuietSchedules(store);
  await startWorkspace(t, store: store, clock: clock ?? () => at(10));
  await go(t, path);
  return store;
}

Future<void> reminder(
  AccountStore store,
  String id,
  DateTime due, {
  String repeat = 'DAILY',
  String? state,
  DateTime? done,
}) async {
  await Schedules.save(store, {
    'id': id,
    'type': 'reminder',
    'title': 'Task $id',
    'anchor': due.toIso8601String().substring(0, 16),
    'zone': 'UTC',
    'repeat': repeat,
    'days': <int>[],
    'enabled': true,
    'muted': false,
    'priority': 'Normal',
  });
  if (state == null) {
    Schedules.instances[store]!.deliveries.add({
      'id': id,
      'occurrence': '$id-${due.day}',
      'status': 'scheduled',
      'at': ms(due),
    });
  } else {
    await Schedules.instances[store]!.outcome(
      NoteKey('occurrence', '$id-${due.day}', id),
      state,
      ms(done ?? due),
      ms(due),
    );
  }
}

TextStyle styleOf(WidgetTester t, String text) =>
    DefaultTextStyle.of(t.element(find.text(text))).style;

void main() {
  group('list notes', () {
    Future<SlowStore> list(WidgetTester t, List<String> names) async {
      final store = await start(t, path: '/notes');
      final id = await createNote(store, title: 'Shop', kind: 'checklist');
      for (final (i, name) in names.indexed) {
        final body = {
          'content': name,
          'position': '${(i + 1) * 1024}',
          'completed': false,
        };
        await store.edit(NoteKey('item', 'i$i', id), 'item.create', body, {
          ...body,
          'item_id': 'i$i',
          'note_id': id,
        });
      }
      await go(t, '/notes/edit/$id');
      return store;
    }

    testWidgets('one tap on the cross removes the item in the next frame', (
      t,
    ) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      final cross = find.widgetWithIcon(IconButton, Icons.close);
      // The whole button lies on the page and receives taps, edges included.
      final box = t.getRect(cross.at(1));
      expect(box.size, const Size.square(Space.target));
      expect(box.right, lessThanOrEqualTo(452 - 20));
      for (final point in [
        box.center,
        box.centerLeft + const Offset(2, 0),
        box.centerRight - const Offset(2, 0),
      ]) {
        expect(
          t.hitTestOnBinding(point).path.map((e) => e.target),
          contains(t.renderObject(cross.at(1))),
        );
      }
      await t.tap(cross.at(1));
      await t.pump();
      expect(find.text('Eggs'), findsNothing);
      expect(cross, findsNWidgets(2));
      await t.pumpAndSettle();
      expect((await store.list('item')).map((i) => i['content']), [
        'Milk',
        'Tea',
      ]);
      expect(find.text('0 of 2 done'), findsOneWidget);
    });

    testWidgets('removing the item being typed keeps the keyboard', (t) async {
      final store = await list(t, ['Milk', 'Eggs', 'Tea']);
      await t.showKeyboard(find.widgetWithText(TextField, 'Eggs'));
      t.testTextInput.enterText('Eggs and');
      await t.pump();
      expect(t.testTextInput.isVisible, isTrue);
      for (final left in [2, 1]) {
        await t.tap(find.byTooltip('Remove item').at(left - 1));
        await t.pump();
        expect(find.byTooltip('Remove item'), findsNWidgets(left));
        expect(t.testTextInput.isVisible, isTrue);
      }
      await t.tap(find.byTooltip('Remove item'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Remove item'), findsNothing);
      expect(t.testTextInput.isVisible, isFalse);
      await t.pump(const Duration(seconds: 1));
      expect(await store.list('item'), isEmpty);
    });

    testWidgets('an item that could not be removed comes back', (t) async {
      final store = await list(t, ['Milk']);
      store.failing = 'item.remove';
      await hit(t, find.byTooltip('Remove item'));
      expect(find.text('Milk'), findsOneWidget);
      expect(find.textContaining('Couldn’t remove'), findsOneWidget);
    });

    testWidgets('a new list is ready for typing at once', (t) async {
      final store = await start(t, path: '/notes');
      await hit(t, find.byTooltip('New note'));
      await t.tap(find.text('List'));
      await t.pumpAndSettle();
      expect(find.byType(Checkbox), findsOneWidget);
      expect(find.textContaining('done'), findsNothing);
      final field = t.widget<EditableText>(
        find.descendant(
          of: find.byType(TextField).last,
          matching: find.byType(EditableText),
        ),
      );
      expect(field.focusNode.hasFocus, isTrue);
      expect(t.testTextInput.isVisible, isTrue);
      expect(await store.list('note'), isEmpty);
      t.testTextInput.enterText('Milk\n');
      await t.pumpAndSettle();
      expect((await store.list('item')).map((i) => i['content']), ['Milk', '']);
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(find.text('0 of 1 done'), findsOneWidget);
    });
  });

  group('greeting', () {
    test('changes at 12:00, 18:00 and 22:00', () {
      String text(int hour, [int minute = 0]) => greeting(at(hour, minute));
      expect(text(0), 'Good morning');
      expect(text(11, 59), 'Good morning');
      expect(text(12), 'Good afternoon');
      expect(text(18), 'Good evening');
      expect(text(21, 59), 'Good evening');
      expect(text(22), 'Good night');
      expect(text(23, 59), 'Good night');
    });

    testWidgets('changes at 22:00 while Home is open', (t) async {
      var now = at(21, 59);
      await start(t, clock: () => now);
      expect(find.text('Good evening'), findsOneWidget);
      now = at(22);
      await t.pump(const Duration(minutes: 1));
      await t.pump();
      expect(find.text('Good night'), findsOneWidget);
    });
  });

  group("today's reminders", () {
    testWidgets('a tap strikes it through and another takes that back', (
      t,
    ) async {
      final store = await start(t);
      await reminder(store, 'a', at(0), state: 'delivered');
      await reminder(store, 'b', at(18));
      await t.pumpAndSettle();
      expect(find.text('0 of 2 done'), findsOneWidget);
      await hit(t, find.text('Task a'));
      expect(find.text('1 of 2 done'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(styleOf(t, 'Task a').decoration, TextDecoration.lineThrough);
      expect(
        styleOf(t, 'Task b').decoration,
        isNot(TextDecoration.lineThrough),
      );
      // Same place in the list.
      expect(
        t.getTopLeft(find.text('Task a')).dy,
        lessThan(t.getTopLeft(find.text('Task b')).dy),
      );
      await hit(t, find.text('Task a'));
      expect(find.text('0 of 2 done'), findsOneWidget);
      expect(
        styleOf(t, 'Task a').decoration,
        isNot(TextDecoration.lineThrough),
      );
      final row = (await store.list('occurrence')).single;
      expect(row['state'], 'delivered', reason: 'the state before completion');
      expect(row['before'], isNull);
      final sent = (await store.pending()).last;
      expect(sent.command, 'occurrence.save');
      expect(sent.body['reopen'], isTrue);
      expect(row.containsKey('reopen'), isFalse);
    });

    testWidgets('a long press opens it and a failure restores it', (t) async {
      final store = await start(t);
      await reminder(store, 'a', at(18));
      await t.pumpAndSettle();
      store.failing = 'occurrence.save';
      await hit(t, find.text('Task a'));
      expect(find.text('0 of 1 done'), findsOneWidget);
      expect(
        styleOf(t, 'Task a').decoration,
        isNot(TextDecoration.lineThrough),
      );
      expect(find.textContaining('Couldn’t save'), findsOneWidget);
      await t.longPress(find.text('Task a'));
      await t.pumpAndSettle();
      expect(pathOf(t), '/reminders/edit/a');
    });

    testWidgets('midnight starts a new day while Home is open', (t) async {
      var now = at(23, 59);
      final store = await start(t, clock: () => now);
      await reminder(store, 'a', at(9), state: 'completed');
      await reminder(store, 'a', at(9, 0, 1));
      await t.pumpAndSettle();
      expect(find.text('1 of 1 done'), findsOneWidget);
      now = at(0, 0, 1);
      await t.pump(const Duration(minutes: 1));
      await t.pumpAndSettle();
      expect(find.text('0 of 1 done'), findsOneWidget);
      expect(
        styleOf(t, 'Task a').decoration,
        isNot(TextDecoration.lineThrough),
      );
      final engine = Schedules.instances[store]! as QuietSchedules;
      expect(engine.refreshed, 1);
      // Yesterday stays in the history.
      expect((await store.list('occurrence')).single['state'], 'completed');
    });

    testWidgets('a new day is noticed when the app returns', (t) async {
      var now = at(20);
      final store = await start(t, clock: () => now);
      await reminder(store, 'a', at(9), state: 'completed');
      await t.pumpAndSettle();
      expect(find.text('1 of 1 done'), findsOneWidget);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
      }
      now = at(8, 0, 1);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(state);
      }
      await t.pumpAndSettle();
      expect(find.text('0 of 0 done'), findsOneWidget);
      expect(find.text('Good morning'), findsOneWidget);
    });

    test('one entry for each unfinished reminder', () {
      Document row(String id, {bool on = true, String type = 'reminder'}) => {
        'id': id,
        'type': type,
        'title': id,
        'enabled': on,
        'repeat': 'DAILY',
      };
      Document event(String parent, String id, String state, DateTime due) => {
        'id': id,
        'parent': parent,
        'state': state,
        'at': ms(due),
        'target': ms(due),
      };
      final engine = Schedules(
        AccountStore(AccountDatabase(NativeDatabase.memory(), 'owner')),
      );
      engine.deliveries.addAll([
        {
          'id': 'moved',
          'occurrence': 'm2',
          'status': 'scheduled',
          'at': ms(at(18)),
        },
        // After an undone completion Android holds today and tomorrow.
        {
          'id': 'undone',
          'occurrence': 'u1',
          'status': 'scheduled',
          'at': ms(at(17)),
        },
        {
          'id': 'undone',
          'occurrence': 'u2',
          'status': 'scheduled',
          'at': ms(at(17, 0, 1)),
        },
        {
          'id': 'ring',
          'occurrence': 'r1',
          'status': 'scheduled',
          'at': ms(at(7)),
        },
      ]);
      final entries = dayEntries(
        now: at(10),
        engine: engine,
        schedules: [
          row('moved'),
          row('undone'),
          row('off', on: false),
          row('offDone', on: false),
          row('late'),
          row('ring', type: 'alarm'),
          {...row('gone'), 'deleted': true},
        ],
        history: [
          event('moved', 'm1', 'missed', at(9)),
          event('undone', 'u1', 'scheduled', at(17)),
          event('off', 'o1', 'delivered', at(9)),
          event('offDone', 'd1', 'completed', at(8)),
          // Due yesterday, completed today.
          {...event('late', 'l1', 'completed', at(9, 0, -1)), 'at': ms(at(6))},
          event('gone', 'g1', 'completed', at(9)),
        ],
      );
      expect(
        [for (final e in entries) '${e.id} ${e.done}'],
        ['l1 true', 'd1 true', 'u1 false', 'm2 false'],
      );
    });
  });

  group('progress tiles', () {
    testWidgets('open the reminders behind each number', (t) async {
      final store = await start(t);
      await reminder(store, 'a', at(8), state: 'completed');
      await reminder(store, 'b', at(9), state: 'completed');
      await reminder(store, 'c', at(18));
      await reminder(
        store,
        'old',
        at(9, 0, -3),
        repeat: 'ONCE',
        state: 'completed',
      );
      await t.pumpAndSettle();
      await hit(t, find.text('Completed'));
      expect(pathOf(t), '/home/activity?show=completed');
      expect(find.text('Today · 2'), findsOneWidget);
      expect(find.text('Earlier · 1'), findsOneWidget);
      expect(find.text('Task c'), findsNothing);

      // An undone entry stays until the tab changes, so it can be redone.
      await hit(t, find.text('Task a'));
      expect(find.text('Today · 1'), findsOneWidget);
      expect(find.text('Task a'), findsOneWidget);
      await hit(t, find.text('Pending'));
      expect(find.text('Today · 2'), findsOneWidget);
      expect(find.text('Task a'), findsOneWidget);
      expect(find.text('Task b'), findsNothing);

      await hit(t, find.byTooltip('Edit reminder').first);
      expect(find.text('Edit reminder'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(ReminderActivity), findsOneWidget);
      await hit(t, find.byIcon(Icons.arrow_back));
      expect(Uri.parse(pathOf(t)).path, '/home');
      expect(find.text('1 of 3 done'), findsOneWidget);
    });

    testWidgets('Pending opens the pending list', (t) async {
      final store = await start(t);
      await reminder(store, 'c', at(18));
      await t.pumpAndSettle();
      await hit(t, find.text('Pending'));
      expect(pathOf(t), '/home/activity?show=pending');
      await hit(t, find.text('Task c'));
      expect(find.text('Today · 0'), findsOneWidget);
      expect(styleOf(t, 'Task c').decoration, TextDecoration.lineThrough);
    });
  });

  testWidgets('the Reminders page uses the same completion', (t) async {
    final store = await start(t);
    await reminder(store, 'a', at(9), state: 'delivered');
    await go(t, '/reminders?show=reminders');
    expect(find.text('Today'), findsOneWidget);
    await hit(t, find.byTooltip('Complete reminder'));
    expect(find.text('Today'), findsOneWidget);
    expect(styleOf(t, 'Task a').decoration, TextDecoration.lineThrough);
    await hit(t, find.byTooltip('Undo completion'));
    expect(styleOf(t, 'Task a').decoration, isNot(TextDecoration.lineThrough));
    expect(find.byTooltip('Complete reminder'), findsOneWidget);
  });

  testWidgets('cards ease down when held, but not for a button inside', (
    t,
  ) async {
    final store = await start(t);
    await reminder(store, 'a', at(18));
    await go(t, '/reminders?show=reminders');
    double scale() => t
        .widget<AnimatedScale>(
          find.descendant(
            of: find.byType(ScheduleTile),
            matching: find.byType(AnimatedScale),
          ),
        )
        .scale;
    expect(scale(), 1);
    var touch = await t.startGesture(t.getCenter(find.text('Task a')));
    await t.pump(const Duration(milliseconds: 150));
    expect(scale(), .97);
    await touch.cancel();
    await t.pumpAndSettle();
    expect(scale(), 1);
    touch = await t.startGesture(
      t.getCenter(find.byTooltip('Complete reminder')),
    );
    await t.pump(const Duration(milliseconds: 150));
    expect(scale(), 1);
    await touch.cancel();
    await t.pumpAndSettle();
  });

  testWidgets('tabs are full size targets', (t) async {
    await start(t, path: '/reminders');
    final tab = find.descendant(
      of: find.byType(SegmentedTabs),
      matching: find.byType(InkWell),
    );
    for (final element in tab.evaluate()) {
      expect(element.size!.height, greaterThanOrEqualTo(Space.target));
    }
  });
}
