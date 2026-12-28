import 'dart:convert';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/auth_page.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/account_fixture.dart';
// Explicit review run only. Writes candidates outside the approved golden directory.
import '../support/capture.dart';

void viewport(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(393, 852);
  t.view.padding = const FakeViewPadding(top: 30, bottom: 10);
  addTearDown(t.view.reset);
}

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
  bool enabled = false;
  setUp(() {
    enabled = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dayora/private_storage'),
          (call) async => {
            'notifications': enabled,
            'exact': enabled,
            'fullscreen': enabled,
          },
        );
  });
  testWidgets('auth views', (t) async {
    viewport(t);
    for (final (i, view) in [
      AuthView.splash,
      AuthView.welcome,
      AuthView.login,
      AuthView.register,
      AuthView.verify,
      AuthView.forgot,
      AuthView.reset,
      AuthView.setup,
      AuthView.setup,
    ].indexed) {
      enabled = i == 8;
      final model = SessionController(null)..email = 'sample@example.invalid';
      await t.pumpWidget(
        ProviderScope(
          key: ValueKey(i),
          overrides: [sessionProvider.overrideWith((ref) => model)],
          child: MaterialApp(
            theme: dayoraTheme(Palette.light),
            home: AuthenticationPage(view),
          ),
        ),
      );
      if (i == 0) await loadBrand(t);
      await snap(t, '$i');
      await t.pumpWidget(const SizedBox());
      model.dispose();
    }
  });

  testWidgets('notebooks and account sections', (t) async {
    viewport(t);
    final now = DateTime(2026, 12, 19, 9, 41);
    await startWorkspace(t, now: now);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    final router = scope.read(routerProvider),
        store = scope.read(accountRuntimeProvider)!.store!;
    final engine = Schedules(store)..primary = true;
    engine.info = {
      'device': 'local',
      'maximum': 10,
      'volume': 8,
      'zone': 'UTC',
    };
    Schedules.instances[store] = engine;
    Future<void> put(String k, String id, Document row, [String parent = '']) =>
        store.put('records', NoteKey(k, id, parent), row);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dayora/schedules/v1'),
          (call) async => jsonEncode(engine.info),
        );
    await put('profile', '', {'display_name': 'Sample Account'});
    for (final id in ['local', 'other']) {
      await put('device', id, {'id': id, 'active': true});
    }
    for (final (i, name) in ['Study', 'Personal', 'Projects'].indexed) {
      await put('label', '$i', {'label_id': '$i', 'name': name});
    }
    await put('note', 'a', {
      'note_id': 'a',
      'kind': 'checklist',
      'title': 'Daily checklist',
      'updated_at': now.toIso8601String(),
    });
    await put('membership', '1', {
      'note_id': 'a',
      'label_id': '1',
      'linked': true,
    }, 'a');
    for (final (i, text) in [
      'Revise DBMS',
      'Practice Python',
      'Complete assignment',
      'Read a book',
    ].indexed) {
      await put('item', '$i', {
        'note_id': 'a',
        'item_id': '$i',
        'content': text,
        'position': '$i',
        'completed': i == 0,
      }, 'a');
    }
    for (final (i, name) in [
      'Previous study schedule',
      'Old weekly goals',
      'Completed project planning',
      'Temporary checklist',
      'Old project draft',
    ].indexed) {
      await put('note', 'n$i', {
        'note_id': 'n$i',
        'kind': 'text',
        'title': name,
        'body': [
          'Morning DBMS revision and practice questions.',
          'Finish reading plan, organize desk and review notes.',
          'Finalize timeline, prepare handoff and review tasks.',
          'Buy notebook, check email and complete revision.',
          'Initial layout notes with illustrations.',
        ][i],
        if (i < 3)
          'archived_at': now.toIso8601String()
        else
          'trashed_at': now
              .subtract(Duration(days: i == 3 ? 1 : 12))
              .toIso8601String(),
        if (i >= 3)
          'purge_after': now
              .add(Duration(days: i == 3 ? 29 : 18))
              .toIso8601String(),
        if (i < 3)
          'updated_at': now.subtract(Duration(days: i + 2)).toIso8601String(),
        'color_id': i == 2 ? 'blue' : 'plain',
      });
      if (i < 3) {
        await put('membership', '$i', {
          'note_id': 'n$i',
          'label_id': '$i',
          'linked': true,
        }, 'n$i');
      }
    }
    store.changed();
    for (final e in {
      11: '/notes/edit/a',
      12: '/notes/labels',
      13: '/notes/archive',
      14: '/notes/trash',
      15: '/settings',
      17: '/settings/devices',
      18: '/settings/sync',
      19: '/settings/profile',
      47: '/settings/permissions',
      49: '/settings/preferences',
    }.entries) {
      router.go(e.value);
      await t.pumpAndSettle();
      await snap(t, '${e.key}');
      if (e.key == 11) {
        await t.tap(find.text('Add item'));
        await t.pumpAndSettle();
        expect(find.text('List item'), findsOneWidget);
      }
      if (e.key == 12) expect(find.text('2 notes'), findsOneWidget);
      if (e.key == 14) expect(find.text('29 days remaining'), findsOneWidget);
      if (e.key == 49) expect(find.text('80%'), findsOneWidget);
    }
    await t.tap(find.text('Default snooze'));
    await t.pumpAndSettle();
    await snap(t, '50');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Automatic stop'));
    await t.tap(find.text('Automatic stop'));
    await t.pumpAndSettle();
    await snap(t, 'automatic-stop');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    router.go('/settings');
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Export data'));
    await t.pumpAndSettle();
    await t.tap(find.text('Export data'));
    await t.pumpAndSettle();
    await snap(t, 'export');
  });

  testWidgets('schedule flows', (t) async {
    viewport(t);
    final now = DateTime(2026, 12, 19, 6, 25);
    await startWorkspace(t, now: now);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    final router = scope.read(routerProvider),
        store = scope.read(accountRuntimeProvider)!.store!;
    final engine = Schedules(store)..primary = true;
    engine.info = {
      'device': 'local',
      'maximum': 10,
      'volume': 8,
      'zone': 'UTC',
      'exact': true,
      'standard': true,
      'alarm': true,
      'full': true,
    };
    Schedules.instances[store] = engine;
    var increaseCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('dayora/schedules/v1'), (
          call,
        ) async {
          if (call.method == 'increase') {
            increaseCalls++;
            return jsonEncode({
              'volume': increaseCalls == 2 ? 8 : 0,
              'maximum': 10,
              'fixed': increaseCalls != 2,
            });
          }
          if (call.method == 'next') {
            final r = jsonDecode(call.arguments as String)['row'];
            var fixture = DateTime.parse(r['anchor']);
            if (r['repeat'] == 'CUSTOM' && (r['days'] as List).isNotEmpty) {
              for (
                var n = 0;
                n < 7 && !r['days'].contains(fixture.weekday);
                n++
              ) {
                fixture = fixture.add(const Duration(days: 1));
              }
            }
            return jsonEncode({
              'at': fixture.millisecondsSinceEpoch,
              'occurrence': 'sample',
            });
          }
          return '{}';
        });
    Future<void> go(String path) async {
      router.go(path);
      await t.pumpAndSettle();
    }

    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<void> text(String s) => tap(find.text(s).first);
    Future<void> close() async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }

    await go('/reminders');
    await snap(t, '25');
    await text('Reminders');
    await snap(t, '26');
    await text('Alarms');
    for (final (i, name) in [
      'Morning workout',
      'College preparation',
      'Weekend wake-up',
      'Study DBMS',
      'Submit assignment',
      'Drink water',
    ].indexed) {
      final id = 'r$i';
      final date = DateTime(
        2026,
        12,
        i < 4
            ? 19
            : i == 4
            ? 20
            : 21,
        [6, 7, 9, 19, 10, 16][i],
        i < 2 ? 30 : 0,
      );
      final row = <String, Object?>{
        'id': id,
        'title': name,
        'type': i < 3 ? 'alarm' : 'reminder',
        'enabled': i != 2,
        'anchor': date.toIso8601String().substring(0, 16),
        'days': i == 0
            ? [1, 3, 5]
            : i == 2
            ? [6, 7]
            : <int>[],
        'repeat': i == 0 || i == 2
            ? 'CUSTOM'
            : i == 4
            ? 'ONCE'
            : 'DAILY',
        'message': i == 3 ? 'Complete Chapter 3 and solve SQL joins.' : '',
        'priority': i == 3 ? 'High' : 'Normal',
        'zone': 'UTC',
        'vibrate': true,
        'snooze': 5,
        'stop': 0,
        'tone': 'alarm',
        'muted': false,
      };
      await store.put('records', NoteKey('schedule', id), row);
      if (i != 2) {
        engine.states[id] = {
          'status': 'scheduled',
          'at': date.millisecondsSinceEpoch,
          'occurrence': 'sample$i',
        };
      }
    }
    for (final i in [3, 4, 5]) {
      await store.put('records', NoteKey('occurrence', 'e$i', 'r$i'), {
        'id': 'e$i',
        'parent': 'r$i',
        'state': i == 4 ? 'missed' : 'completed',
        'at': now.millisecondsSinceEpoch,
        'target': now.millisecondsSinceEpoch,
      });
    }
    store.changed();
    await t.pumpAndSettle();
    await snap(t, '23');
    for (final size in const [
      Size(320, 568),
      Size(852, 393),
      Size(768, 1024),
    ]) {
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Morning workout'), findsOneWidget);
    }
    t.view.physicalSize = const Size(393, 852);
    await t.pumpAndSettle();
    for (final a in Appearance.values.skip(1)) {
      scope.read(appearanceProvider.notifier).select(a);
      await t.pumpAndSettle();
      await snap(t, 'theme-${a.name}');
    }
    scope.read(appearanceProvider.notifier).select(Appearance.system);
    await t.pumpAndSettle();
    await text('Reminders');
    await snap(t, '24');
    await tap(find.byTooltip('Reminder activity'));
    await snap(t, '41');
    await close();
    await text('Alarms');
    for (final i in [43, 44]) {
      engine.info['volume'] = i == 43 ? 2 : 0;
      store.changed();
      await t.pumpAndSettle();
      await snap(t, '$i');
    }
    expect(increaseCalls, 0);
    await text('Increase volume');
    await snap(t, '46');
    expect(increaseCalls, 1);

    expect(find.text('Open sound settings'), findsOneWidget);
    await t.tap(find.text('Retry'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await snap(t, '45');
    expect(increaseCalls, 2);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await store.deleteRecord(const NoteKey('schedule', 'r0'));
    store.changed();
    await go('/reminders/alarm/new');
    await snap(t, '27');
    await text('30');
    await snap(t, '28');
    await tap(find.byTooltip('Keyboard input'));
    await snap(t, '29');
    await text('More options');
    await t.enterText(find.byType(TextField).first, 'Morning workout');
    await t.enterText(
      find.byType(TextField).last,
      'Complete 30 minutes of exercise.',
    );
    for (final index in [0, 1, 2]) {
      await tap(find.text(['M', 'W', 'F'][index]).first);
    }
    await snap(t, '30');
    await text('Mon, Wed, Fri');
    expect(find.textContaining('Dec 21'), findsWidgets);
    await snap(t, '31');
    await close();
    await text('Alarm sound');
    await snap(t, '32');
    await close();
    await text('Save');
    final created = (await store.list('schedule'))
        .singleWhere((r) => r['title'] == 'Morning workout');
    expect(created['days'], [1, 3, 5]);
    engine.states[created['id'] as String] = {
      'status': 'scheduled',
      'at': DateTime(2026, 12, 21, 6, 30).millisecondsSinceEpoch,
      'occurrence': 'fixture-create',
    };
    store.changed();
    await t.pumpAndSettle();
    await snap(t, '33');
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    ScaffoldMessenger.of(t.element(find.byKey(const ValueKey('alarm-tab'))))
        .removeCurrentSnackBar();
    await t.pumpAndSettle();
    final saved = (await store.list('schedule'))
        .singleWhere((r) => r['title'] == 'Morning workout');
    expect(find.text('Morning workout'), findsOneWidget);
    await go('/reminders/edit/${saved['id']}');
    await text('Delete');
    await tap(find.text('Delete').last);
    expect(find.text('Morning workout'), findsNothing);
    await snap(t, '34');
    await tap(find.text('Undo'));
    await t.pumpAndSettle();
    final original = await store.read(const NoteKey('schedule', 'r3'));
    await store.deleteRecord(const NoteKey('schedule', 'r3'));
    store.changed();
    await go('/reminders/new');
    await t.enterText(find.byType(TextField).first, 'Study DBMS');
    await t.enterText(
      find.byType(TextField).last,
      'Complete Chapter 3 and solve SQL joins.',
    );
    await text('Today');
    await tap(find.byIcon(Icons.schedule).last);
    await tap(find.byTooltip('Keyboard input'));
    final digits = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(digits, findsNWidgets(2));
    await t.enterText(digits.first, '07');
    await t.enterText(digits.last, '00');
    await text('PM');
    await tap(find.text('Apply').last);
    await text('Apply');
    await snap(t, '35');
    await text('Today');
    await snap(t, '36');
    await close();
    await text('Repeat');
    await text('Custom weekdays');
    for (final day in ['M', 'W', 'F']) {
      await tap(find.text(day).last);
    }
    await snap(t, '37');
    await close();
    await text('Priority');
    await snap(t, '38');
    await text('High');
    await text('Apply');
    await text('Save reminder');
    expect(find.text('Study DBMS'), findsOneWidget);
    final reminder = (await store.list('schedule'))
        .singleWhere((r) => r['title'] == 'Study DBMS');
    expect(reminder['priority'], 'High');
    expect(reminder['anchor'], endsWith('19:00'));
    engine.states[reminder['id'] as String] = {
      'status': 'scheduled',
      'at': DateTime(2026, 12, 19, 19).millisecondsSinceEpoch,
      'occurrence': 'fixture-new',
    };
    store.changed();
    await t.pumpAndSettle();
    await snap(t, '39');
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    ScaffoldMessenger.of(t.element(find.byKey(const ValueKey('alarm-tab'))))
        .removeCurrentSnackBar();
    await t.pumpAndSettle();
    await store.put('records', const NoteKey('schedule', 'r3'), original!);
    await go('/reminders/edit/r3');
    await snap(t, '40');
    await close();
    engine.info['exact'] = false;
    await go('/reminders/edit/r1');
    await text('Review access');
    await snap(t, '48');
    await close();
    engine.info['exact'] = true;
    engine.info['volume'] = 0;
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
