// Explicit capture run only. Draws the pictures of the README with made-up
// content: flutter test test/capture/readme.dart
import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

void main() {
  prepare();
  testWidgets('pictures for the README', (t) async {
    shape(t, const Size(786, 1704));
    t.view
      ..devicePixelRatio = 2
      ..padding = const FakeViewPadding(top: 60, bottom: 48)
      ..viewPadding = const FakeViewPadding(top: 60, bottom: 48);
    final scope = await seeded(t);
    final theme = scope.read(appearanceProvider.notifier);
    final store = scope.read(accountRuntimeProvider)!.store!;
    final engine = Schedules.instances[store]!;
    final router = scope.read(routerProvider);
    for (final (title, body, color) in const [
      (
        'Trip packing',
        'Passport, charger, rain jacket and the blue bag.',
        'green',
      ),
      ('', 'Call the bank before noon.', 'yellow'),
      ('Books', 'Deep Work\nDune\nThinking in Systems', 'plain'),
      ('Gift ideas', 'Plants, a good pen', 'pink'),
    ]) {
      await createNote(store, title: title, body: body, color: color);
    }
    for (final (i, title) in ['Drink water', 'Submit report'].indexed) {
      final due = DateTime(2026, 12, 19, 8 + 9 * i).millisecondsSinceEpoch;
      await store.put('records', NoteKey('schedule', 'x$i'), {
        'id': 'x$i',
        'title': title,
        'type': 'reminder',
        'enabled': true,
        'repeat': 'DAILY',
        'days': <int>[],
        'priority': ['Normal', 'High'][i],
      });
      await store.put('records', NoteKey('occurrence', 'o$i', 'x$i'), {
        'id': 'o$i',
        'parent': 'x$i',
        'state': i == 0 ? 'completed' : 'scheduled',
        'at': due,
        'target': due,
      });
    }
    engine.states.remove('r1');
    engine.info = {...engine.info, 'volume': 8};
    Future<void> change(String kind, String id, Document values) async {
      final key = NoteKey(kind, id);
      await store.put('records', key, {...?await store.read(key), ...values});
    }

    await change('profile', '', {'display_name': 'Sam'});
    await change('schedule', 'r0', {'message': 'Shoes are by the door.'});
    await change('schedule', 'r1', {'title': 'Study plan', 'message': ''});
    for (final (i, text) in [
      'Water the plants',
      'Reply to Mia',
      'Buy fruit',
    ].indexed) {
      await store.put('records', NoteKey('item', 'n$i', 'a'), {
        'note_id': 'a',
        'item_id': 'n$i',
        'content': text,
        'position': '${i + 2}',
        'completed': false,
      });
    }
    store.changed();

    Future<void> shot(Appearance look, String page, String name) async {
      theme.select(look);
      await visit(t, router, page);
      if (page == '/home') await loadBrand(t);
      await snap(t, 'readme/$name');
    }

    await shot(Appearance.light, '/home', 'home');
    await shot(Appearance.light, '/notes', 'notes');
    await shot(Appearance.light, '/notes/edit/a', 'checklist');
    await shot(Appearance.light, '/reminders?show=alarms', 'alarms');
    await shot(Appearance.dark, '/home', 'home-dark');
    await shot(Appearance.indigo, '/notes', 'notes-indigo');
  });
}
