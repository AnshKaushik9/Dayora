import 'dart:async';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/shared/tab_pages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/navigation.dart';

void main() {
  // The placeholder font of the tests is wider than the app's own.
  setUpAll(() async {
    for (final (family, asset) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });

  Future<QuietGateway> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(452, 985);
    addTearDown(t.view.reset);
    final gateway = QuietGateway();
    await startWorkspace(t, gateway: gateway);
    return gateway;
  }

  Future<void> go(WidgetTester t, String to) async {
    router(t).go(to);
    await t.pumpAndSettle();
  }

  // A page, and where Back leads from it.
  const pages = {
    '/settings/profile': '/settings',
    '/settings/devices': '/settings',
    '/settings/sync': '/settings',
    '/settings/appearance': '/settings',
    '/settings/preferences': '/settings',
    '/settings/permissions': '/settings',
    '/notes/archive': '/notes',
    '/notes/trash': '/notes',
    '/notes/labels': '/notes',
    '/notes/conflicts': '/notes',
    '/reminders/new': '/reminders',
    '/reminders/alarm/new': '/reminders',
    '/reminders/activity': '/reminders',
    '/home/activity': '/home',
  };
  final ways = <String, Future<void> Function(WidgetTester)>{
    'header': headerBack,
    'system': (t) => t.binding.handlePopRoute(),
    'gesture': backGesture,
  };
  for (final MapEntry(key: way, value: back) in ways.entries) {
    for (final checked in [false, true]) {
      testWidgets('the bar returns after a $way back'
          '${checked ? ' while the sign-in is checked' : ''}', (t) async {
        final gateway = await open(t);
        final wrong = <String>[];
        for (final MapEntry(key: to, value: main) in pages.entries) {
          // Archive and Deleted show a menu instead of Back. The two forms
          // close from the header with their own buttons.
          if (way == 'header' &&
              const ['/archive', '/trash', '/new'].any(to.endsWith)) {
            continue;
          }
          for (final from in [main, if (to.startsWith('/settings/')) '/home']) {
            await go(t, from);
            if (from == '/reminders') await go(t, '/reminders?show=alarms');
            await go(t, to);
            await back(t);
            if (checked) await scope(t).read(sessionProvider).refresh();
            await t.pumpAndSettle();
            final state = '${path(t)} ${seen(t)} ${barShown(t)}';
            if (state != '$main $main true') wrong.add('$from $to: $state');
          }
        }
        expect(wrong, isEmpty);
        if (checked) expect(gateway.checks, greaterThan(8));
      }, variant: android);
    }
  }

  testWidgets('a cancelled back gesture stays on the page', (t) async {
    await open(t);
    await go(t, '/settings');
    await go(t, '/settings/sync');
    await backGesture(t, cancel: true);
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings/sync', '/settings/sync'));
    expect(barShown(t), isFalse);
    await backGesture(t);
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings', '/settings'));
    expect(barShown(t), isTrue);
  }, variant: android);

  testWidgets('a back gesture leaves the other tabs alone', (t) async {
    await open(t);
    final store = scope(t).read(accountRuntimeProvider)!.store!;
    await store.put('records', const NoteKey('note', 'n'), {
      'note_id': 'n',
      'title': 'Left open',
      'body': 'Text',
    });
    // An open note stays open as well, and Back works at once.
    await go(t, '/notes/edit/n');
    await go(t, '/settings/sync');
    await backGesture(t);
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings', '/settings'));
    await t.tap(find.byKey(const ValueKey('nav-notes')));
    await t.pumpAndSettle();
    expect(path(t), '/notes/edit/n');
    expect(find.text('Left open').hitTestable(), findsWidgets);
    expect(barShown(t), isFalse);
    await backGesture(t);
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/notes', '/notes'));
    expect(barShown(t), isTrue);
    for (final left in ['/settings/sync', '/settings/profile']) {
      await go(t, '/settings');
      await go(t, left);
      // A link or a notification moves on from here.
      for (final to in ['/notes/conflicts', '/notes/archive']) {
        await go(t, to);
        await backGesture(t);
        await t.pumpAndSettle();
        expect((path(t), seen(t)), ('/notes', '/notes'));
        expect(barShown(t), isTrue);
      }
      // The page that was left is still there, and Back leads to the main one.
      await t.tap(find.byKey(const ValueKey('nav-settings')));
      await t.pumpAndSettle();
      expect((path(t), seen(t)), (left, left));
      await backGesture(t);
      await t.pumpAndSettle();
      expect((path(t), seen(t)), ('/settings', '/settings'));
      expect(barShown(t), isTrue);
    }
  }, variant: android);

  testWidgets('a back gesture during a swipe closes no other page', (t) async {
    await open(t);
    for (final left in ['/settings/sync', '/settings/profile']) {
      await go(t, left);
      await go(t, '/reminders?show=reminders');
      // Settings slides in with the page that was left open there.
      await t.flingFrom(const Offset(320, 400), const Offset(-200, 0), 1200);
      await t.pump(const Duration(milliseconds: 40));
      await backGesture(t);
      await t.pumpAndSettle();
      expect((path(t), seen(t), barShown(t)), ('/home', '/home', true));
      await t.tap(find.byKey(const ValueKey('nav-settings')));
      await t.pumpAndSettle();
      expect((path(t), seen(t), barShown(t)), (left, left, false));
      await backGesture(t);
      await t.pumpAndSettle();
      expect((path(t), seen(t)), ('/settings', '/settings'));
      expect(barShown(t), isTrue);
    }
  }, variant: android);

  testWidgets('a page that opens during a back gesture leaves the old one', (
    t,
  ) async {
    await open(t);
    await go(t, '/home/activity');
    await backGesture(
      t,
      meanwhile: () async {
        router(t).go('/notes/archive');
        await t.pump();
      },
    );
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/notes/archive', '/notes/archive'));
    await go(t, '/notes');
    await t.tap(find.byKey(const ValueKey('nav-home')));
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/home/activity', '/home/activity'));
    expect(barShown(t), isFalse);
    // It still answers to the next gesture.
    await backGesture(t);
    await t.pumpAndSettle();
    expect((path(t), seen(t), barShown(t)), ('/home', '/home', true));
  }, variant: android);

  testWidgets('a back gesture closes a dialog, not the page', (t) async {
    await open(t);
    await go(t, '/settings/profile');
    await t.tap(find.text('Edit display name'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await backGesture(t);
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect((path(t), seen(t)), ('/settings/profile', '/settings/profile'));
    await backGesture(t);
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings', '/settings'));
    expect(barShown(t), isTrue);
  }, variant: android);

  testWidgets('a notification closes an open dialog first', (t) async {
    await open(t);
    await go(t, '/settings/profile');
    await t.tap(find.text('Edit display name'));
    await t.pumpAndSettle();
    unawaited(openFromOutside(router(t), '/home/activity'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect((path(t), seen(t)), ('/home/activity', '/home/activity'));
    // The clock of a new alarm closes its page as well, but not the next one.
    await go(t, '/reminders/alarm/new');
    expect(find.byType(Dialog), findsOneWidget);
    unawaited(openFromOutside(router(t), '/settings/sync'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect((path(t), seen(t)), ('/settings/sync', '/settings/sync'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(barShown(t), isTrue);
  }, variant: android);

  testWidgets('a routine sign-in check leaves the router alone', (t) async {
    await open(t);
    var calls = 0;
    void count() => calls++;
    final information = router(t).routeInformationProvider;
    information.addListener(count);
    addTearDown(() => information.removeListener(count));
    final session = scope(t).read(sessionProvider);
    await session.refresh();
    await session.refresh();
    expect(calls, 0);
    // Signing out still leads to the start page at once.
    session
      ..phase = SessionPhase.verify
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      ..notifyListeners();
    await t.pump();
    expect(calls, greaterThan(0));
    expect(path(t), '/auth/verify');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('conflicts opened from Synchronization return to it', (t) async {
    await open(t);
    await go(t, '/settings');
    await go(t, '/settings/sync');
    await t.tap(find.text('Conflict management'));
    await t.pumpAndSettle();
    expect(find.text('No conflicts to resolve'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings/sync', '/settings/sync'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect((path(t), seen(t)), ('/settings', '/settings'));
    expect(barShown(t), isTrue);
  });

  testWidgets('Reminders stay open after their activity', (t) async {
    await open(t);
    MainPage page() =>
        TabPages.of(t.element(find.byType(BranchPages))).current.value;
    for (final tab in [MainPage.reminders, MainPage.alarms]) {
      await go(t, '/reminders?show=${tab.name}');
      await go(t, '/reminders/activity?show=missed');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(page(), tab);
      expect(barShown(t), isTrue);
    }
  });

  testWidgets('Settings follows the connection while it is open', (t) async {
    final gateway = await open(t);
    await go(t, '/settings');
    expect(find.text('Offline · local access'), findsOneWidget);
    gateway.online = true;
    await scope(t).read(sessionProvider).refresh();
    await t.pumpAndSettle();
    expect(find.text('Offline · local access'), findsNothing);
    expect(find.text('Review sync status'), findsOneWidget);
    gateway.online = false;
    await go(t, '/settings/sync');
    await scope(t).read(sessionProvider).refresh();
    await t.pumpAndSettle();
    expect(find.text('Offline · local access'), findsOneWidget);
  });
}
