import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/shared/surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';
import 'support/pages.dart';

const capture = bool.fromEnvironment('DAYORA_CAPTURE');
const manage = 'Manage in Android settings';
const failed =
    'Couldn’t open this permission. Open Android settings, then Apps and Dayora.';
String none(String what) =>
    'This Android version needs no separate permission or setting for $what.';

/// What the phone answers. Android has the exact alarm page from API 31 and
/// the full-screen page from API 34, as in AccessRulesTest.kt.
Map<String, bool> phone(
  int sdk, {
  bool notifications = true,
  bool exact = true,
  bool fullscreen = true,
}) => {
  'notifications': notifications,
  'exact': exact,
  'fullscreen': fullscreen,
  'exactSettings': sdk >= 31,
  'fullscreenSettings': sdk >= 34,
};

void main() {
  prepare();
  late Map<String, bool>? status;
  late Object? opens;
  final asked = <String>[];

  Future<ProviderContainer> page(WidgetTester t) async {
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dayora/private_storage'),
          (call) async {
            if (call.method == 'onboardingPermissions') return status;
            if (call.method != 'openOnboardingPermission') return null;
            asked.add((call.arguments as Map)['permission'] as String);
            if (opens case final Exception e) throw e;
            return opens;
          },
        );
    await startWorkspace(t);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    scope.read(routerProvider).go('/settings/permissions');
    await t.pumpAndSettle();
    return scope;
  }

  Finder card(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(SurfaceCard));
  Finder pill(String title, String text) => find.descendant(
    of: card(title),
    matching: find.widgetWithText(Pill, text),
  );

  for (final sdk in [26, 29, 30, 31, 33, 34, 37]) {
    testWidgets('API $sdk shows only settings that exist', (t) async {
      shape(t, const Size(393, 852));
      status = phone(sdk);
      opens = true;
      await page(t);
      final there = {
        'Notifications': true,
        'Exact alarms': sdk >= 31,
        'Full-screen alarms': sdk >= 34,
      };
      expect(
        find.text(manage),
        findsNWidgets(there.values.where((v) => v).length),
      );
      for (final MapEntry(key: title, value: managed) in there.entries) {
        expect(pill(title, managed ? 'Allowed' : 'Not required'), findsOne);
        expect(
          find.text(none(title.toLowerCase())),
          managed ? findsNothing : findsOne,
        );
        expect(
          t.widget<SurfaceCard>(card(title)).onTap,
          managed ? isNotNull : isNull,
        );
        await t.tap(find.text(title));
        await t.pumpAndSettle();
      }
      expect(asked, [
        'notifications',
        if (sdk >= 31) 'exact',
        if (sdk >= 34) 'fullscreen',
      ]);
      expect(find.text(failed), findsNothing);
    });
  }

  testWidgets('a button that opens nothing says so on its card', (t) async {
    shape(t, const Size(393, 852));
    status = phone(37, exact: false);
    await page(t);
    for (final answer in [false, null, PlatformException(code: 'error')]) {
      opens = answer;
      for (final title in [
        'Notifications',
        'Exact alarms',
        'Full-screen alarms',
      ]) {
        await t.tap(find.text(title));
        await t.pumpAndSettle();
        expect(
          find.descendant(of: card(title), matching: find.text(failed)),
          findsOne,
        );
        expect(find.text(failed), findsOne);
      }
    }
    opens = true;
    await t.tap(find.text('Exact alarms'));
    await t.pumpAndSettle();
    expect(find.text(failed), findsNothing);
  });

  testWidgets('returning from Android settings reads the status again', (
    t,
  ) async {
    shape(t, const Size(393, 852));
    status = phone(34, notifications: false, exact: false, fullscreen: false);
    opens = true;
    await page(t);
    for (final title in [
      'Notifications',
      'Exact alarms',
      'Full-screen alarms',
    ]) {
      expect(pill(title, 'Needs access'), findsOne);
    }
    await t.tap(find.text('Exact alarms'));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    status = phone(34, notifications: false, fullscreen: false);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(pill('Exact alarms', 'Allowed'), findsOne);
    expect(pill('Notifications', 'Needs access'), findsOne);
    expect(pill('Full-screen alarms', 'Needs access'), findsOne);
  });

  testWidgets('an unread status is never shown as allowed', (t) async {
    shape(t, const Size(393, 852));
    status = null;
    opens = false;
    await page(t);
    expect(find.widgetWithText(Pill, 'Unknown'), findsNWidgets(3));
    expect(find.textContaining('Couldn’t read the permission'), findsOne);
    await t.tap(find.text('Full-screen alarms'));
    await t.pumpAndSettle();
    expect(find.text(failed), findsOne);
  });

  testWidgets('the reminder editor says when no settings page opens', (
    t,
  ) async {
    shape(t, const Size(393, 852));
    final scope = await seeded(t);
    Schedules
            .instances[scope.read(accountRuntimeProvider)!.store!]!
            .info['standard'] =
        false;
    for (final answer in [false, true]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dayora/private_storage'),
            (call) async =>
                call.method == 'openOnboardingPermission' ? answer : null,
          );
      await visit(t, scope.read(routerProvider), '/home');
      await visit(t, scope.read(routerProvider), '/reminders/new');
      await t.ensureVisible(find.text('Review access'));
      await t.tap(find.text('Review access'));
      await t.pumpAndSettle();
      await t.tap(find.text('Open settings'));
      await t.pumpAndSettle();
      expect(find.text(failed), answer ? findsNothing : findsOne);
    }
  });

  for (final a in Appearance.values) {
    testWidgets('${a.name} fits on a small screen with large text', (t) async {
      status = phone(30, notifications: false);
      opens = false;
      shape(t, const Size(320, 568));
      final scope = await page(t);
      scope.read(appearanceProvider.notifier).select(a);
      await t.pumpAndSettle();
      await t.tap(find.text('Notifications'));
      await t.pumpAndSettle();
      for (final text in [1.0, 2.0]) {
        t.platformDispatcher.textScaleFactorTestValue = text;
        await t.pumpAndSettle();
        await t.scrollUntilVisible(
          find.text(none('full-screen alarms')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(t.takeException(), isNull);
      }
      if (capture) {
        t.platformDispatcher.textScaleFactorTestValue = 1;
        t.view.physicalSize = const Size(393, 852);
        await t.pumpAndSettle();
        await snap(t, 'permissions-${a.name}-30');
      }
    });
  }
}
