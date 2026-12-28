import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/debug/alarm_lab.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(AlarmClient.channel, null));
  testWidgets('Alarm Lab header Back handles pushed and direct entry', (
    t,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(AlarmClient.channel, (call) async {
      calls.add(call.method);
      return {'version': 1, 'ok': true, 'data': '{"records":{},"events":[]}'};
    });
    await startWorkspace(t);
    final router = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    ).read(routerProvider);
    String path() => router.routerDelegate.currentConfiguration.uri.path;

    router.go('/settings');
    await t.pumpAndSettle();
    router.push<void>('/alarm-lab');
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Back'));
    await t.pumpAndSettle();
    expect(path(), '/settings');

    router.go('/alarm-lab');
    await t.pumpAndSettle();
    expect(path(), '/alarm-lab');
    await t.tap(find.bySemanticsLabel('Back'));
    await t.pumpAndSettle();
    expect(path(), '/settings');
    expect(calls, ['getCapabilities', 'getCapabilities']);
    await t.pumpWidget(const SizedBox.shrink());
  });
  test('reject incompatible native version', () async {
    messenger.setMockMethodCallHandler(
      AlarmClient.channel,
      (c) async => {'version': 2},
    );
    await expectLater(
      AlarmClient().send(AlarmOp.listAlarms),
      throwsFormatException,
    );
  });
  testWidgets('debug lab opens read-only and reports denied schedule', (
    t,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(AlarmClient.channel, (c) async {
      calls.add(c);
      if (c.method == 'schedule') {
        return {'version': 1, 'ok': false, 'code': 'exact'};
      }
      return {
        'version': 1,
        'ok': true,
        'data': '{"exact":false,"standard":true,"persistent":true,"fullScreen":false,"records":{},"events":[]}',
      };
    });
    await startWorkspace(t);
    for (final name in ['Settings', 'Alarm Test Lab', 'Schedule test A']) {
      if (name == 'Alarm Test Lab') {
        await openTestPage(t, '/alarm-lab');
        continue;
      }
      final f = name == 'Settings'
          ? find.byKey(const ValueKey('nav-settings'))
          : find.text(name);
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      if (name == 'Schedule test A') {
        expect(calls.single.method, 'getCapabilities');
        expect(find.textContaining('Exact false'), findsOneWidget);
      }
      await t.tap(f);
      await t.pumpAndSettle();
    }
    expect(calls[1].arguments['version'], 1);
    expect(calls[1].arguments['fallback'], false);
    expect(find.textContaining('Request failed · exact'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
