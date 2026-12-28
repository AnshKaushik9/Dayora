import 'dart:async';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/shared/page_scroll.dart';
import 'package:dayora/shared/tab_pages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

class _Schedules extends Schedules {
  _Schedules(super.store);
  int refreshed = 0;
  @override
  void refresh() => refreshed++;
}

const touch = Offset(226, 500);
const mains = [
  '/home',
  '/notes',
  '/reminders?show=alarms',
  '/reminders?show=reminders',
  '/settings',
];
final _view = find.byType(PageScroll).hitTestable();

void main() {
  late AccountStore store;
  late QuietGateway gateway;
  late _Schedules engine;
  var felt = 0;
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUp(() {
    felt = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') felt++;
      return null;
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Future<void> note(String title) =>
      store.put('records', NoteKey('note', title), {
        'note_id': title,
        'title': title,
        'body': 'Text',
        'pinned': true,
        'updated_at': '2026-12-20T10:00:00Z',
      });

  Future<void> open(WidgetTester t, {int notes = 1}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(452, 985);
    addTearDown(t.view.reset);
    gateway = QuietGateway();
    await startWorkspace(t, gateway: gateway);
    store = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    ).read(accountRuntimeProvider)!.store!;
    engine = Schedules.instances[store] = _Schedules(store);
    for (var i = 0; i < notes; i++) {
      await note('Note $i');
    }
    store.changed();
    await t.pumpAndSettle();
    gateway.checks = 0;
  }

  Future<void> go(WidgetTester t, String path) async {
    ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    ).read(routerProvider).go(path);
    await t.pumpAndSettle();
  }

  /// How far the page stands below its place.
  double gap(WidgetTester t) {
    final scroll = find.descendant(
      of: _view.first,
      matching: find.byKey(const ValueKey('screen-scroll')),
    );
    return t.getTopLeft(scroll).dy - t.getTopLeft(_view.first).dy;
  }

  ScrollPosition position(WidgetTester t) => t
      .state<ScrollableState>(
        find
            .descendant(of: _view.first, matching: find.byType(Scrollable))
            .first,
      )
      .position;

  Future<void> move(WidgetTester t, TestGesture finger, Offset by) async {
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(by / 10);
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> pull(WidgetTester t, double by) async {
    final finger = await t.startGesture(touch);
    await move(t, finger, Offset(0, by));
    await finger.up();
    await t.pump();
  }

  testWidgets('every main page follows the finger and snaps back', (t) async {
    await open(t);
    for (final path in mains) {
      await go(t, path);
      final checks = gateway.checks;
      final finger = await t.startGesture(touch);
      await move(t, finger, const Offset(0, 40));
      final gaps = [gap(t)];
      for (var i = 0; i < 4; i++) {
        await move(t, finger, const Offset(0, 100));
        gaps.add(gap(t));
      }
      // Always further, always harder, never as far as the finger.
      expect(gaps.first, greaterThan(0), reason: path);
      expect(gaps.last, inInclusiveRange(120, 260), reason: path);
      for (var i = 2; i < gaps.length; i++) {
        expect(gaps[i], greaterThan(gaps[i - 1]), reason: path);
        expect(
          gaps[i] - gaps[i - 1],
          lessThan(gaps[i - 1] - gaps[i - 2] + .01),
          reason: path,
        );
      }
      // Pushed back below the threshold, letting go only closes the gap.
      await move(t, finger, const Offset(0, -380));
      expect(gap(t), inExclusiveRange(0, PullToRefresh.threshold));
      await finger.up();
      var last = gap(t);
      for (var i = 0; i < 40 && last > 0; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(gap(t), lessThan(last + .001), reason: path);
        last = gap(t);
      }
      expect(last, 0, reason: path);
      expect(gateway.checks, checks, reason: path);
      await t.pumpAndSettle();
    }
  });

  testWidgets('a full pull reads everything again', (t) async {
    await open(t);
    for (final path in mains) {
      await go(t, path);
      final checks = gateway.checks, alarms = engine.refreshed;
      var announced = 0;
      void count() => announced++;
      store.addListener(count);
      await pull(t, 260);
      await t.pump(const Duration(milliseconds: 450));
      // The gap stays open for the spinner while the refresh runs.
      expect(gap(t), closeTo(PullToRefresh.hold, 1), reason: path);
      expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);
      expect(gateway.checks, checks + 1, reason: path);
      expect(engine.refreshed, alarms + 1, reason: path);
      expect(announced, greaterThan(0), reason: path);
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(gap(t), 0, reason: path);
      expect(find.bySemanticsLabel('Refreshing'), findsNothing);
      store.removeListener(count);
      expect(
        find.text('You are offline. Changes sync when you reconnect.'),
        findsOneWidget,
        reason: path,
      );
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    }
  });

  testWidgets('new data appears, and online there is no message', (t) async {
    await open(t);
    gateway.online = true;
    for (final path in ['/home', '/notes']) {
      await go(t, path);
      final title = 'From elsewhere $path';
      await note(title);
      await t.pumpAndSettle();
      expect(find.text(title), findsNothing);
      await pull(t, 260);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    }
  });

  testWidgets('Synchronization only announces what was asked for', (t) async {
    await open(t);
    gateway.online = true;
    final container = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    final runtime = container.read(accountRuntimeProvider)!;
    await runtime.session.refresh();
    var answer = Completer<Document>();
    final sync = runtime.sync = SyncWorker(store, (_, _) => answer.future)
      ..lastSuccessfulSync = DateTime(2026, 12, 26, 9);
    await go(t, '/settings/sync');
    final busy = find.text('Synchronizing…');
    Future<void> end() async {
      answer.completeError(StateError('no answer'));
      await t.pumpAndSettle();
      sync.status = null;
      answer = Completer<Document>();
    }

    unawaited(sync.run());
    await t.pumpAndSettle();
    expect(sync.synchronizing, isTrue);
    expect(busy, findsNothing);
    await end();
    unawaited(sync.run(force: true));
    await t.pumpAndSettle();
    expect(busy, findsOneWidget);
    await end();
    expect(busy, findsNothing);
    unawaited(sync.run());
    await t.pumpAndSettle();
    expect(busy, findsNothing);
    await end();
  });

  testWidgets('the threshold is felt once per touch', (t) async {
    await open(t);
    await pull(t, 100);
    await t.pumpAndSettle();
    expect(felt, 0);
    final finger = await t.startGesture(touch);
    await move(t, finger, const Offset(0, 220));
    expect(felt, 1);
    for (var i = 0; i < 3; i++) {
      await move(t, finger, const Offset(0, -140));
      await move(t, finger, const Offset(0, 140));
    }
    expect(felt, 1);
    await finger.up();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    await pull(t, 260);
    expect(felt, 2);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
  });

  testWidgets('scrolling comes first, and closes the gap first', (t) async {
    await open(t, notes: 24);
    await go(t, '/notes');
    position(t).jumpTo(120);
    await t.pump();
    final finger = await t.startGesture(touch);
    await move(t, finger, const Offset(0, 100));
    // Still scrolling back to the top.
    expect(position(t).pixels, greaterThan(0));
    expect(gap(t), 0);
    await move(t, finger, const Offset(0, 160));
    expect(position(t).pixels, 0);
    expect(gap(t), greaterThan(20));
    await move(t, finger, const Offset(0, -80));
    expect(position(t).pixels, 0);
    expect(gap(t), greaterThan(0));
    await move(t, finger, const Offset(0, -160));
    expect(gap(t), 0);
    expect(position(t).pixels, greaterThan(20));
    await finger.up();
    await t.pumpAndSettle();
    expect(gateway.checks, 0);
    // A fling to the top stops there.
    position(t).jumpTo(position(t).maxScrollExtent);
    await t.flingFrom(const Offset(226, 300), const Offset(0, 300), 4000);
    await t.pumpAndSettle();
    expect((position(t).pixels, gap(t)), (0, 0));
    expect(gateway.checks, 0);
  });

  testWidgets('the list can be scrolled during a refresh', (t) async {
    await open(t, notes: 24);
    await go(t, '/notes');
    await pull(t, 260);
    await t.pump(const Duration(milliseconds: 300));
    final finger = await t.startGesture(touch);
    await move(t, finger, const Offset(0, -260));
    expect(gap(t), 0);
    final at = position(t).pixels;
    expect(at, greaterThan(40));
    await t.pump(const Duration(milliseconds: 100));
    await finger.up();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(gap(t), 0);
    expect(position(t).pixels, greaterThanOrEqualTo(at));
    expect(gateway.checks, 1);
  });

  testWidgets('a held finger starts no second refresh', (t) async {
    await open(t);
    await pull(t, 260);
    await t.pump(const Duration(milliseconds: 300));
    final finger = await t.startGesture(touch);
    await move(t, finger, const Offset(0, 260));
    await t.pump(const Duration(seconds: 1));
    expect(gap(t), greaterThan(PullToRefresh.threshold));
    await finger.up();
    await t.pumpAndSettle();
    expect(gap(t), 0);
    expect(gateway.checks, 1);
    expect(felt, 1);
  });

  testWidgets('a sideways swipe never pulls, a pull never swipes', (t) async {
    await open(t);
    double tab() =>
        TabPages.of(t.element(find.byType(BranchPages))).position.value;
    var finger = await t.startGesture(touch);
    await move(t, finger, const Offset(-120, 30));
    await move(t, finger, const Offset(0, 200));
    expect(tab(), greaterThan(.1));
    expect(gap(t), 0);
    await move(t, finger, const Offset(120, 0));
    await finger.up();
    await t.pumpAndSettle();
    finger = await t.startGesture(touch);
    await move(t, finger, const Offset(20, 120));
    await move(t, finger, const Offset(-200, 100));
    expect(gap(t), greaterThan(40));
    expect(tab(), 0);
    await finger.up();
    // Away during the refresh, and back after it.
    await t.pump(const Duration(milliseconds: 200));
    await t.flingFrom(touch, const Offset(-250, 0), 1500);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(tab(), 1);
    await t.flingFrom(touch, const Offset(250, 0), 1500);
    await t.pumpAndSettle();
    expect((tab(), gap(t)), (0, 0));
  });

  testWidgets('pages behind the main ones do not pull', (t) async {
    await open(t);
    for (final path in [
      '/settings/sync',
      '/settings/preferences',
      '/notes/archive',
      '/notes/trash',
      '/home/activity',
      '/reminders/activity',
    ]) {
      await go(t, path);
      final finger = await t.startGesture(touch);
      await move(t, finger, const Offset(0, 300));
      expect(gap(t), 0, reason: path);
      await finger.up();
      await t.pumpAndSettle();
    }
    expect((gateway.checks, felt), (0, 0));
  });

  testWidgets('reduced motion opens and closes the gap at once', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(t);
    await pull(t, 260);
    expect(gap(t), PullToRefresh.hold);
    await t.pump(const Duration(seconds: 1));
    expect(gap(t), 0);
    await t.pumpAndSettle();
  });

  group('alone', () {
    Future<void> show(WidgetTester t, RefreshCallback refresh) => t.pumpWidget(
      MaterialApp(
        theme: dayoraTheme(Palette.light),
        home: PageScroll(
          onRefresh: refresh,
          padding: EdgeInsets.zero,
          child: const SizedBox(height: 100),
        ),
      ),
    );

    testWidgets('a failed refresh closes and can be repeated', (t) async {
      var calls = 0;
      await show(t, () async {
        calls++;
        throw StateError('no answer');
      });
      for (var i = 1; i <= 2; i++) {
        await pull(t, 260);
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        expect(t.takeException(), isStateError);
        expect((gap(t), calls), (0, i));
      }
    });

    testWidgets('an endless refresh lets the page go', (t) async {
      await show(t, () => Completer<void>().future);
      await pull(t, 260);
      await t.pump(const Duration(seconds: 5));
      expect(gap(t), closeTo(PullToRefresh.hold, 1));
      await t.pump(PullToRefresh.longest);
      await t.pump();
      await t.pumpAndSettle();
      expect(gap(t), 0);
    });
  });
}
