// Explicit capture run only. Fixture data, Flutter test renderer.
// Every main page, and each move between two of them half way.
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
const _swipes = bool.fromEnvironment('SWIPES', defaultValue: true);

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
        await snap(t, '$name-$page');
        if (!_swipes || page == 'settings') continue;
        final finger = await t.startGesture(const Offset(400, 600));
        for (var i = 0; i < 12; i++) {
          await finger.moveBy(const Offset(-20, 0));
          await t.pump();
        }
        await snap(t, '$name-$page-swipe');
        await finger.moveBy(const Offset(300, 0));
        await finger.up();
        await t.pumpAndSettle();
      }
      if (_swipes) {
        await visit(t, router, '/reminders/edit/r1');
        await t.enterText(find.byType(EditableText).at(1), 'Long note ' * 21);
        await t.pumpAndSettle();
        await snap(t, '$name-note');
      }
    });
  }
}
