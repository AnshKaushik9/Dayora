import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/destinations.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/app/shell.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/shared/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

Finder nav(String name) => find.byKey(ValueKey('nav-$name'));
ProviderContainer scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(DayoraApp)), listen: false);
String path(WidgetTester t) =>
    scope(t).read(routerProvider).routerDelegate.currentConfiguration.uri.path;
Future<void> start(WidgetTester t) async {
  await startWorkspace(t);
}

Future<void> hit(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void viewport(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
}

void main() {
  testWidgets('secondary header wraps alongside Back and returns to library', (
    t,
  ) async {
    viewport(t, const Size(320, 568));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await start(t);
    await hit(t, nav('reminders'));
    await hit(t, find.byKey(const ValueKey('reminder-tab')));
    await hit(t, find.text('Create a Reminder'));
    final icon = find.bySemanticsLabel('Back');
    final title = find.text('New reminder');
    expect(t.getCenter(icon).dy, closeTo(t.getCenter(title).dy, 1));
    expect(t.getRect(icon).right, lessThanOrEqualTo(t.getRect(title).left));
    await hit(t, icon);
    expect(path(t), '/reminders');
  });
  testWidgets('Back closes quick create before gallery', (t) async {
    await start(t);
    await hit(t, nav('settings'));
    await openTestPage(t, '/gallery');
    await hit(t, find.text('Quick create'));
    expect(find.text('New checklist'), findsOneWidget);
    await back(t);
    expect(find.text('New checklist'), findsNothing);
    expect(find.text('Component gallery'), findsOneWidget);
  });

  testWidgets('compact scroll and insets survive a branch change', (t) async {
    viewport(t, const Size(320, 240));
    t.view.padding = const FakeViewPadding(top: 22, bottom: 16);
    addTearDown(t.view.resetPadding);
    await start(t);
    await hit(t, nav('notes'));
    final list = find.descendant(
      of: find.byKey(const ValueKey('screen-scroll')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    final state = t.state<ScrollableState>(list);
    expect(state.position.maxScrollExtent, greaterThan(0));
    state.position.jumpTo(25);
    await t.pumpAndSettle();
    final before = state.position.pixels;
    expect(t.getBottomLeft(nav('notes')).dy, lessThanOrEqualTo(224));
    await hit(t, nav('settings'));
    await hit(t, nav('notes'));
    expect(t.state<ScrollableState>(list), same(state));
    expect(state.position.pixels, before);
  });
  testWidgets('standalone debug gallery Back recovers settings', (t) async {
    await start(t);
    scope(t).read(routerProvider).go('/gallery');
    await t.pumpAndSettle();
    await hit(t, find.bySemanticsLabel('Back'));
    expect(path(t), '/settings');
  });

  testWidgets('branch histories, reselect and Android Back', (t) async {
    await start(t);
    expect(path(t), '/home');
    await hit(t, nav('settings'));
    await hit(t, find.text('Alarm preferences'));
    for (final name in ['settings', 'reminders', 'notes', 'home', 'settings']) {
      await hit(t, nav(name));
      expect(t.widget<Semantics>(nav(name)).properties.selected, true);
      expect(path(t), name == 'settings' ? '/settings/preferences' : '/$name');
    }
    await back(t);
    expect(path(t), '/settings');
    await back(t);
    expect(path(t), '/home');
    expect(scope(t).read(routerProvider).canPop(), false);
  });
  testWidgets('Archive hides navigation and Back restores Notes', (t) async {
    await start(t);
    await hit(t, nav('notes'));
    await hit(t, find.byTooltip('Open menu'));
    await hit(t, find.text('Archive'));
    expect(path(t), '/notes/archive');
    expect(find.byType(BranchNavigation), findsNothing);
    await back(t);
    expect(path(t), '/notes');
    expect(nav('notes'), findsOneWidget);
  });
  for (final (branch, label, child) in [
    ('notes', 'New note', 'edit/'),
    ('reminders', 'Create a Reminder', 'new'),
    ('settings', 'Appearance', 'appearance'),
  ]) {
    testWidgets('$branch secondary hides navigation and restores parent', (
      t,
    ) async {
      await start(t);
      await hit(t, nav(branch));
      if (branch == 'reminders') {
        await hit(t, find.byKey(const ValueKey('reminder-tab')));
      }
      await hit(
        t,
        label == 'New note' ? find.byTooltip(label) : find.text(label),
      );
      if (label == 'New note') await hit(t, find.text('Text'));
      expect(
        path(t),
        child == 'edit/' ? startsWith('/$branch/$child') : '/$branch/$child',
      );
      expect(find.byType(BranchNavigation), findsNothing);
      await back(t);
      expect(path(t), '/$branch');
      expect(nav(branch), findsOneWidget);
      await hit(t, nav(branch));
      await back(t);
      expect(path(t), '/home');
    });
  }
  testWidgets('gallery modal, theme and unknown path recovery', (t) async {
    await start(t);
    final router = scope(t).read(routerProvider);
    await hit(t, nav('settings'));
    await openTestPage(t, '/gallery');
    expect(find.byType(BranchNavigation), findsNothing);
    await hit(t, find.text('System Dark'));
    await hit(t, find.text('Open dialog'));
    await back(t);
    expect(find.text('Component gallery'), findsOneWidget);
    await back(t);
    expect(path(t), '/settings');
    expect(t.element(nav('settings')).palette, Palette.dark);
    router.go('/does-not-exist');
    await t.pumpAndSettle();
    await hit(t, find.text('Return home'));
    expect(path(t), '/home');
  });
  testWidgets(
    'nested state and router survive resizing and appearance changes',
    (t) async {
      viewport(t, const Size(393, 852));
      await start(t);
      final container = scope(t);
      final router = container.read(routerProvider);
      await hit(t, nav('settings'));
      await hit(t, find.text('Alarm preferences'));
      for (final a in Appearance.values.skip(1)) {
        container.read(appearanceProvider.notifier).select(a);
        for (final width in [599, 600, 839, 840, 320]) {
          t.view.physicalSize = Size(width.toDouble(), 550);
          await t.pumpAndSettle();
          expect(container.read(routerProvider), same(router));
          expect(path(t), '/settings/preferences');
          expect(t.element(nav('settings')).palette, a.palette);
          expect(find.text('Alarm preferences'), findsOneWidget);
          expect(
            t.widget<Semantics>(nav('settings')).properties.selected,
            true,
          );
          expect(t.widget<Semantics>(nav('home')).properties.selected, false);
        }
      }
    },
  );
  for (final (w, h) in [
    (320, 568),
    (393, 852),
    (599, 340),
    (600, 960),
    (768, 1024),
    (839, 550),
    (840, 550),
    (1200, 800),
  ]) {
    testWidgets('navigation $w accessible and scales', (t) async {
      viewport(t, Size(w.toDouble(), h.toDouble()));
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await start(t);
      for (final scale in [1.0, 2.0]) {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        await t.pumpAndSettle();
        final shell = t.widget<BranchNavigation>(find.byType(BranchNavigation));
        expect(
          shell.window,
          w < 600
              ? Window.compact
              : w < 840
              ? Window.medium
              : Window.expanded,
        );
        for (final d in Destination.values) {
          final f = nav(d.name);
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          expect(f.hitTestable(), findsOneWidget);
          expect(t.getSize(f).shortestSide, greaterThanOrEqualTo(48));
          expect(t.widget<Semantics>(f).properties.label, d.label);
          expect(
            find.descendant(
              of: f,
              matching: find.byIcon(
                t.widget<Semantics>(f).properties.selected == true
                    ? d.selectedIcon
                    : d.icon,
              ),
            ),
            findsOneWidget,
          );
        }
        expect(t.takeException(), isNull);
      }
    });
  }
}
