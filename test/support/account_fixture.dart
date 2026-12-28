import 'dart:async';
import 'dart:io';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/updates/updater.dart';
import 'package:dayora/shared/day_clock.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const testOwner = '81000000-0000-4000-8000-000000000001';

class MemoryAccountFactory implements AccountDatabaseFactory {
  @override
  Future<AccountDatabase> open(String project, String owner) async =>
      AccountDatabase(NativeDatabase.memory(), owner);
  @override
  Future<void> erase(String project, String owner) async {}
  @override
  Future<void> forget(String project, String owner) async {}
  @override
  Future<Directory?> images(String project, String owner) async => null;
}

/// A signed-in account whose sign-in is checked again and stays the same.
class QuietGateway implements AuthGateway {
  @override
  bool online = false;
  int checks = 0;
  @override
  Future<AccountAccess?> restore() async {
    checks++;
    return AccountAccess(testOwner, online: online);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// With a [gateway] the account opens through its sign-in, as in the app.
Future<void> startWorkspace(
  WidgetTester tester, {
  DateTime? now,
  DateTime Function()? clock,
  AccountStore? store,
  AuthGateway? gateway,
  Updater? updater,
}) async {
  final session = SessionController(gateway)
    ..phase = SessionPhase.ready
    ..access = const AccountAccess(testOwner, online: false);
  final factory = MemoryAccountFactory();
  final runtime = AccountRuntime(session, null, factory)
    ..store = gateway != null
        ? null
        : store ?? AccountStore(await factory.open('fixture', testOwner));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (clock != null)
          presentationClock.overrideWithValue(clock)
        else if (now != null)
          presentationClock.overrideWithValue(() => now),
        if (updater != null) updaterProvider.overrideWithValue(updater),
        sessionProvider.overrideWith((ref) {
          ref.onDispose(session.dispose);
          return session;
        }),
        accountRuntimeProvider.overrideWith((ref) {
          ref.watch(sessionProvider);
          ref.onDispose(runtime.dispose);
          return runtime;
        }),
      ],
      child: const RepaintBoundary(child: DayoraApp()),
    ),
  );
  if (gateway != null) await session.refresh();
  await tester.pumpAndSettle();
}

/// The test pages have no entry in Settings. Their debug routes stay.
Future<void> openTestPage(WidgetTester t, String route) async {
  expect(find.text('Component gallery'), findsNothing);
  expect(find.text('Alarm Test Lab'), findsNothing);
  final app = t.element(find.byType(DayoraApp));
  unawaited(
    ProviderScope.containerOf(
      app,
      listen: false,
    ).read(routerProvider).push<void>(route),
  );
  await t.pumpAndSettle();
}
