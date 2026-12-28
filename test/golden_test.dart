import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, asset) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });
  testWidgets('393 x 852 seeded workspace and editor controls', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    t.view.padding = const FakeViewPadding(top: 30, bottom: 10);
    addTearDown(t.view.reset);
    final date = DateTime(2026, 12, 19, 9, 41);
    await startWorkspace(t, now: date);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    final router = scope.read(routerProvider);
    final store = scope.read(accountRuntimeProvider)!.store!;
    final engine = Schedules(store);
    Schedules.instances[store] = engine;
    Future<void> put(
      String kind,
      String id,
      Document value, [
      String parent = '',
    ]) => store.put('records', NoteKey(kind, id, parent), value);
    await put('profile', '', {'display_name': 'Ansh'});
    for (final (i, name) in ['Study', 'Personal', 'Projects'].indexed) {
      await put('label', '$i', {'label_id': '$i', 'name': name});
    }
    for (final (i, info) in [
      ('Weekly study plan', 'Revise DBMS and practice Python.', 'plain', 19, 0),
      (
        'Project ideas',
        'Local-first markdown export and custom alarm snooze intervals.',
        'blue',
        18,
        2,
      ),
      ('Daily checklist', '', 'plain', 19, -1),
      (
        'Important links',
        'Android AlarmManager docs, Material 3 typography scale, SQLite FTS5 guide.',
        'green',
        14,
        2,
      ),
      (
        'Quick thoughts',
        'Keep morning routines light and focus on one deep-work block before noon.',
        'yellow',
        12,
        -1,
      ),
      ('Personal goals', '', 'lavender', 10, -1),
    ].indexed) {
      await put('note', '$i', {
        'note_id': '$i',
        'title': info.$1,
        'body': info.$2,
        'kind': info.$2.isEmpty ? 'checklist' : 'text',
        'pinned': i < 2,
        'color_id': info.$3,
        'updated_at': DateTime(2026, 12, info.$4, 9, 38).toIso8601String(),
      });
      if (info.$5 >= 0) {
        await put('membership', '${info.$5}', {
          'label_id': '${info.$5}',
          'note_id': '$i',
          'linked': true,
        }, '$i');
      }
    }
    for (final i in [2, 5]) {
      for (final (j, line)
          in (i == 2
                  ? [
                      'Revise DBMS',
                      'Practice Python',
                      'Complete assignment',
                      'Review',
                    ]
                  : ['Read 20 pages daily', 'Evening walk 30 min', 'Journal'])
              .indexed) {
        await put('item', '$i-$j', {
          'content': line,
          'position': '$j',
          'note_id': '$i',
          'item_id': '$i-$j',
          'completed': j == 0 || i == 5 && j == 2,
        }, '$i');
      }
    }
    for (final (i, title) in [
      'Complete assignment',
      'Project review',
      'Evening reading',
      'Dentist appointment',
      'Renew transit pass',
    ].indexed) {
      await put('schedule', '$i', {
        'id': '$i',
        'title': title,
        'type': i == 3 ? 'alarm' : 'reminder',
        'enabled': true,
        'priority': ['High', 'Normal', 'Low', 'Normal', 'Normal'][i],
      });
      engine.states['$i'] = {
        'status': 'scheduled',
        'at': DateTime(
          2026,
          12,
          i == 4
              ? 21
              : i == 3
              ? 20
              : 19,
          [10, 14, 19, 9, 8][i],
          i == 0 || i == 4 ? 30 : 0,
        ).millisecondsSinceEpoch,
      };
    }
    for (int i = 0; i < 5; i++) {
      await put('occurrence', 'done$i', {
        'id': 'done$i',
        'parent': '1',
        'state': 'completed',
        'at': date.millisecondsSinceEpoch,
        'target': date.millisecondsSinceEpoch,
      }, '1');
    }
    store.changed();
    Future<void> capture(String name) async {
      if (name == 'home') {
        await loadBrand(t);
      }
      await t.pumpAndSettle();
      if (const bool.fromEnvironment('DAYORA_CAPTURE')) {
        await snap(
          t,
          const {
            'home': '22',
            'home-bottom': 'home-bottom',
            'notes': '9',
            'editor': '10',
            'appearance': '16',
          }[name]!,
        );
        return;
      }
      await expectLater(
        find.byType(DayoraApp),
        matchesGoldenFile('goldens/v4/$name.png'),
      );
    }

    final originals = [
      for (final id in ['0', '1']) await store.read(NoteKey('note', id)),
    ];
    await put('note', '0', {
      ...originals[0]!,
      'title': 'Project ideas',
      'body': 'Local-first markdown export, quiet morning digest widget, and custom snooze intervals for alarms.',
    });
    await put('label', '0', {'label_id': '0', 'name': 'Work'});
    await put('note', '1', {
      ...originals[1]!,
      'title': 'Weekly checklist',
      'kind': 'checklist',
      'body': "Back up offline vault, clear completed tasks, and outline next week's priorities before Friday.",
    });
    for (int i = 0; i < 4; i++) {
      await put('item', 'w$i', {
        'note_id': '1',
        'content': 'Task $i',
        'completed': i < 2,
      }, '1');
    }
    store.changed();
    await capture('home');
    await t.drag(
      find.byKey(const ValueKey('screen-scroll')),
      const Offset(0, -690),
    );
    await capture('home-bottom');
    for (final (i, row) in originals.indexed) {
      await put('note', '$i', row!);
    }
    await put('label', '0', {'label_id': '0', 'name': 'Study'});
    router.go('/notes');
    await capture('notes');
    await t.tap(find.byTooltip('Switch to list view'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Switch to grid view'), findsOneWidget);
    await put('note', '0', {
      ...?await store.read(const NoteKey('note', '0')),
      'body': 'Revise Chapter 3 of DBMS. Practice Python exercises. Complete the web development assignment.',
    });
    router.go('/notes/edit/0');
    await capture('editor');
    await t.tap(find.byTooltip('Unpin'));
    await t.pumpAndSettle();
    expect((await store.read(const NoteKey('note', '0')))!['pinned'], false);
    await t.enterText(find.byType(TextField).last, 'Offline edit');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(
      (await store.read(const NoteKey('note', '0')))!['body'],
      'Offline edit',
    );
    await t.tap(find.byTooltip('Create checklist copy'));
    await t.pumpAndSettle();
    await t.tap(find.text('Create copy'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Reorder item'), findsOneWidget);
    expect((await store.read(const NoteKey('note', '0')))!['kind'], 'text');
    expect(
      (await store.list('item')).where((i) => i['content'] == 'Offline edit'),
      hasLength(1),
    );
    router.go('/settings/appearance');
    await capture('appearance');
    await t.tap(find.text('System Dark'));
    await t.pumpAndSettle();
    expect(
      (await store.read(const NoteKey('preferences', '')))!['appearance'],
      'system_dark',
    );
  });
}
