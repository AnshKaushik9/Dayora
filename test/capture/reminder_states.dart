// Explicit capture run only. Fixture data, Flutter test renderer.
// Every state of a reminder: page, editor and missed list.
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
      for (final (i, (title, day, repeat, on, muted, state)) in const [
        ('Pay rent', -2, 'ONCE', true, false, 'delivered'),
        ('Drink water', 0, 'DAILY', true, true, null),
        ('Submit report', 0, 'DAILY', true, false, 'completed'),
        ('Weekly review', 1, 'WEEKLY', true, false, null),
        ('Gym', 0, 'DAILY', false, false, null),
        ('Renew passport', -1, 'ONCE', true, false, 'completed'),
      ].indexed) {
        final now = DateTime(2026, 12, 19, 9);
        final due = DateTime(2026, 12, 19 + day, 8 + i);
        final at = due.millisecondsSinceEpoch;
        await store.put('records', NoteKey('schedule', 'x$i'), {
          'id': 'x$i',
          'title': title,
          'type': 'reminder',
          'enabled': on,
          'muted': muted,
          'repeat': repeat,
          'days': <int>[],
          'zone': 'UTC',
          'anchor': due.toIso8601String().substring(0, 16),
          'priority': 'Normal',
        });
        engine.due['x$i'] = [
          {'occurrence': 'o$i', 'at': at, 'counts': true},
        ];
        if (state == null) continue;
        await store.put('records', NoteKey('occurrence', 'o$i', 'x$i'), {
          'id': 'o$i',
          'parent': 'x$i',
          'state': state,
          // Finished ones were completed today.
          'at': state == 'completed' ? now.millisecondsSinceEpoch : at,
          'target': at,
        });
      }
      engine.states.remove('r1');
      store.changed();
      final name = text == 1 ? look.name : 'large';
      await visit(t, router, '/home');
      await loadBrand(t);
      await visit(t, router, '/reminders?show=reminders');
      await snap(t, '$name-1');
      await t.drag(
        find.byKey(const ValueKey('screen-scroll')).last,
        const Offset(0, -700),
      );
      await t.pumpAndSettle();
      await snap(t, '$name-2');
      await visit(t, router, '/reminders/activity?show=missed');
      await snap(t, '$name-3');
      await visit(t, router, '/reminders/edit/x3');
      await snap(t, '$name-4');
      await visit(t, router, '/reminders/edit/x2');
      await snap(t, '$name-5');
      await visit(t, router, '/reminders/edit/x1');
      await snap(t, '$name-7');
      await visit(t, router, '/home');
      await snap(t, '$name-6');
    });
  }
}
