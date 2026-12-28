import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/pages.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/shared/surface.dart';
import 'package:dayora/shared/tab_pages.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

/// Android is not reached here.
class _Schedules extends Schedules {
  _Schedules(super.store);
  @override
  void refresh() {}
}

const size = Size(400, 850);

Finder nav(String name) => find.byKey(ValueKey('nav-$name'));

String location(WidgetTester t) => ProviderScope.containerOf(
  t.element(find.byType(DayoraApp)),
  listen: false,
).read(routerProvider).routerDelegate.currentConfiguration.uri.toString();

Future<void> go(WidgetTester t, String path) async {
  ProviderScope.containerOf(
    t.element(find.byType(DayoraApp)),
    listen: false,
  ).read(routerProvider).go(path);
  await t.pumpAndSettle();
}

String selected(WidgetTester t) => [
  for (final name in ['home', 'notes', 'reminders', 'settings'])
    if (t.widget<Semantics>(nav(name)).properties.selected == true) name,
].single;

MainPage page(WidgetTester t) =>
    TabPages.of(t.element(find.byType(BranchPages))).current.value;
double position(WidgetTester t) =>
    TabPages.of(t.element(find.byType(BranchPages))).position.value;

const start = Offset(200, 400);

Future<void> swipe(WidgetTester t, double dx, {double speed = 1200}) async {
  await t.flingFrom(start, Offset(dx, 0), speed);
  await t.pumpAndSettle();
}

