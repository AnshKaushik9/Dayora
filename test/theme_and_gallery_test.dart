import 'dart:math';

import 'package:dayora/core/palette.dart';
import 'package:dayora/debug/gallery.dart';
import 'package:dayora/shared/content.dart';
import 'package:dayora/shared/controls.dart';
import 'package:dayora/shared/layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

Future<void> tap(WidgetTester t, String label) async {
  final f = find.text(label);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> gallery(WidgetTester t) async {
  await startWorkspace(t);
  await t.tap(find.byKey(const Key('nav-settings')));
  await t.pumpAndSettle();
  await openTestPage(t, '/gallery');
  expect(find.byType(Gallery), findsOneWidget);
}

void main() {
  testWidgets('radio stays selected when pressed again', (t) async {
    await gallery(t);
    for (var i = 0; i < 2; i++) {
      await tap(t, 'radio');
      expect(
        t.widget<Choice>(find.widgetWithText(Choice, 'radio')).selected,
        isTrue,
      );
    }
  });

  test('approved pairs and stable identifiers', () {
    expect(Palette.values.map((p) => p.primary.toARGB32()), [
      0xff4263eb,
      0xff91a7ff,
      0xffc2185b,
      0xffefff4f,
      0xff4b3fcf,
    ]);
    expect(Palette.values.map((p) => p.background.toARGB32()), [
      0xfff7f8fa,
      0xff080808,
      0xfffff5f8,
      0xff10131a,
      0xff4b3fcf,
    ]);
    expect(Palette.pink.secondary.toARGB32(), 0xffc9f2e4);
    expect(Palette.indigo.secondary.toARGB32(), 0xffffce6b);
    expect(NoteColor.values.map((n) => n.name), [
      'plain',
      'blue',
      'green',
      'yellow',
      'lavender',
      'pink',
      'peach',
      'gray',
    ]);
  });
  for (final p in Palette.values) {
    test('${p.name} contrast', () {
      void check(Color a, Color b, [double ratio = 4.5]) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        expect(
          (max(x, y) + .05) / (min(x, y) + .05),
          greaterThanOrEqualTo(ratio),
          reason: '$a on $b',
        );
      }

      for (final surface in [p.background, p.surface, p.elevated, p.selected]) {
        for (final ink in [p.ink, p.muted, p.focus, p.error]) {
          check(ink, surface);
        }
        check(p.outline, surface, 3);
      }
      check(p.onPrimary, p.primary);
      check(p.onSecondary, p.secondary);
      for (final s in Status.values) {
        check(p.status(s), p.container(p.status(s)));
      }
      for (final n in NoteColor.values) {
        check(p.ink, p.note(n));
      }
    });
  }
  testWidgets('brightness and manual overrides', (t) async {
    final d = t.platformDispatcher;
    addTearDown(d.clearPlatformBrightnessTestValue);
    d.platformBrightnessTestValue = Brightness.light;
    await gallery(t);
    Palette current() => t.element(find.byType(Gallery)).palette;
    expect(current(), Palette.light);
    d.platformBrightnessTestValue = Brightness.dark;
    await t.pumpAndSettle();
    expect(current(), Palette.dark);
    for (final a in Palette.values) {
      await tap(t, a.label);
      d.platformBrightnessTestValue = a.darkMode
          ? Brightness.light
          : Brightness.dark;
      await t.pumpAndSettle();
      expect(current(), a);
    }
  });
  for (final (w, h, window) in [
    (320, 568, Window.compact),
    (393, 852, Window.compact),
    (599, 340, Window.compact),
    (600, 960, Window.medium),
    (768, 1024, Window.medium),
    (839, 550, Window.medium),
    (840, 550, Window.expanded),
    (1200, 800, Window.expanded),
  ]) {
    testWidgets('gallery $w layout and scaling', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w.toDouble(), h.toDouble());
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await gallery(t);
      expect(find.text(window.name), findsOneWidget);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      await t.pumpAndSettle();
      for (final type in [Choice, ActionButton, SymbolButton]) {
        for (final f in find.byType(type).evaluate()) {
          final size = f.size!;
          expect(min(size.width, size.height), greaterThanOrEqualTo(48));
          expect(size.width, lessThanOrEqualTo(w));
        }
      }
      await t.ensureVisible(find.text('Small label'));
      await t.pumpAndSettle();
      expect(find.text('Small label').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('actions, password, selection and overlays', (t) async {
    await gallery(t);
    await tap(t, 'primary');
    expect(find.text('Preview only'), findsOneWidget);
    for (final label in ['Disabled', 'Loading']) {
      final b = find.byWidgetPredicate(
        (w) => w is ActionButton && w.label == label,
      );
      expect(
        t
            .widget<TextButton>(
              find.descendant(of: b, matching: find.byType(TextButton)),
            )
            .onPressed,
        isNull,
      );
    }
    await t.ensureVisible(find.byType(DayField).at(1));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Show password'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Show password'));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField).at(1)).obscureText,
      false,
    );
    await tap(t, 'chip');
    expect(
      t.widget<Choice>(find.widgetWithText(Choice, 'chip')).selected,
      true,
    );
    await tap(t, 'Open dialog');
    await tap(t, 'Confirm');
    expect(find.byType(AlertDialog), findsNothing);
    await tap(t, 'Quick create');
    for (final item in Creation.values) {
      expect(find.text(item.label), findsOneWidget);
    }
  });
}
