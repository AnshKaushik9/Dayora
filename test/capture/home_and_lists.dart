// Explicit capture run only. Fixture data, Flutter test renderer.
// Home, reminder activity, reminders, a new list and Settings in every theme.
import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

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
      final store = scope.read(accountRuntimeProvider)!.store!;
      final router = scope.read(routerProvider);
      final engine = Schedules.instances[store]!;
      for (final (i, title) in [
        'Drink water',
        'Submit report',
        'Call home',
      ].indexed) {
        final due = DateTime(2026, 12, 19, 8 + 5 * i).millisecondsSinceEpoch;
        await store.put('records', NoteKey('schedule', 'x$i'), {
          'id': 'x$i',
          'title': title,
          'type': 'reminder',
          'enabled': true,
          'repeat': 'DAILY',
          'days': <int>[],
          'priority': ['Normal', 'High', 'Low'][i],
        });
        await store.put('records', NoteKey('occurrence', 'o$i', 'x$i'), {
          'id': 'o$i',
          'parent': 'x$i',
          'state': i == 2 ? 'scheduled' : 'completed',
          'at': due,
          'target': due,
        });
      }
      engine.states.remove('r1');
      store.changed();
      final name = text == 1 ? look.name : 'large';
      await visit(t, router, '/home');
      await loadBrand(t);
      await snap(t, '$name-home');
      await t.drag(
        find.byKey(const ValueKey('screen-scroll')).first,
        const Offset(0, -380),
      );
      await t.pumpAndSettle();
      await snap(t, '$name-home-list');
      await visit(t, router, '/home/activity?show=completed');
      await snap(t, '$name-activity');
      await visit(t, router, '/reminders?show=reminders');
      await snap(t, '$name-reminders');
      await visit(
        t,
        router,
        '/notes/edit/33333333-3333-4333-8333-333333333333?new=checklist',
      );
      await snap(t, '$name-list');
      await visit(t, router, '/settings');
      await snap(t, '$name-settings');
    });
  }
}