void main() {
  late AccountStore store;
  const channel = MethodChannel('dayora/schedules/v1');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUp(
    () => messenger.setMockMethodCallHandler(
      channel,
      (_) async => '{"at": ${DateTime(2030).millisecondsSinceEpoch}}',
    ),
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    store = AccountStore(AccountDatabase(NativeDatabase.memory(), testOwner));
    Schedules.instances[store] = _Schedules(store);
    for (final (id, type) in [('a', 'alarm'), ('r', 'reminder')]) {
      await store.put('records', NoteKey('schedule', id), {
        'id': id,
        'title': 'Task $id',
        'type': type,
        'enabled': true,
        'repeat': 'DAILY',
        'days': <int>[],
        'zone': 'UTC',
        'anchor': '2030-01-01T09:00',
        'priority': 'Normal',
      });
    }
    await store.put('records', const NoteKey('note', 'n'), {
      'note_id': 'n',
      'title': 'A note',
      'body': 'Its text',
      'kind': 'text',
      'color_id': 'plain',
      'updated_at': '2026-12-01T09:00:00Z',
    });
    await startWorkspace(t, store: store, now: DateTime(2026, 12, 19, 9));
  }

  group('swiping', () {
    testWidgets('visits every main page in order and back', (t) async {
      await open(t);
      final order = [
        ('/home', 'home'),
        ('/notes', 'notes'),
        ('/reminders?show=alarms', 'reminders'),
        ('/reminders?show=reminders', 'reminders'),
        ('/settings', 'settings'),
      ];
      for (final (i, (path, bar)) in order.indexed) {
        if (i > 0) await swipe(t, -200);
        expect(location(t), path);
        expect(selected(t), bar);
        expect(page(t).index, i);
      }
      // There is nothing past the last page.
      await swipe(t, -200);
      expect(location(t), '/settings');
      for (final (path, bar) in order.reversed.skip(1)) {
        await swipe(t, 200);
        expect(location(t), path);
        expect(selected(t), bar);
      }
      await swipe(t, 200);
      expect(location(t), '/home');
    });

    testWidgets('follows the finger, and the bar follows the page', (t) async {
      await open(t);
      final finger = await t.startGesture(start);
      await finger.moveBy(const Offset(-20, 0));
      await finger.moveBy(const Offset(-100, 0));
      await t.pump();
      final before = t.getTopLeft(find.text('Pinned Notes')).dx;
      expect(position(t), closeTo(.25, .06));
      // The next page is ready beside this one.
      expect(find.text('A note'), findsOneWidget);
      expect(selected(t), 'home');
      await finger.moveBy(const Offset(-120, 0));
      await t.pump();
      expect(
        t.getTopLeft(find.text('Pinned Notes')).dx,
        closeTo(before - 120, 1),
      );
      expect(selected(t), 'notes');
      expect(location(t), '/home', reason: 'not decided yet');
      // Back again before letting go.
      await finger.moveBy(const Offset(150, 0));
      await t.pump(const Duration(seconds: 1));
      expect(selected(t), 'home');
      await finger.up();
      await t.pumpAndSettle();
      expect(location(t), '/home');
      expect(position(t), 0);
      expect(find.text('A note'), findsNothing);
    });

    testWidgets('one swipe never skips a page', (t) async {
      await open(t);
      await t.flingFrom(const Offset(395, 400), const Offset(-390, 0), 9000);
      await t.pumpAndSettle();
      expect(location(t), '/notes');
    });

    testWidgets('a moving page can be caught or left by the bar', (t) async {
      await open(t);
      await t.flingFrom(start, const Offset(-200, 0), 1200);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      expect(selected(t), 'notes');
      expect(position(t), lessThan(1));
      await t.tap(nav('settings'));
      await t.pumpAndSettle();
      expect(location(t), '/settings');
      expect(position(t), 4);
      // Back in the middle of a swipe goes home and does not close the app.
      await go(t, '/home');
      await t.flingFrom(start, const Offset(-200, 0), 1200);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(location(t), '/home');
      expect(position(t), 0);
    });

    testWidgets('the edges belong to the back gesture of Android', (t) async {
      await open(t);
      t.view.systemGestureInsets = const FakeViewPadding(left: 30, right: 30);
      for (final (x, dx) in [(8.0, 40.0), (size.width - 8, -40.0)]) {
        await go(t, '/notes');
        // Android hands over the start of its gesture, then takes it back.
        final finger = await t.startGesture(Offset(x, 400));
        for (var i = 0; i < 6; i++) {
          await finger.moveBy(
            Offset(dx, 0),
            timeStamp: Duration(milliseconds: 16 * (i + 1)),
          );
          await t.pump(const Duration(milliseconds: 16));
          expect(position(t), 1);
        }
        await finger.cancel();
        await t.pumpAndSettle();
        expect(location(t), '/notes');
      }
      // So Back leads to Home once, and does not close the app from there.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(location(t), '/home');
      await t.flingFrom(start, const Offset(-200, 0), 1200);
      await t.pumpAndSettle();
      expect(location(t), '/notes');
    });

    testWidgets('a page that opens during a swipe is in place', (t) async {
      await open(t);
      await go(t, '/reminders?show=reminders');
      final finger = await t.startGesture(start);
      for (var i = 0; i < 5; i++) {
        await finger.moveBy(const Offset(-25, 0));
        await t.pump();
      }
      expect(position(t), inExclusiveRange(3.1, 3.5));
      ProviderScope.containerOf(
        t.element(find.byType(DayoraApp)),
        listen: false,
      ).read(routerProvider).go('/reminders/edit/r');
      await t.pump();
      expect(position(t), 3);
      await finger.moveBy(const Offset(-60, 0));
      await finger.up();
      await t.pumpAndSettle();
      expect((position(t), location(t)), (3, '/reminders/edit/r'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(position(t), 3);
      expect(selected(t), 'reminders');
    });

    testWidgets('a note card moves to the next page and stays', (t) async {
      await open(t);
      await go(t, '/notes');
      final card = find.text('A note');
      await t.fling(card, const Offset(-200, 0), 1200);
      await t.pumpAndSettle();
      expect(location(t), '/reminders?show=alarms');
      final note = await store.read(const NoteKey('note', 'n'));
      expect(note!['archived_at'], isNull);
    });

    testWidgets('scrolling and switches keep their own gesture', (t) async {
      await open(t);
      await t.dragFrom(start, const Offset(-30, -200));
      await t.pumpAndSettle();
      expect(location(t), '/home');
      await go(t, '/reminders?show=alarms');
      await t.drag(find.byType(DaySwitch), const Offset(-60, 0));
      await t.pumpAndSettle();
      expect(location(t), '/reminders?show=alarms');
      final alarm = await store.read(const NoteKey('schedule', 'a'));
      expect(alarm!['enabled'], isFalse);
    });

    testWidgets('is off while an editor is open', (t) async {
      await open(t);
      for (final path in ['/reminders/edit/r', '/notes/edit/n']) {
        await go(t, path);
        await t.flingFrom(const Offset(200, 300), const Offset(-200, 0), 1200);
        await t.pumpAndSettle();
        expect(location(t), path);
      }
    });

    testWidgets('the bar returns to the tab that was open', (t) async {
      await open(t);
      await go(t, '/reminders?show=alarms');
      await t.tap(find.byKey(const ValueKey('reminder-tab')));
      await t.pumpAndSettle();
      expect(location(t), '/reminders?show=reminders');
      expect(find.text('Task r'), findsOneWidget);
      expect(find.text('Task a'), findsNothing);
      await t.tap(nav('home'));
      await t.pumpAndSettle();
      await t.tap(nav('reminders'));
      await t.pumpAndSettle();
      expect(page(t), MainPage.reminders);
      expect(find.text('Task r'), findsOneWidget);
      // A request for the other tab is followed.
      await go(t, '/reminders?show=alarms');
      expect(find.text('Task a'), findsOneWidget);
    });

    testWidgets('arrives at once with reduced motion', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(t);
      await t.flingFrom(start, const Offset(-200, 0), 1200);
      await t.pump();
      expect(position(t), 1);
      await t.pumpAndSettle();
      expect(location(t), '/notes');
    });
  });

  group('reminder note', () {
    const error = 'Note cannot exceed 200 characters';
    Finder field(String label) => find.widgetWithText(TextField, label);
    Finder saveButton() => find.text('Save changes');

    testWidgets('names the limit and is not saved above it', (t) async {
      await open(t);
      await go(t, '/reminders/edit/r');
      expect(find.text(error), findsNothing);
      expect(find.textContaining('/200'), findsNothing);
      await t.enterText(field('Note (optional)'), 'x' * 201);
      await t.pumpAndSettle();
      expect(find.text(error), findsOneWidget);
      expect(find.text('201/200'), findsOneWidget);
      await t.tap(saveButton());
      await t.pumpAndSettle();
      expect(find.text('Enter a name.'), findsNothing);
      expect(find.text(error), findsOneWidget);
      expect(location(t), '/reminders/edit/r');
      expect(
        (await store.read(const NoteKey('schedule', 'r')))!['message'],
        isNull,
      );
      // 200 characters are fine. An emoji counts as one, as it looks.
      final note = '${'x' * 199}👩‍👩‍👧';
      await t.enterText(field('Note (optional)'), note);
      await t.pumpAndSettle();
      expect(find.text(error), findsNothing);
      expect(find.text('200/200'), findsOneWidget);
      await t.tap(saveButton());
      await t.pumpAndSettle();
      expect(
        (await store.read(const NoteKey('schedule', 'r')))!['message'],
        note,
      );
    });

    testWidgets('each problem with the name has its own message', (t) async {
      await open(t);
      await go(t, '/reminders/edit/r');
      for (final (name, message) in [
        ('', 'Enter a name.'),
        ('n' * (nameLimit + 1), 'Name cannot exceed 160 characters'),
      ]) {
        await t.enterText(field('Reminder name'), name);
        await t.tap(saveButton());
        await t.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
      }
      expect(find.text('Enter a name.'), findsNothing);
    });
  });

  testWidgets('every main page uses the text styles of Settings', (t) async {
    await open(t);
    TextStyle style(String text) {
      final found = find.text(text).evaluate().first;
      return t
          .renderObject<RenderParagraph>(
            find
                .descendant(
                  of: find.byElementPredicate((e) => e == found),
                  matching: find.byType(RichText),
                )
                .first,
          )
          .text
          .style!;
    }

    void same(TextStyle a, TextStyle b, String what) {
      expect(a.fontFamily, b.fontFamily, reason: what);
      expect(a.fontSize, b.fontSize, reason: what);
      expect(a.height, b.height, reason: what);
      expect(a.fontWeight, b.fontWeight, reason: what);
      expect(a.letterSpacing, b.letterSpacing, reason: what);
      expect(a.fontVariations, b.fontVariations, reason: what);
    }

    await go(t, '/settings');
    final title = style('Settings'),
        section = style('Personalization'),
        row = style('Appearance');
    expect(title.fontFamily, 'DM Sans');
    await go(t, '/home');
    same(style('Good morning'), title, 'home title');
    same(style('Pinned Notes'), section, 'home section');
    same(style('Set Alarm'), row, 'home action');
    await go(t, '/notes');
    same(style('A note'), row, 'note card');
    await go(t, '/reminders?show=alarms');
    same(style('Task a'), row, 'alarm card');
    await go(t, '/reminders?show=reminders');
    same(style('Task r'), row, 'reminder card');
    same(style('Upcoming'), section, 'reminder section');
  });
}
