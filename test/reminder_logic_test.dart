import 'dart:convert';

import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/pages.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/reminders/today.dart';
import 'package:dayora/shared/motion.dart';
import 'package:dayora/shared/page_scroll.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

/// Android is not reached here. Its plan is set by each test.
class PlannedSchedules extends Schedules {
  PlannedSchedules(super.store);
  @override
  void refresh() {}
}

final _real = DateTime.now();
DateTime at(int hour, [int days = 0]) =>
    DateTime(_real.year, _real.month, _real.day + days, hour);
int ms(DateTime time) => time.millisecondsSinceEpoch;
String anchor(DateTime time) => time.toIso8601String().substring(0, 16);

Document row(
  String id, {
  String repeat = 'DAILY',
  bool on = true,
  bool muted = false,
  DateTime? time,
}) => {
  'id': id,
  'type': 'reminder',
  'title': 'Task $id',
  'message': '',
  'anchor': anchor(time ?? at(9)),
  'zone': 'UTC',
  'repeat': repeat,
  'days': <int>[],
  'enabled': on,
  'muted': muted,
  'priority': 'Normal',
};
Document event(String id, String state, DateTime due, {DateTime? when}) => {
  'id': '$id-${due.day}',
  'parent': id,
  'state': state,
  'at': ms(when ?? due),
  'target': ms(due),
};
Document time(String id, DateTime due, {bool counts = true}) => {
  'occurrence': '$id-${due.day}',
  'at': ms(due),
  'counts': counts,
};

