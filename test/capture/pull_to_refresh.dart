// Explicit capture run only. Fixture data, Flutter test renderer.
// Every main page while it is pulled down, and during the refresh.
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

const _pages = [
  ('home', '/home'),
  ('notes', '/notes'),
  ('alarms', '/reminders?show=alarms'),
  ('reminders', '/reminders?show=reminders'),
  ('settings', '/settings'),
];

void main() {
  prepare();
  for (final (look, text) in [
    for (final look in Appearance.values.skip(1)) (look, 1.0),
    (Appearance.light, 2.0),
  ]) {
    testWidgets('capture ${look.name} at $text', (t) async {
      shape(t, const Size(452, 985), text);
      final scope = await seeded(t);
      scope.read(appearanceProvider.notifier).select(look);
      final router = scope.read(routerProvider);
      final name = text == 1 ? look.name : 'large';
      await visit(t, router, '/home');
      await loadBrand(t);
      for (final (page, path) in _pages) {
        await visit(t, router, path);
        final finger = await t.startGesture(const Offset(226, 500));
        Future<void> move(double by) async {
          for (var i = 0; i < 10; i++) {
            await finger.moveBy(Offset(0, by / 10));
            await t.pump(const Duration(milliseconds: 16));
          }
        }

        if (page == 'home') {
          for (final (step, by) in [(1, 60.0), (2, 50.0), (3, 90.0)]) {
            await move(by);
            await snap(t, '$name-$page-$step');
          }
        } else {
          await move(200);
        }
        await finger.up();
        await snap(t, '$name-$page-refresh');
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
      }
    });
  }
}
