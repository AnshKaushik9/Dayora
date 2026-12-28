// Explicit capture run only. Fixture data, Flutter test renderer.
// DAYORA_CAPTURE_ROOT selects the evidence folder.
import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/notes/notes_pages.dart';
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

  for (final mode in Brightness.values) {
    testWidgets('capture ${mode.name}', (t) async {
      shape(t, const Size(393, 852));
      t.platformDispatcher.platformBrightnessTestValue = mode;
      final scope = await seeded(t);
      final store = scope.read(accountRuntimeProvider)!.store!;
      for (final (title, body, color) in const [
        (
          'Trip packing',
          'Passport, charger, rain jacket and the blue bag.',
          'green',
        ),
        ('', 'Call the bank before noon.', 'yellow'),
        (
          'Books',
          'Deep Work\nThe Pragmatic Programmer\nDune\nThinking in Systems',
          'plain',
        ),
        ('Gift ideas', 'Plants', 'pink'),
      ]) {
        await createNote(store, title: title, body: body, color: color);
      }
      await saveLabel(store, 'Work');
      final router = scope.read(routerProvider);
      Future<void> shot(String name) => snap(t, '${mode.name}-$name');
      await visit(t, router, '/notes');
      await shot('01-notes');
      await tap(t, find.byTooltip('Sort notes'));
      await shot('02-sort');
      await t.tapAt(const Offset(20, 700));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Open menu'));
      await shot('03-drawer');
      await tap(t, find.text('Personal').last);
      await shot('04-label');
      await visit(t, router, '/notes?label=');
      await t.longPress(find.text('Books'));
      await t.pumpAndSettle();
      await tap(t, find.text('Trip packing'));
      await shot('05-selection');
      await tap(t, find.byTooltip('More options'));
      await shot('06-selection-menu');
      await t.tapAt(const Offset(20, 700));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Note colour'));
      await shot('07-colour');
      await t.tapAt(const Offset(20, 60));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Label'));
      await shot('08-label-notes');
      await t.tapAt(const Offset(20, 60));
      await t.pumpAndSettle();
      await t.drag(find.text('Books'), const Offset(350, 0));
      await t.pumpAndSettle();
      await shot('09-swiped');
      await t.tap(find.text('Trip packing'));
      await t.pump();
      for (final i in [1, 2, 3]) {
        await t.pump(const Duration(milliseconds: 60));
        await writeFrame(t, 'actual/${mode.name}-10-open-$i');
      }
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Back'));
      await t.pump();
      for (final i in [1, 2, 3, 4]) {
        await t.pump(const Duration(milliseconds: 40));
        await writeFrame(t, 'actual/${mode.name}-11-close-$i');
      }
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Switch to list view'));
      await shot('12-list');
      await visit(t, router, '/notes/labels');
      await tap(t, find.byTooltip('Rename label').first);
      await shot('13-edit-labels');
      await visit(t, router, '/notes/archive');
      await shot('14-archive');
      await visit(t, router, '/notes/trash');
      await shot('15-deleted');
    });
  }
}
