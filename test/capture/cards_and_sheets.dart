// Explicit capture run only. Fixture data, Flutter test renderer.
// DAYORA_CAPTURE_ROOT selects the evidence folder.
import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

void main() {
  prepare();
  for (final (i, look) in Appearance.values.indexed) {
    testWidgets('capture ${look.name}', (t) async {
      shape(t, const Size(452, 985));
      final scope = await seeded(t);
      scope.read(appearanceProvider.notifier).select(look);
      final store = scope.read(accountRuntimeProvider)!.store!;
      for (final (n, color) in NoteColor.values.indexed) {
        await createNote(
          store,
          title: '${color.name} note',
          body: List.filled(
            n % 4 + 1,
            'Passport, charger and jacket.',
          ).join(' '),
          color: color.name,
        );
      }
      for (final (id, title, days) in const [
        ('r8', 'Alarm', [1, 2, 3, 4, 5, 6, 7]),
        ('r9', 'Alarm', [6, 7]),
      ]) {
        final base = await store.read(const NoteKey('schedule', 'r0'));
        await store.put('records', NoteKey('schedule', id), {
          ...base!,
          'id': id,
          'title': title,
          'message': '',
          'days': days,
          'enabled': id == 'r8',
        });
      }
      store.changed();
      final router = scope.read(routerProvider);
      for (final page in [
        '/notes',
        '/notes/edit/b',
        '/reminders?show=alarms',
        '/reminders?show=reminders',
        '/reminders/edit/r8',
        '/settings',
        '/home',
      ]) {
        await visit(t, router, page);
        await snap(t, '$i-${look.name}${page.replaceAll(RegExp(r'\W+'), '-')}');
      }
    });
  }
}
