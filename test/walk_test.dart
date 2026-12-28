import 'dart:async';
import 'dart:math';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/app/shell.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/shared/tab_pages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/navigation.dart';

class _Schedules extends Schedules {
  _Schedules(super.store);
  @override
  void refresh() {}
}

/// Every place that a link, a button or a notification leads to.
const places = [
  '/home',
  '/home/activity?show=pending',
  '/home/activity?show=completed',
  '/home/activity/edit/r?show=missed',
  '/notes',
  '/notes?label=',
  '/notes/archive',
  '/notes/trash',
  '/notes/labels',
  '/notes/edit/n',
  '/reminders?show=alarms',
  '/reminders?show=reminders',
  '/reminders/activity',
  '/reminders/activity/edit/r?show=missed',
  '/reminders/edit/a',
  '/reminders/edit/r',
  '/reminders/new',
  '/reminders/alarm/new',
  '/settings',
  '/settings/profile',
  '/settings/devices',
  '/settings/sync',
  '/settings/sync/conflicts',
  '/settings/appearance',
  '/settings/preferences',
  '/settings/permissions',
];

/// The pages that show the bottom bar.
const withBar = {
  '/home',
  '/notes',
  '/reminders',
  '/settings',
  '/settings/preferences',
  '/settings/permissions',
};

void main() {
  const steps = int.fromEnvironment('WALK_STEPS', defaultValue: 70);
  const walks = int.fromEnvironment('WALKS', defaultValue: 4);
  const first = int.fromEnvironment('WALK_FIRST');
  const channel = MethodChannel('dayora/schedules/v1');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUpAll(() async {
    for (final (family, asset) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });
  setUp(
    () => messenger.setMockMethodCallHandler(
      channel,
      (_) async => '{"at": ${DateTime(2030).millisecondsSinceEpoch}}',
    ),
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  var failed = false;
  for (var seed = first; seed < first + walks; seed++) {
    testWidgets('page, address and bar agree on walk $seed', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(452, 985);
      addTearDown(t.view.reset);
      await startWorkspace(t, gateway: QuietGateway());
      final store = scope(t).read(accountRuntimeProvider)!.store!;
      Schedules.instances[store] = _Schedules(store);
      for (final (id, type) in [('a', 'alarm'), ('r', 'reminder')]) {
        await store.put('records', NoteKey('schedule', id), {
          'id': id,
          'title': 'Task $id',
          'type': type,
          'anchor': '2030-01-01T08:00:00Z',
          'zone': 'UTC',
          'repeat': 'once',
          'enabled': true,
          'deleted': false,
        });
      }
      await store.put('records', const NoteKey('note', 'n'), {
        'note_id': 'n',
        'title': 'Walk',
        'body': 'Text',
        'updated_at': '2026-12-20T10:00:00Z',
      });
      store.changed();
      await t.pumpAndSettle();

      failed = false;
      final report = FlutterError.onError!;
      FlutterError.onError = (details) {
        failed = true;
        report(details);
      };
      addTearDown(() => FlutterError.onError = report);
      final random = Random(seed);
      final log = <String>[];
      String placed() {
        final at = path(t);
        final shown = barShown(t);
        final tabs = TabPages.of(t.element(find.byType(BranchPages)));
        final branch = switch (at.split('/')[1]) {
          'home' => 0,
          'notes' => 1,
          'reminders' => 2,
          _ => 3,
        };
        return [
          if (shown != withBar.contains(at)) 'bar $shown',
          if (tabs.current.value.branch != branch)
            'tab ${tabs.current.value.name}',
          if (tabs.position.value != tabs.current.value.index)
            'between pages ${tabs.position.value}',
          // The address of the page on top of the visible destination.
          if (_top(t, branch) case final top
              when top != at.replaceFirst(RegExp(r'/edit/.+'), '/edit/:id'))
            'page $top',
        ].join(', ');
      }

      for (var i = 0; i < steps; i++) {
        // Up to three actions that do not wait for each other.
        for (var n = random.nextInt(3); n >= 0; n--) {
          final action = random.nextInt(10);
          switch (action) {
            case 0 || 1 || 2:
              final to = places[random.nextInt(places.length)];
              log.add('go $to');
              unawaited(openFromOutside(router(t), to));
            case 3 || 4:
              log.add('back');
              await t.binding.handlePopRoute();
            case 5:
              final cancel = random.nextInt(3) == 0;
              log.add('gesture${cancel ? ' cancelled' : ''}');
              await backGesture(t, cancel: cancel);
            case 6:
              final dx = random.nextBool() ? 260.0 : -260.0;
              log.add('swipe $dx');
              await t.flingFrom(const Offset(226, 520), Offset(dx, 0), 1500);
            case 7:
              final bar = find.byType(BranchNavigation).hitTestable();
              final items = find.descendant(
                of: bar,
                matching: find.byType(InkWell),
              );
              if (items.evaluate().length != 4) continue;
              final item = random.nextInt(4);
              log.add('bar $item');
              await t.tap(items.at(item), warnIfMissed: false);
            case 8:
              final name = find.text('Edit display name').hitTestable();
              if (name.evaluate().isEmpty) continue;
              log.add('dialog');
              await t.tap(name, warnIfMissed: false);
            default:
              log.add('check');
              await scope(t).read(sessionProvider).refresh();
          }
          // Two touches are at least a frame apart, a tap on a notification is
          // one as well. A sign-in check can come at any moment.
          final wait = [
            if (action == 9) 0 else 16,
            40,
            120,
            400,
          ][random.nextInt(4)];
          log.add('+$wait');
          for (var ms = 0; ms < wait; ms += 16) {
            await t.pump(const Duration(milliseconds: 16));
          }
        }
        await t.pumpAndSettle();
        final wrong = placed();
        final tail = log.skip(max(0, log.length - 14)).join(' ');
        expect(wrong, '', reason: 'step $i at ${path(t)} after $tail');
        if (failed) fail('after $tail');
      }
    }, variant: android);
  }
}

/// The address of the topmost page of a destination, as its navigator has it.
String _top(WidgetTester t, int branch) {
  final navigators = find.descendant(
    of: find.byKey(ValueKey(branch), skipOffstage: false).first,
    matching: find.byType(Navigator),
    skipOffstage: false,
  );
  String? top;
  t.state<NavigatorState>(navigators.first).popUntil((route) {
    final page = route.settings;
    top = page is Page ? '${(page.key as ValueKey?)?.value}' : '$route';
    return true;
  });
  return top!;
}