void main() {
  late AccountStore store;
  late PlannedSchedules engine;

  void newStore() {
    store = AccountStore(AccountDatabase(NativeDatabase.memory(), testOwner));
    engine = PlannedSchedules(store);
    Schedules.instances[store] = engine;
  }

  group('the day', () {
    setUp(newStore);
    tearDown(() => store.closeScope());
    List<String> day(
      List<Document> rows, [
      List<Document> history = const [],
    ]) => [
      for (final e in dayEntries(
        now: at(12),
        schedules: rows,
        history: history,
        engine: engine,
      ))
        '${e.id} ${e.done}',
    ];
    final today = _real.day;

    test('counts muted reminders, not the ones that are off', () {
      engine.due = {
        'muted': [time('muted', at(9)), time('muted', at(9, 1))],
        'off': [time('off', at(9)), time('off', at(9, 1))],
      };
      expect(day([row('muted', muted: true), row('off', on: false)]), [
        'muted-$today false',
      ]);
      // What was completed before it was turned off stays completed.
      expect(day([row('off', on: false)], [event('off', 'completed', at(9))]), [
        'off-$today true',
      ]);
    });

    test('leaves out a time from before it was set, unless announced', () {
      engine.due = {
        'a': [time('a', at(9), counts: false), time('a', at(9, 1))],
      };
      expect(day([row('a')]), isEmpty);
      expect(day([row('a')], [event('a', 'cancelled', at(9))]), isEmpty);
      for (final state in ['delivered', 'dismissed', 'missed']) {
        expect(day([row('a')], [event('a', state, at(9))]), ['a-$today false']);
      }
    });

    test('a reading or a swipe does not complete it', () {
      engine
        ..due = {
          'a': [time('a', at(9)), time('a', at(9, 1))],
        }
        ..deliveries.add({
          'id': 'a',
          'occurrence': 'a-$today',
          'status': 'dismissed',
          'at': ms(at(9)),
        });
      expect(day([row('a')], [event('a', 'dismissed', at(9))]), [
        'a-$today false',
      ]);
    });

    test('the current occurrence stays the same once it is completed', () {
      DayEntry current(Document row, List<Document> history) => currentEntry(
        now: at(12),
        row: row,
        history: history,
        engine: engine,
      )!;
      engine.due = {
        'next': [time('next', at(9, 1))],
        'once': [time('once', at(9, -3))],
      };
      final next = row('next', repeat: 'WEEKLY', time: at(9, 1));
      expect(current(next, []).id, 'next-${at(9, 1).day}');
      // Kept as stored, although it can no longer be done from the app.
      final done = current(next, [
        event('next', 'completed', at(9, 1), when: at(11)),
      ]);
      expect((done.id, done.done), ('next-${at(9, 1).day}', true));
      final once = row('once', repeat: 'ONCE', time: at(9, -3));
      expect(current(once, []).done, isFalse);
      expect(current(once, [event('once', 'completed', at(9, -3))]).done, true);
      expect(
        currentEntry(now: at(12), row: row('off', on: false), history: []),
        isNull,
      );
    });

    test('unfinished ones of earlier days are missed, once per reminder', () {
      engine.due = {
        'moved': [time('moved', at(9, 2))],
        'single': [time('single', at(9, -1))],
      };
      List<String?> missed(
        List<Document> history, [
        Set<String?> keep = const {},
      ]) => [
        for (final e in missedEntries(
          now: at(12),
          schedules: [
            row('daily'),
            row('moved', repeat: 'ONCE', time: at(9, 2)),
            row('single', repeat: 'ONCE', time: at(9, -1)),
            row('off', on: false),
          ],
          history: history,
          engine: engine,
          keep: keep,
        ))
          e.id,
      ];
      final history = [
        event('daily', 'dismissed', at(9, -3)),
        event('daily', 'delivered', at(8, -2)),
        event('daily', 'missed', at(9)),
        event('moved', 'delivered', at(9, -1)),
        event('off', 'missed', at(9, -1)),
      ];
      final daily = 'daily-${at(8, -2).day}';
      expect(missed(history), ['single-${at(9, -1).day}', daily]);
      // Completing a later one settles it.
      final later = [...history, event('daily', 'completed', at(10))];
      expect(missed(later), ['single-${at(9, -1).day}']);
      expect(missed(later, {daily}), contains(daily));
    });
  });

  group('Android', () {
    const channel = MethodChannel('dayora/schedules/v1');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    late Document sent;
    late List<Document> events;
    late Schedules live;
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 60));

    setUp(() async {
      events = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'sync') {
          return jsonEncode({'device': 'phone', 'zone': 'UTC'});
        }
        sent = decodeDocument(call.arguments as String);
        return jsonEncode({
          'device': 'phone',
          'zone': 'UTC',
          'events': events,
          'states': <Object>[],
          'due': {
            'm': [time('m', at(9))],
          },
        });
      });
      store = AccountStore(AccountDatabase(NativeDatabase.memory(), 'owner'));
      live = Schedules(store);
      await live.start();
      await settle();
    });
    tearDown(() async {
      await settle();
      await store.closeScope();
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('plans every reminder and notifies only for some', () async {
      await Schedules.save(store, row('m', muted: true));
      await Schedules.save(store, row('off', on: false));
      await Schedules.save(store, {...row('ring'), 'type': 'alarm'});
      await settle();
      final day = sent['day']! as Map;
      expect(
        [for (final r in day['rows'] as List) (r as Map)['id']],
        ['m', 'off'],
      );
      expect(day['from'], ms(at(0)));
      expect(day['to'], ms(at(0, 1)));
      expect(sent['rows'], isEmpty);
      expect(live.due['m']!.single['at'], ms(at(9)));
    });

    test('one completed days ahead is pending again', () async {
      await Schedules.save(store, row('m'));
      final now = ms(DateTime.now()) - 1000;
      Future<void> complete(String id, int at, DateTime due) => live.outcome(
        NoteKey('occurrence', id, 'm'),
        'completed',
        at,
        ms(due),
      );
      await complete('today', now, at(0));
      await complete('ahead', now, at(9, 2));
      // A real completion that lies ahead because the clock was set back.
      await complete('clock', ms(at(10, 2)), at(9, 2));
      live.refresh();
      await settle();
      expect(
        {for (final e in await store.list('occurrence')) e['id']: e['state']},
        {'today': 'completed', 'ahead': 'scheduled', 'clock': 'completed'},
      );
    });

    test(
      'an edit that withdraws a due notification keeps it unfinished',
      () async {
        await Schedules.save(store, row('m'));
        Document told(int seq, String status, DateTime due) => {
          'seq': seq,
          'schedule': 'm',
          'occurrence': 'm-${due.day}',
          'status': status,
          'at': ms(at(10)) + seq,
          'target': ms(due),
        };
        events = [
          told(1, 'posted', at(9)),
          told(2, 'cancelled', at(9)),
          told(3, 'cancelled', at(9, 1)),
        ];
        live.refresh();
        await settle();
        final history = {
          for (final e in await store.list('occurrence')) e['id']: e['state'],
        };
        expect(history, {
          'm-${at(9).day}': 'delivered',
          'm-${at(9, 1).day}': 'cancelled',
        });
      },
    );

    test(
      'a passed single alarm is set for its next time when turned on',
      () async {
        Future<Document> stored() async =>
            (await store.read(const NoteKey('schedule', 'a')))!;
        final alarm = {
          ...row('a', repeat: 'ONCE', on: false, time: at(9, -4)),
          'type': 'alarm',
        };
        await Schedules.save(store, alarm);
        expect(await Schedules.enable(store, 'a', true, at(8)), at(9));
        expect((await stored())['anchor'], anchor(at(9)));
        expect(await Schedules.enable(store, 'a', false, at(12)), isNull);
        expect((await stored())['anchor'], anchor(at(9)));
        expect(await Schedules.enable(store, 'a', true, at(12)), at(9, 1));
        // One that is still to come, or repeats, keeps its time.
        expect(await Schedules.enable(store, 'a', true, at(13)), isNull);
        await Schedules.save(store, {...alarm, 'repeat': 'DAILY'});
        expect(await Schedules.enable(store, 'a', true, at(12)), isNull);
        expect((await stored())['anchor'], anchor(at(9, -4)));
      },
    );
  });

  group('screens', () {
    Future<void> go(WidgetTester t, String path) async {
      GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
      await t.pumpAndSettle();
    }

    String path(WidgetTester t) =>
        GoRouter.of(t.element(find.byType(Scaffold).first)).state.uri.path;
    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    late DateTime clock;
    Future<void> toMidnight(WidgetTester t) async {
      clock = at(0, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
    }

    Future<void> start(WidgetTester t, String path) async {
      clock = at(12);
      t.view
        ..physicalSize = const Size(452, 985)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      newStore();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dayora/schedules/v1'),
        (call) async {
          final args = decodeDocument(call.arguments as String);
          final next = call.method == 'next'
              ? DateTime.parse((args['row']! as Map)['anchor'] as String)
              : null;
          return jsonEncode({
            // Only a single time can have passed for good.
            if (next != null && next.isAfter(at(12))) 'at': ms(next),
          });
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('dayora/schedules/v1'),
          null,
        ),
      );
      await startWorkspace(t, store: store, clock: () => clock);
      await go(t, path);
    }

    Future<void> add(WidgetTester t, Document row, List<Document> due) async {
      engine.due[row['id']! as String] = due;
      await Schedules.save(store, row);
      await t.pumpAndSettle();
    }

    Future<List<Document>> completed() async => [
      for (final e in await store.list('occurrence'))
        if (e['state'] == 'completed') e,
    ];

    testWidgets('only a reminder of today can be completed', (t) async {
      await start(t, '/reminders?show=reminders');
      await add(t, row('w', repeat: 'WEEKLY', time: at(9, 1)), [
        time('w', at(9, 1)),
      ]);
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(find.byType(CompletionRing), findsNothing);
      await go(t, '/reminders/edit/w');
      expect(find.text('Edit reminder'), findsOneWidget);
      expect(find.text('Mark as completed'), findsNothing);
      // It becomes a reminder of today while its page is open.
      await toMidnight(t);
      expect(find.text('Mark as completed'), findsOneWidget);
      await go(t, '/reminders?show=reminders');
      expect(find.text('Today'), findsOneWidget);
      CompletionRing ring() => t.widget(find.byType(CompletionRing));
      expect(ring().done, isFalse);
      final place = t.getCenter(find.byType(CompletionRing));
      await t.tapAt(place);
      await t.pump();
      expect(ring().done, isTrue, reason: 'shown at once');
      await t.tapAt(place);
      await t.pump();
      await t.tapAt(place);
      await t.pumpAndSettle();
      expect(ring().done, isTrue);
      expect(
        DefaultTextStyle.of(t.element(find.text('Task w'))).style.decoration,
        TextDecoration.lineThrough,
      );
      expect(await completed(), hasLength(1));
    });

    testWidgets('overdue, off and completed ones have their own place', (
      t,
    ) async {
      await start(t, '/reminders?show=reminders');
      await add(t, row('late', repeat: 'ONCE', time: at(9, -2)), [
        time('late', at(9, -2)),
      ]);
      await add(t, row('off', on: false), []);
      await add(t, row('mute', muted: true), [time('mute', at(9))]);
      expect(find.text('Overdue'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Muted'), findsOneWidget);
      expect(find.text('Upcoming'), findsNothing);
      expect(
        find.descendant(
          of: find.widgetWithText(ScheduleTile, 'Task late'),
          matching: find.byType(CompletionRing),
        ),
        findsNothing,
      );
      await go(t, '/reminders/activity?show=missed');
      await tap(t, find.text('Complete'));
      await go(t, '/reminders?show=reminders');
      expect(find.text('Overdue'), findsNothing);
      expect(find.text('Completed'), findsOneWidget);
      // The same change on Home: completed today, next to the muted one.
      await go(t, '/home');
      expect(find.text('1 of 2 done'), findsOneWidget);
      await tap(t, find.text('Task late'));
      expect(find.text('0 of 1 done'), findsOneWidget);
    });

    testWidgets('a completed single reminder leaves the page at midnight', (
      t,
    ) async {
      await start(t, '/reminders?show=reminders');
      await add(t, row('once', repeat: 'ONCE'), [time('once', at(9))]);
      await add(t, row('daily'), [
        time('daily', at(9)),
        time('daily', at(9, 1)),
      ]);
      for (final id in ['once', 'daily']) {
        await tap(
          t,
          find.descendant(
            of: find.widgetWithText(ScheduleTile, 'Task $id'),
            matching: find.byType(CompletionRing),
          ),
        );
      }
      // The completions carry the time of the test run. Put them at noon.
      for (final e in await completed()) {
        await store.put(
          'records',
          NoteKey('occurrence', e['id']! as String, e['parent']! as String),
          {...e, 'at': ms(at(12))},
        );
      }
      store.changed();
      await t.pumpAndSettle();
      expect(find.byType(ScheduleTile), findsNWidgets(2));
      await toMidnight(t);
      expect(find.text('Task once'), findsNothing);
      expect(
        t.widget<CompletionRing>(find.byType(CompletionRing)).done,
        isFalse,
        reason: 'the daily one starts again',
      );
      // Nothing is deleted. It can still be opened from the history.
      await go(t, '/reminders/activity?show=completed');
      expect(find.text('Earlier · 2'), findsOneWidget);
      await tap(t, find.text('Task once'));
      expect(find.text('Edit reminder'), findsOneWidget);
      expect(find.text('Mark as not completed'), findsNothing);
    });

    testWidgets('moving a completed reminder to tomorrow starts it afresh', (
      t,
    ) async {
      await start(t, '/reminders?show=reminders');
      for (final id in ['a', 'b']) {
        await add(t, row(id, repeat: id == 'a' ? 'ONCE' : 'DAILY'), [
          time(id, at(9)),
        ]);
        await engine.outcome(
          NoteKey('occurrence', '$id-${at(9).day}', id),
          'completed',
          ms(at(10)),
          ms(at(9)),
        );
      }
      await engine.outcome(
        NoteKey('occurrence', 'b-old', 'b'),
        'completed',
        ms(at(9, -5)),
        ms(at(9, -5)),
      );
      await t.pumpAndSettle();
      expect(await completed(), hasLength(3));
      for (final id in ['a', 'b']) {
        // Another change keeps the completion.
        await go(t, '/reminders/edit/$id');
        await t.enterText(find.byType(TextField).first, 'New $id');
        await tap(t, find.text('Save changes'));
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        expect((await completed()).where((e) => e['parent'] == id), isNotEmpty);

        await go(t, '/reminders/edit/$id');
        expect(find.text('Mark as not completed'), findsOneWidget);
        await tap(t, find.text('Date'));
        await tap(t, find.text('Tomorrow').last);
        await tap(t, find.text('Apply'));
        expect(find.text('Mark as not completed'), findsNothing);
        engine.due[id] = [time(id, at(9, 1))];
        await tap(t, find.text('Save changes'));
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        expect((await completed()).where((e) => e['parent'] == id), isEmpty);
        expect(
          DefaultTextStyle.of(t.element(find.text('New $id'))).style.decoration,
          isNot(TextDecoration.lineThrough),
        );
      }
      expect(find.byType(CompletionRing), findsNothing);
      await go(t, '/reminders/activity?show=completed');
      expect(find.text('Today · 0'), findsOneWidget);
      expect(find.textContaining('Earlier'), findsNothing);
      // The server accepts a completion only into an open state first.
      final sent = [
        for (final op in await store.pending())
          if (op.command == 'occurrence.save' && op.key.id == 'b-old')
            (op.body['state'], op.body['reopen']),
      ];
      expect(sent, [
        ('completed', null),
        ('scheduled', true),
        ('cancelled', null),
      ]);
    });

    testWidgets('another reminder replaces the one being edited', (t) async {
      await start(t, '/home');
      await add(t, row('a'), [time('a', at(9))]);
      await add(t, row('b', repeat: 'WEEKLY', time: at(9, 1)), [
        time('b', at(9, 1)),
      ]);
      await go(t, '/reminders/edit/a');
      expect(find.widgetWithText(TextField, 'Task a'), findsOneWidget);
      await go(t, '/reminders/edit/b');
      expect(find.widgetWithText(TextField, 'Task b'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Task a'), findsNothing);
      expect(find.text('Mark as completed'), findsNothing);
      await tap(t, find.text('Save changes'));
      final titles = [
        for (final r in await store.list('schedule'))
          '${r['id']} ${r['title']}',
      ];
      expect(titles, ['a Task a', 'b Task b']);
    });

    testWidgets('nothing but actions follows the Enabled switch', (t) async {
      await start(t, '/home');
      await add(t, row('a'), [time('a', at(9)), time('a', at(9, 1))]);
      await engine.outcome(
        NoteKey('occurrence', 'a-old', 'a'),
        'completed',
        ms(at(9, -1)),
        ms(at(9, -1)),
      );
      await go(t, '/reminders/edit/a');
      for (final text in ['Next', 'Due', 'History', 'Completed', 'Changes']) {
        expect(find.textContaining('$text '), findsNothing, reason: text);
      }
      expect(find.text('History'), findsNothing);
      double top(String text) => t.getTopLeft(find.text(text)).dy;
      expect(top('Mark as completed'), greaterThan(top('Enabled')));
      expect(top('Delete'), greaterThan(top('Mark as completed')));
      expect(top('Save changes'), top('Delete'));
    });

    testWidgets('the editor completes the occurrence of today and stays open', (
      t,
    ) async {
      await start(t, '/home');
      await add(t, row('a'), [time('a', at(9)), time('a', at(9, 1))]);
      await go(t, '/reminders/edit/a');
      await tap(t, find.text('Mark as completed'));
      expect((await completed()).single['id'], 'a-${at(9).day}');
      expect(find.text('Edit reminder'), findsOneWidget);
      await tap(t, find.text('Mark as not completed'));
      expect(await completed(), isEmpty);
    });

    testWidgets('an overdue single reminder can be renamed and turned off', (
      t,
    ) async {
      await start(t, '/reminders?show=reminders');
      await add(t, row('a', repeat: 'ONCE', time: at(9)), [time('a', at(9))]);
      Future<Document> stored() async =>
          (await store.read(const NoteKey('schedule', 'a')))!;
      await go(t, '/reminders/edit/a');
      await t.enterText(find.byType(TextField).first, 'Renamed');
      await tap(t, find.text('Save changes'));
      expect((await stored())['title'], 'Renamed');
      // The notice of the first save lies over the button for a moment.
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await go(t, '/reminders/edit/a');
      await tap(t, find.text('Enabled'));
      await tap(t, find.text('Save changes'));
      expect((await stored())['enabled'], isFalse);
      expect(find.text('Off'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      // Turning it on needs a time that can still come.
      await go(t, '/reminders/edit/a');
      await tap(t, find.text('Enabled'));
      await tap(t, find.text('Save changes'));
      expect(find.text('Choose a time that is still to come.'), findsOneWidget);
      expect((await stored())['enabled'], isFalse);
    });

    testWidgets('a double tap on Save changes saves once', (t) async {
      await start(t, '/reminders?show=reminders');
      await add(t, row('a', time: at(18)), [time('a', at(18))]);
      final before = (await store.pending()).length;
      await go(t, '/reminders/edit/a');
      final save = t.getCenter(find.text('Save changes'));
      await t.tapAt(save);
      await t.tapAt(save);
      await t.pumpAndSettle();
      expect(await store.pending(), hasLength(before + 1));
      expect(path(t), '/reminders');
    });

    testWidgets('a missed one can be completed and taken back', (t) async {
      await start(t, '/reminders/activity?show=missed');
      await add(t, row('a', repeat: 'ONCE', time: at(9, -1)), [
        time('a', at(9, -1)),
      ]);
      expect(find.text('Missed · 1'), findsOneWidget);
      await tap(t, find.text('Complete'));
      expect(find.text('Missed · 0'), findsOneWidget);
      await tap(t, find.text('Undo'));
      expect(find.text('Missed · 1'), findsOneWidget);
    });

    testWidgets('the alarm switch follows every quick tap', (t) async {
      await start(t, '/reminders?show=alarms');
      await add(t, {...row('a'), 'type': 'alarm'}, []);
      bool shown() => t.widget<DaySwitch>(find.byType(DaySwitch)).value;
      await t.tap(find.byType(DaySwitch));
      await t.pump();
      expect(shown(), isFalse);
      await t.tap(find.byType(DaySwitch));
      await t.pump();
      expect(shown(), isTrue);
      await t.pumpAndSettle();
      expect(
        (await store.read(const NoteKey('schedule', 'a')))!['enabled'],
        isTrue,
      );
    });

    testWidgets('every page moves the same way at both ends', (t) async {
      await start(t, '/home');
      Future<double> stretch(String path, double by) async {
        await go(t, path);
        final view = find.byType(PageScroll).hitTestable().first;
        final scroll = t.widget<SingleChildScrollView>(
          find.descendant(
            of: view,
            matching: find.byType(SingleChildScrollView),
          ),
        );
        expect(scroll.physics, PageScroll.physics, reason: path);
        final state = t.state<ScrollableState>(
          find.descendant(of: view, matching: find.byType(Scrollable)).first,
        );
        state.position.jumpTo(by > 0 ? 0 : state.position.maxScrollExtent);
        await t.pump();
        // Low on the page, where a short list has nothing.
        final touch = await t.startGesture(Offset(226, by > 0 ? 500 : 800));
        for (var i = 0; i < 10; i++) {
          await touch.moveBy(Offset(0, by / 10));
          await t.pump(const Duration(milliseconds: 16));
        }
        // A main page opens a gap for its refresh at the top. Other pages, and
        // every page at its end, stretch.
        final pulls = by > 0 && path != '/notes/archive';
        final gap =
            t.getTopLeft(find.byWidget(scroll)).dy - t.getTopLeft(view).dy;
        final strength = t
            .widget<StretchEffect>(
              find.descendant(of: view, matching: find.byType(StretchEffect)),
            )
            .stretchStrength;
        expect(gap, pulls ? greaterThan(40) : 0, reason: path);
        expect(strength, pulls ? 0 : isNot(0), reason: path);
        final amount = pulls ? gap : strength;
        await touch.up();
        await t.pumpAndSettle();
        return amount;
      }

      for (final by in [200.0, -200.0]) {
        final home = await stretch('/home', by);
        // Below its header the Notes list is a little shorter.
        final near = by > 0 ? 1.5 : .01;
        for (final path in [
          '/settings',
          '/notes',
          '/reminders?show=alarms',
          '/reminders?show=reminders',
        ]) {
          expect(
            await stretch(path, by),
            moreOrLessEquals(home, epsilon: near),
            reason: '$path $by',
          );
        }
        expect(await stretch('/notes/archive', by), isNot(0));
      }
    });
  });
}
