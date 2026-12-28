import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

const note = '44444444-4444-4444-8444-444444444444';

/// Two quick taps open one thing: a single Back leads to where it began.
void main() {
  final starts = <(String, String, Finder Function())>[
    ('a note', '/notes', () => find.text('Shopping')),
    ('the notes menu', '/notes', () => find.byTooltip('Open menu')),
    ('note actions', '/notes/edit/$note', () => find.byTooltip('Note actions')),
    ('profile', '/settings', () => find.text('Profile and account')),
    ('theme', '/settings', () => find.text('Appearance')),
    ('export', '/settings', () => find.text('Export data')),
    (
      'active sessions',
      '/settings/profile',
      () => find.text('Active sessions'),
    ),
    ('sign out', '/settings/profile', () => find.text('Sign out')),
    ('switch', '/settings/profile', () => find.text('Switch account')),
  ];
  for (final between in [Duration.zero, const Duration(milliseconds: 40)]) {
    for (final (name, page, target) in starts) {
      testWidgets('$name, second tap after ${between.inMilliseconds} ms', (
        t,
      ) async {
        await startWorkspace(t);
        final scope = ProviderScope.containerOf(
          t.element(find.byType(DayoraApp)),
          listen: false,
        );
        final AccountStore store = scope.read(accountRuntimeProvider)!.store!;
        await createNote(store, id: note, title: 'Shopping', kind: 'text');
        final router = scope.read(routerProvider)..go(page);
        await t.pumpAndSettle();
        final of = target().first;
        await t.ensureVisible(of);
        await t.pumpAndSettle();
        (String, int) place() => (
          router.routerDelegate.currentConfiguration.uri.path,
          find.byType(ModalBarrier).evaluate().length,
        );
        final before = place();
        final at = t.getCenter(of);
        await t.tapAt(at);
        if (between > Duration.zero) await t.pump(between);
        await t.tapAt(at);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(place(), before, reason: name);
      });
    }
  }
}
