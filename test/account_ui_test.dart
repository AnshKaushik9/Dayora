import 'dart:async';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/settings/settings_pages.dart';
import 'package:dayora/shared/controls.dart';
import 'package:dayora/shared/prompt.dart';
import 'package:dayora/shared/surface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

const actions = ['Switch account', 'Sign out', 'Delete account'];

Finder button(String label) => find.byWidgetPredicate(
  (w) => w is ActionButton && w.label == label,
  description: 'button $label',
);

TextButton inner(WidgetTester t, Finder of) => t.widget<TextButton>(
  find.descendant(of: of, matching: find.byType(TextButton)),
);

(Color?, Color?) colours(WidgetTester t, Finder of) {
  final style = inner(t, of).style!;
  return (
    style.backgroundColor!.resolve({}),
    style.foregroundColor!.resolve({}),
  );
}

Future<ProviderContainer> open(WidgetTester t, String path) async {
  await startWorkspace(t);
  final scope = ProviderScope.containerOf(
    t.element(find.byType(DayoraApp)),
    listen: false,
  );
  scope.read(routerProvider).go(path);
  await t.pumpAndSettle();
  return scope;
}

void main() {
  test('the account red is readable in every theme and changes no other', () {
    for (final p in Palette.values) {
      for (final (ink, fill) in [
        (p.accountRed, p.accountTint),
        (p.accountRed, p.surface),
        (p.accountRed, p.elevated),
        // While it is held down.
        (
          p.accountRed,
          Color.alphaBlend(p.accountRed.withValues(alpha: .12), p.accountTint),
        ),
        (p.onAccountFill, p.accountFill),
      ]) {
        expect(
          contrastRatio(ink, fill),
          greaterThanOrEqualTo(4.5),
          reason: '${p.label}: $ink on $fill',
        );
      }
      final red = HSLColor.fromColor(p.accountRed), solid = p.accountFill;
      expect(red.hue < 12 || red.hue > 350, isTrue, reason: p.label);
      final hue = HSLColor.fromColor(solid).hue;
      expect(hue < 12 || hue > 350, isTrue, reason: p.label);
      // The general error role is as before.
      expect(
        p.error,
        p.darkMode ? const Color(0xffffcecc) : const Color(0xffba1a1a),
      );
    }
  });

  testWidgets('the three account actions look alike in all five themes', (
    t,
  ) async {
    final scope = await open(t, '/settings/profile');
    // Without Google in the build and the account, there is no row for it.
    expect(find.text('Active sessions'), findsOneWidget);
    expect(find.textContaining('Google'), findsNothing);
    for (final look in Appearance.values.skip(1)) {
      scope.read(appearanceProvider.notifier).select(look);
      await t.pumpAndSettle();
      final p = look.palette!;
      for (final label in actions) {
        expect(colours(t, button(label)), (
          p.accountTint,
          p.accountRed,
        ), reason: '$label in ${p.label}');
        final icon = t.widget<Icon>(
          find.descendant(of: button(label), matching: find.byType(Icon)),
        );
        // Icon and label share the ink of the button.
        expect(icon.color, isNull);
      }
      final widths = {for (final label in actions) t.getSize(button(label))};
      expect(widths, hasLength(1));
    }
  });

  testWidgets('account dialogs share one shape and the account red', (t) async {
    final scope = await open(t, '/settings/profile');
    final runtime = scope.read(accountRuntimeProvider)!;
    // Deleting is only offered with a connection.
    runtime.session.access = const AccountAccess(testOwner);
    final shapes = <Object>{};
    for (final (label, confirm) in [
      ('Switch account', 'Switch account'),
      ('Sign out', 'Sign out'),
      ('Delete account', null),
    ]) {
      await t.ensureVisible(button(label));
      await t.pumpAndSettle();
      await t.tap(button(label));
      // A second tap in the same moment opens nothing more.
      await t.tap(button(label), warnIfMissed: false);
      await t.pumpAndSettle();
      final dialog = find.byType(DayDialog);
      expect(dialog, findsOneWidget, reason: label);
      final all = t
          .widgetList<ActionButton>(
            find.descendant(of: dialog, matching: find.byType(ActionButton)),
          )
          .toList();
      final last = all.last;
      expect(last.kind, ActionKind.accountConfirm, reason: label);
      if (confirm != null) expect(last.label, confirm);
      final cancel = find.descendant(of: dialog, matching: find.text('Cancel'));
      expect(cancel, findsOneWidget);
      final frame = t.getRect(
        find.descendant(of: dialog, matching: find.byType(Material)).first,
      );
      final yes = t.getRect(button(last.label).last);
      shapes.add((
        frame.width,
        frame.right - yes.right,
        frame.bottom - yes.bottom,
        yes.height,
      ));
      await t.tap(cancel);
      await t.pumpAndSettle();
      expect(dialog, findsNothing);
      // Nothing happened without a confirmation.
      expect(runtime.session.signedIn, isTrue);
      expect(runtime.store, isNotNull);
    }
    expect(shapes, hasLength(1));
  });

  testWidgets('moving alarms to this device uses the colour of the theme', (
    t,
  ) async {
    final scope = await open(t, '/home');
    final store = scope.read(accountRuntimeProvider)!.store!;
    Schedules.instances[store] = Schedules(store)
      ..info = {'device': 'local', 'maximum': 10, 'volume': 2, 'zone': 'UTC'};
    await store.put('records', const NoteKey('device', 'local'), {
      'id': 'local',
      'active': true,
    });
    scope.read(routerProvider).go('/settings/devices');
    await t.pumpAndSettle();
    final ask = button('Make primary alarm device');
    await t.ensureVisible(ask);
    await t.pumpAndSettle();
    await t.tap(ask);
    await t.pumpAndSettle();
    expect(
      find.text(
        'This device will ring your alarms. The previous device may keep ringing until it synchronizes, for example while it’s offline.',
      ),
      findsOneWidget,
    );
    final p = t.element(find.byType(DayDialog)).palette;
    expect(colours(t, button('Confirm transfer')).$1, p.action);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
  });

  testWidgets('exporting is shown as something that leaves the app', (t) async {
    await open(t, '/settings');
    expect(find.byIcon(Icons.upload_outlined), findsOneWidget);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    scope.read(routerProvider).go('/settings/profile');
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AccountSettings).last,
        matching: find.byIcon(Icons.upload_outlined),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.download_outlined), findsNothing);
    expect(find.byIcon(Icons.file_download_outlined), findsNothing);
  });

  Widget host(Widget child, {Palette palette = Palette.light, bool? still}) =>
      MaterialApp(
        theme: dayoraTheme(palette),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: still ?? false),
            child: Scaffold(
              body: ListView(children: [child, const SizedBox(height: 2000)]),
            ),
          ),
        ),
      );

  Color? drawn(WidgetTester t, Finder of) => t
      .widget<Material>(
        find.descendant(of: of, matching: find.byType(Material)).first,
      )
      .color;

  for (final kind in ActionKind.values) {
    testWidgets('$kind answers a finger in the next frame', (t) async {
      var taps = 0;
      await t.pumpWidget(host(ActionButton('Go', () => taps++, kind: kind)));
      final of = button('Go');
      final (rest, _) = colours(t, of);
      final finger = await t.startGesture(t.getCenter(of));
      await t.pump(const Duration(milliseconds: 16));
      expect(colours(t, of).$1, isNot(rest));
      // On the glass within the 100 ms of the brief, without a jump in size.
      final size = t.getSize(of);
      await t.pump(const Duration(milliseconds: 80));
      expect(drawn(t, of), colours(t, of).$1);
      await finger.up();
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(colours(t, of).$1, rest);
      expect(t.getSize(of), size);
      expect(taps, 1);
    });
  }

  testWidgets('a scroll that starts on a button ends its press', (t) async {
    var taps = 0;
    await t.pumpWidget(host(ActionButton('Go', () => taps++)));
    final (rest, _) = colours(t, button('Go'));
    final finger = await t.startGesture(t.getCenter(button('Go')));
    await t.pump(const Duration(milliseconds: 16));
    await finger.moveBy(const Offset(0, -40));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(colours(t, button('Go')).$1, rest);
    await finger.up();
    await t.pumpAndSettle();
    expect(taps, 0);
  });

  testWidgets('progress keeps the size and the colours of a button', (t) async {
    for (final hero in [false, true]) {
      await t.pumpWidget(host(ActionButton('Go on', () {}, hero: hero)));
      final (size, look) = (
        t.getSize(button('Go on')),
        colours(t, button('Go on')),
      );
      var taps = 0;
      await t.pumpWidget(
        host(ActionButton('Go on', () => taps++, hero: hero, loading: true)),
      );
      await t.pump();
      expect(t.getSize(button('Go on')), size);
      expect(colours(t, button('Go on')).$1, look.$1);
      expect(find.bySemanticsLabel('Go on. Loading…'), findsOneWidget);
      await t.tap(button('Go on'), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 100));
      expect(taps, 0);
    }
    // With reduced motion the ring stands still.
    await t.pumpWidget(
      host(ActionButton('Go on', () {}, loading: true), still: true),
    );
    await t.pumpAndSettle();
    expect(
      t
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNotNull,
    );
  });

  testWidgets('a disabled button does not answer', (t) async {
    await t.pumpWidget(host(const ActionButton('Go', null)));
    final before = colours(t, button('Go'));
    final finger = await t.startGesture(t.getCenter(button('Go')));
    await t.pump(const Duration(milliseconds: 16));
    expect(colours(t, button('Go')), before);
    await finger.up();
    await t.pumpAndSettle();
  });

  testWidgets('a row answers a finger in the next frame', (t) async {
    var taps = 0;
    await t.pumpWidget(host(RowTile(title: 'Row', onTap: () => taps++)));
    List<Color?> fills() => [
      for (final e
          in find
              .descendant(
                of: find.byType(RowTile),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is ColoredBox ||
                      w is DecoratedBox ||
                      w is AnimatedContainer,
                ),
              )
              .evaluate())
        switch (e.widget) {
          final ColoredBox box => box.color,
          DecoratedBox(decoration: final BoxDecoration d) => d.color,
          AnimatedContainer(decoration: final BoxDecoration d) => d.color,
          _ => null,
        },
    ];
    final rest = '${fills()}';
    final finger = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump(const Duration(milliseconds: 16));
    expect('${fills()}', isNot(rest));
    await finger.up();
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect('${fills()}', rest);
    expect(taps, 1);
  });

  testWidgets('a dialog fits a small screen with large text', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 480);
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        theme: dayoraTheme(Palette.dark),
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      confirmAction(
        context,
        'Switch account?',
        'Sign out of this account and continue with another one.\n\n'
            '12 changes haven’t synced yet. They stay on this device and sync when you sign in to this account again.',
        'Switch account',
        kind: ActionKind.accountConfirm,
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.ensureVisible(button('Switch account'));
    await t.pumpAndSettle();
    await t.tap(button('Switch account'));
    await t.pumpAndSettle();
    expect(find.byType(DayDialog), findsNothing);
  });
}
