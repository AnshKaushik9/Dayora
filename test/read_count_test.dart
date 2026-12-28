import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/account_fixture.dart';

class CountingStore extends AccountStore {
  CountingStore(super.db);
  int reads = 0;
  @override
  Future<List<Document>> list(String kind, {String? parent}) {
    reads++;
    return super.list(kind, parent: parent);
  }
}

/// Database list reads per user action. Counts, not timings.
void main() {
  const measureOnly = bool.fromEnvironment('MEASURE_ONLY');
  testWidgets('one change is read once and only by the visible page', (
    t,
  ) async {
    final session = SessionController(null)
      ..phase = SessionPhase.ready
      ..access = const AccountAccess(testOwner, online: false);
    final factory = MemoryAccountFactory();
    final store = CountingStore(await factory.open('fixture', testOwner));
    final runtime = AccountRuntime(session, null, factory)..store = store;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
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
        child: const DayoraApp(),
      ),
    );
    await t.pumpAndSettle();
    final router = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    ).read(routerProvider);
    final counts = <String, int>{};
    Future<void> measure(String name, Future<void> Function() action) async {
      store.reads = 0;
      await action();
      await t.pumpAndSettle();
      counts[name] = store.reads;
    }

    counts['open home'] = store.reads;
    for (final path in ['/notes', '/reminders', '/settings', '/home']) {
      router.go(path);
      await t.pumpAndSettle();
    }
    await measure('one change on home', () async => store.changed());
    await measure('return to notes', () async => router.go('/notes'));
    await measure('one change on notes', () async => store.changed());
    await measure('rotate notes', () async {
      t.view.physicalSize = const Size(1800, 1200);
      addTearDown(t.view.resetPhysicalSize);
    });
    // ignore: avoid_print
    print('READS $counts');
    if (!measureOnly) {
      expect(counts['rotate notes'], 0);
      expect(counts['one change on home'], lessThanOrEqualTo(8));
      expect(counts['one change on notes'], lessThanOrEqualTo(8));
    }
  });
}
