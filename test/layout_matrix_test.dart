import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/auth_page.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/capture.dart';
import 'support/pages.dart';

/// Every main page on every supported shape, twice the text size, all themes
/// and with the keyboard open. Fixture content only.
const capture = bool.fromEnvironment('DAYORA_CAPTURE');
void main() {
  prepare();
  for (final (name, size) in const [
    ('compact', Size(320, 568)),
    ('standard', Size(393, 852)),
    ('large', Size(480, 1040)),
    ('landscape', Size(852, 393)),
    ('tablet', Size(768, 1024)),
    ('expanded', Size(1200, 800)),
  ]) {
    testWidgets('$name pages fit at normal and double text', (t) async {
      shape(t, size);
      final router = (await seeded(t)).read(routerProvider);
      final problems = <String>[];
      for (final text in [1.0, 2.0]) {
        t.platformDispatcher.textScaleFactorTestValue = text;
        for (final page in pages) {
          await visit(t, router, page);
          final e = t.takeException();
          if (e != null) {
            problems.add('$page x$text: ${'$e'.split('\n').first}');
          }
          if (capture && (name != 'standard' || text == 2)) {
            await snap(t, 'sizes/$name-${text.toInt()}x/${slug(page)}');
          }
        }
      }
      expect(problems, isEmpty);
    });
  }

  for (final a in Appearance.values) {
    testWidgets('${a.name} pages render with named targets', (t) async {
      shape(t, const Size(393, 852));
      final handle = t.ensureSemantics();
      final scope = await seeded(t);
      scope.read(appearanceProvider.notifier).select(a);
      final router = scope.read(routerProvider);
      final problems = <String>[];
      for (final brightness in [
        Brightness.light,
        if (a == Appearance.system) Brightness.dark,
      ]) {
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        await t.pumpAndSettle();
        if (a == Appearance.system) {
          expect(
            t.element(find.byType(Scaffold).first).palette,
            brightness == Brightness.dark ? Palette.dark : Palette.light,
          );
        }
        for (final page in pages) {
          await visit(t, router, page);
          final named = await labeledTapTargetGuideline.evaluate(t);
          if (!named.passed) problems.add('$page: ${named.reason}');
          final e = t.takeException();
          if (e != null) problems.add('$page: $e');
          if (capture) {
            await snap(t, 'themes/${a.name}-${brightness.name}/${slug(page)}');
          }
        }
      }
      handle.dispose();
      expect(problems, isEmpty);
    });
  }

  // Exact token pairs. Sampled guidelines misread anti-aliased thin type.
  test('text tokens keep 4.5:1 contrast in every theme', () {
    final low = <String>[];
    for (final p in Palette.values) {
      double ratio(Color a, Color b) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        return ((x > y ? x : y) + .05) / ((x > y ? y : x) + .05);
      }

      void check(String name, Color ink, Color fill) {
        final r = ratio(Color.alphaBlend(ink, fill), fill);
        if (r < 4.5) low.add('${p.name} $name ${r.toStringAsFixed(2)}');
      }

      for (final (n, fill) in [
        ('background', p.background),
        ('surface', p.surface),
        ('sheet', p.sheet),
        ('inset', p.inset),
        ('track', p.track),
      ]) {
        check('ink/$n', p.ink, fill);
        check('body/$n', p.body, fill);
        check('muted/$n', p.muted, fill);
        check('focus/$n', p.focus, fill);
      }
      check('focus/selected', p.focus, p.selected);
      check('onAction/action', p.onAction, p.action);
      for (final tone in Tone.values) {
        final (fill, ink) = p.tone(tone);
        check('tone ${tone.name}', ink, fill);
      }
    }
    expect(low, isEmpty);
  });

  testWidgets('forms stay usable with the keyboard open', (t) async {
    shape(t, const Size(393, 852));
    final router = (await seeded(t)).read(routerProvider);
    for (final (size, inset) in const [
      (Size(393, 852), 300.0),
      (Size(320, 568), 240.0),
    ]) {
      t.view.physicalSize = size;
      for (final page in [
        '/reminders/new',
        '/reminders/alarm/new',
        '/notes/edit/a',
      ]) {
        t.view.viewInsets = FakeViewPadding.zero;
        await visit(t, router, '/home');
        await visit(t, router, page);
        // The new alarm flow opens its clock first.
        if (find.byType(TextField).evaluate().isEmpty) {
          await t.tap(find.text('More options'));
          await t.pumpAndSettle();
        }
        final field = find.byType(TextField).last;
        await t.ensureVisible(field);
        await t.pumpAndSettle();
        await t.tap(field);
        t.view.viewInsets = FakeViewPadding(bottom: inset);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: page);
        final focus = FocusManager.instance.primaryFocus!;
        expect(focus.context, isNotNull, reason: page);
        expect(focus.rect.top, greaterThanOrEqualTo(0), reason: page);
        expect(
          focus.rect.top,
          lessThan(size.height - inset),
          reason: '$page focused field is behind the keyboard',
        );
        if (capture) {
          await snap(t, 'keyboard/${size.width.toInt()}-${slug(page)}');
        }
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
      }
    }
  });

  for (final view in AuthView.values) {
    testWidgets('auth ${view.name} fits all shapes and the keyboard', (
      t,
    ) async {
      final problems = <String>[];
      for (final (size, text, inset) in const [
        (Size(320, 568), 1.0, 0.0),
        (Size(320, 568), 2.0, 0.0),
        (Size(393, 852), 1.0, 300.0),
        (Size(480, 1040), 1.0, 0.0),
        (Size(852, 393), 1.0, 0.0),
        (Size(768, 1024), 1.0, 0.0),
      ]) {
        shape(t, size, text);
        t.view.viewInsets = FakeViewPadding(bottom: inset);
        final model = SessionController(null)..email = 'sample@example.invalid';
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [sessionProvider.overrideWith((ref) => model)],
            child: RepaintBoundary(
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: dayoraTheme(Palette.light),
                home: AuthenticationPage(view),
              ),
            ),
          ),
        );
        await t.pump(const Duration(seconds: 1));
        final e = t.takeException();
        if (e != null) problems.add('$size x$text: $e');
        if (capture) {
          await loadBrand(t);
          await snap(
            t,
            'auth/${view.name}-${size.width.toInt()}-${text.toInt()}x${inset > 0 ? '-keyboard' : ''}',
          );
        }
        await t.pumpWidget(const SizedBox());
        model.dispose();
      }
      expect(problems, isEmpty);
    });
  }
}
