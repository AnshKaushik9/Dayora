// Explicit capture run only. Fixture data, Flutter test renderer.
// DAYORA_CAPTURE_ROOT selects the evidence folder.
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

void main() {
  prepare();
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  for (final (appearance, brightness) in [
    (Appearance.system, Brightness.light),
    (Appearance.system, Brightness.dark),
    for (final a in Appearance.values)
      if (a != Appearance.system) (a, Brightness.light),
  ]) {
    final name = appearance == Appearance.system
        ? 'system-${brightness.name}'
        : appearance.name;
    testWidgets('capture $name', (t) async {
      shape(t, const Size(393, 852));
      t.platformDispatcher.platformBrightnessTestValue = brightness;
      final scope = await seeded(t);
      scope.read(appearanceProvider.notifier).select(appearance);
      final router = scope.read(routerProvider);
      for (final page in ['/settings', '/settings/profile', '/notes/trash']) {
        await visit(t, router, page);
        await snap(t, '$name${page.replaceAll('/', '-')}');
      }
      await tap(t, find.text('Delete All'));
      await snap(t, '$name-delete-all');
      await tap(t, find.text('Cancel'));
      await visit(t, router, '/notes');
      await tap(t, find.byTooltip('New note'));
      await snap(t, '$name-create');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await visit(t, router, '/notes/edit/a');
      await tap(t, find.byTooltip('Archive'));
      await snap(t, '$name-archived');
      await t.pump(const Duration(seconds: 7));
      await visit(t, router, '/notes/labels');
      await tap(t, find.text('Create new label'));
      await tap(t, find.text('Save'));
      await snap(t, '$name-label');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('capture large text', (t) async {
    shape(t, const Size(320, 640));
    t.platformDispatcher.textScaleFactorTestValue = 2;
    final router = (await seeded(t)).read(routerProvider);
    await visit(t, router, '/notes/trash');
    await snap(t, 'small-2x-trash');
    await visit(t, router, '/notes');
    await tap(t, find.byTooltip('New note'));
    await snap(t, 'small-2x-create');
    expect(t.takeException(), isNull);
  });

  testWidgets('record the plus menu, archive and Undo', (t) async {
    shape(t, const Size(393, 852));
    final router = (await seeded(t)).read(routerProvider);
    await visit(t, router, '/notes');
    var frame = 0;
    Future<void> roll(int count) async {
      for (var i = 0; i < count; i++) {
        await t.pump(const Duration(milliseconds: 40));
        final number = '${frame++}'.padLeft(3, '0');
        await writeFrame(t, 'motion/$number');
      }
    }

    Future<void> press(Finder f) async {
      await t.tap(f);
      await t.pump();
      await roll(20);
    }

    await roll(10);
    await press(find.byTooltip('New note'));
    await press(find.text('List'));
    await press(find.byTooltip('Back'));
    await press(find.text('Weekly study plan'));
    await press(find.byTooltip('Archive'));
    await roll(15);
    await press(find.text('Undo'));
    await roll(15);
    expect(t.takeException(), isNull);
  });
}
