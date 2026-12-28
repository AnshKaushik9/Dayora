import 'dart:convert';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'account_fixture.dart';

/// The time of the made-up content.
final now = DateTime(2026, 12, 19, 6, 25);
const pages = [
  '/home',
  '/notes',
  '/notes/edit/a',
  '/notes/labels',
  '/notes/archive',
  '/notes/trash',
  '/notes/conflicts',
  '/reminders',
  '/reminders?show=reminders',
  '/reminders/activity',
  '/reminders/new',
  '/reminders/alarm/new',
  '/reminders/edit/r0',
  '/settings',
  '/settings/appearance',
  '/settings/preferences',
  '/settings/permissions',
  '/settings/devices',
  '/settings/sync',
  '/settings/profile',
  '/settings/about',
];

String slug(String path) => path.substring(1).replaceAll(RegExp('[/?=]'), '-');

Future<ProviderContainer> seeded(WidgetTester t) async {
  await startWorkspace(t, now: now);
  final scope = ProviderScope.containerOf(
    t.element(find.byType(DayoraApp)),
    listen: false,
  );
  final store = scope.read(accountRuntimeProvider)!.store!;
  final engine = Schedules(store)..primary = true;
  engine.info = {
    'device': 'local',
    'maximum': 10,
    'volume': 2,
    'zone': 'UTC',
    'exact': true,
    'standard': true,
    'alarm': true,
    'full': true,
  };
  Schedules.instances[store] = engine;
  Future<void> put(String k, String id, Document row, [String parent = '']) =>
      store.put('records', NoteKey(k, id, parent), row);
  await put('profile', '', {'display_name': 'Sample Account'});
  await put('device', 'local', {'id': 'local', 'active': true});
  await put('label', '1', {'label_id': '1', 'name': 'Personal'});
  for (final (i, id) in ['a', 'b', 'c', 'd'].indexed) {
    await put('note', id, {
      'note_id': id,
      'kind': i == 0 ? 'checklist' : 'text',
      'title': [
        'Daily checklist',
        'Weekly study plan',
        'Old goals',
        'Draft',
      ][i],
      'body': 'Revise the database chapter and practise ten questions.',
      'pinned': i == 1,
      'color_id': i == 1 ? 'blue' : 'plain',
      'updated_at': now.toIso8601String(),
      if (i == 2) 'archived_at': now.toIso8601String(),
      if (i == 3) 'trashed_at': now.toIso8601String(),
      if (i == 3)
        'purge_after': now.add(const Duration(days: 29)).toIso8601String(),
    });
    await put('membership', '1', {
      'note_id': id,
      'label_id': '1',
      'linked': true,
    }, id);
  }
  for (final (i, text) in ['Revise DBMS', 'Practice Python'].indexed) {
    await put('item', '$i', {
      'note_id': 'a',
      'item_id': '$i',
      'content': text,
      'position': '$i',
      'completed': i == 0,
    }, 'a');
  }
  for (final (i, name) in ['Morning workout', 'Study DBMS'].indexed) {
    final at = DateTime(2026, 12, 19, i == 0 ? 6 : 19, 30);
    await put('schedule', 'r$i', {
      'id': 'r$i',
      'title': name,
      'type': i == 0 ? 'alarm' : 'reminder',
      'enabled': true,
      'anchor': at.toIso8601String().substring(0, 16),
      'days': i == 0 ? [1, 3, 5] : <int>[],
      'repeat': i == 0 ? 'CUSTOM' : 'DAILY',
      'message': 'Complete Chapter 3 and solve SQL joins.',
      'priority': 'High',
      'zone': 'UTC',
      'vibrate': true,
      'snooze': 5,
      'stop': 0,
      'tone': 'alarm',
      'muted': false,
    });
    engine.states['r$i'] = {
      'status': 'scheduled',
      'at': at.millisecondsSinceEpoch,
      'occurrence': 's$i',
    };
  }
  for (final i in [0, 1]) {
    await put('occurrence', 'e$i', {
      'id': 'e$i',
      'parent': 'r1',
      'state': i == 0 ? 'missed' : 'completed',
      'at': now.millisecondsSinceEpoch,
      'target': now.millisecondsSinceEpoch,
    }, 'r1');
  }
  store.changed();
  await t.pumpAndSettle();
  return scope;
}

/// A new alarm opens its clock dialog above the route.
Future<void> visit(WidgetTester t, GoRouter router, String page) async {
  while (find.byType(Dialog).evaluate().isNotEmpty) {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }
  router.go(page);
  await t.pumpAndSettle();
}

void shape(WidgetTester t, Size size, [double text = 1]) {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = size
    ..padding = const FakeViewPadding(top: 30, bottom: 24)
    ..viewPadding = const FakeViewPadding(top: 30, bottom: 24);
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
}

void prepare() {
  setUpAll(() async {
    for (final (family, asset) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });
  setUp(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('dayora/private_storage'),
      (_) async => {
        'notifications': false,
        'exact': false,
        'fullscreen': false,
      },
    );
    m.setMockMethodCallHandler(
      const MethodChannel('dayora/schedules/v1'),
      (call) async => call.method == 'next'
          ? jsonEncode({
              'at': now.millisecondsSinceEpoch + 300000,
              'occurrence': 'sample',
            })
          : '{}',
    );
  });
}
