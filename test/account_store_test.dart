import 'dart:io';

import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/auth/supabase_auth.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

class FakeAuthentication implements AuthGateway {
  bool admitted = false;
  bool recovery = false;
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  bool get online => false;
  @override
  String? get email => 'test@example.invalid';
  @override
  bool get googleReady => false;
  @override
  Future<String?> pendingRecoveryEmail() async => null;
  @override
  Future<AccountAccess?> restore() async =>
      admitted ? const AccountAccess(testOwner, online: false) : null;
  @override
  Future<void> login(String email, String password) async {
    admitted = true;
  }

  @override
  Future<void> register(String name, String email, String password) async {}
  @override
  Future<void> resend(String email) async {}
  @override
  Future<void> requestRecovery(String email) async {}
  @override
  Future<void> verify(
    String email,
    String code, {
    required bool recovery,
  }) async {
    if (code != '123456') throw const AuthNotice('Invalid verification code.');
    this.recovery = recovery;
    admitted = !recovery;
  }

  @override
  Future<bool> callback(Uri uri) async =>
      throw const AuthNotice('Invalid link.');
  @override
  Future<String?> updatePassword(String password) async {
    if (!recovery) throw StateError('Recovery was not verified');
    recovery = false;
    return testOwner;
  }

  @override
  Future<void> google() async =>
      throw const AuthNotice('Google sign-in is not available.');
  @override
  Future<void> logout() async {
    admitted = false;
  }
}

void main() {
  testWidgets(
    'private route, email verification and optional onboarding are distinct',
    (tester) async {
      final fake = FakeAuthentication();
      final session = SessionController(fake);
      await session.start();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith((ref) {
              ref.onDispose(session.dispose);
              return session;
            }),
          ],
          child: const DayoraApp(),
        ),
      );
      await tester.pumpAndSettle();
      final root = ProviderScope.containerOf(
        tester.element(find.byType(DayoraApp)),
        listen: false,
      );
      final router = root.read(routerProvider);
      router.go('/notes');
      await tester.pumpAndSettle();
      expect(find.text('Your day, organized.'), findsOneWidget);
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      for (final (i, value) in const [
        'Casey',
        'test@example.invalid',
        'good-test-password',
        'good-test-password',
      ].indexed) {
        await tester.enterText(fields.at(i), value);
      }
      await tester.ensureVisible(find.text('Create account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Check your inbox'), findsOneWidget);
      router.go('/notes');
      await tester.pumpAndSettle();
      expect(find.text('Check your inbox'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '000000');
      await tester.tap(find.text('Verify email'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid verification code.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '123456');
      await tester.tap(find.text('Verify email'));
      await tester.pumpAndSettle();
      expect(find.text('Stay on track'), findsOneWidget);
      await tester.ensureVisible(find.text('Set up later'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set up later'));
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('recovery and session scope only advance after its own proof', () async {
    final gateway = FakeAuthentication();
    final controller = SessionController(gateway);
    await controller.start();
    await controller.forgot('test@example.invalid');
    expect(controller.phase, SessionPhase.recover);
    await controller.confirm('000000', recovery: true);
    expect(controller.signedIn, isFalse);
    await controller.confirm('123456', recovery: true);
    expect(controller.phase, SessionPhase.reset);
    await controller.reset('new-valid-password');
    expect(controller.phase, SessionPhase.signedOut);
    await controller.login('test@example.invalid', 'new-valid-password');
    expect(controller.access?.id, testOwner);
    await controller.logout();
    expect(controller.access, isNull);
    controller.dispose();
  });

  test('callbacks require the exact verified origin, the intent and one code', () {
    final origin = Uri.parse('https://auth.example.invalid');
    bool check(String raw) => SupabaseAccountGateway.validCallback(
      Uri.parse(raw),
      origin,
      'expected',
    );
    expect(
      check(
        'https://auth.example.invalid/auth/callback?intent=expected&code=one',
      ),
      isTrue,
    );
    for (final invalid in [
      '/auth/callback?intent=expected&code=one',
      'https://another.example.invalid/auth/callback?intent=expected&code=one',
      'http://auth.example.invalid/auth/callback?intent=expected&code=one',
      'https://auth.example.invalid/auth/callback?intent=wrong&code=one',
      'https://auth.example.invalid/auth/callback?intent=expected&code=one&code=two',
      'https://auth.example.invalid/auth/reset?intent=expected&code=one',
      'https://auth.example.invalid/auth/callback?intent=expected&code=one#access_token=invalid',
    ]) {
      expect(check(invalid), isFalse, reason: invalid);
    }
  });

  test('account file and transaction persist drafts, reject wrong UUID and fail closed', () async {
    final tmp = await Directory.systemTemp.createTemp('dayora-db-test');
    final file = File('${tmp.path}/notes.sqlite');
    AccountStore open(String owner) =>
        AccountStore(AccountDatabase(NativeDatabase(file), owner));
    final first = open(testOwner);
    final id = await createNote(first, title: 'Unpublished');
    expect((await first.pending()).single.draft['title'], 'Unpublished');
    await expectLater(
      first.edit(
        const NoteKey('item', 'item', 'missing'),
        'item.create',
        {},
        {},
      ),
      throwsA(isA<Exception>()),
    );
    expect(await first.outstanding(), 1);
    await first.closeScope();
    await expectLater(first.read(NoteKey('note', id)), throwsStateError);
    final bad = open('81000000-0000-4000-8000-000000000002');
    await expectLater(bad.list('note'), throwsA(isA<Object>()));
    await bad.closeScope();
    final restored = open(testOwner);
    expect((await restored.read(NoteKey('note', id)))?['title'], 'Unpublished');
    expect((await restored.pending()).single.key.id, id);
    await restored.closeScope();
    await tmp.delete(recursive: true);
  });

  test('snapshot publishes staged data without discarding local drafts, then applies label retirement', () async {
    final store = AccountStore(
      AccountDatabase(NativeDatabase.memory(), testOwner),
    );
    final local = await createNote(store, title: 'Unpublished');
    const note = 'remote-note';
    const label = 'remote-label';
    bool retirement = false;
    Document scoped(Document data) => {
      'status': 'accepted',
      'account_id': testOwner,
      'epoch': '1',
      ...data,
    };
    Document value(Document fields) => {
      'account_id': testOwner,
      'version': '1',
      ...fields,
    };
    final worker = SyncWorker(store, (name, params) async {
      return switch (name) {
        'sync_state' => scoped({'head': retirement ? '2' : '1', 'floor': '0'}),
        'snapshot_page' => scoped({
          'start': '1',
          'kind': params['p_kind'],
          'more': false,
          'records': switch (params['p_kind']) {
            'note' => [
              value({'note_id': note, 'title': 'Remote'}),
            ],
            'label' => [
              value({'label_id': label, 'name': 'Cloud label'}),
            ],
            'membership' => [
              value({'note_id': note, 'label_id': label, 'linked': true}),
            ],
            _ => [],
          },
        }),
        'pull' => scoped({
          'after': retirement ? '2' : '1',
          'upper': retirement ? '2' : '1',
          'more': false,
          'groups': [
            if (retirement)
              {
                'seq': '2',
                'records': [
                  {
                    'key': {'kind': 'label', 'id': label},
                    'value': {'retired': true, 'version': '2'},
                  },
                  {
                    'key': {'kind': 'label_memberships_retired', 'id': label},
                    'value': {
                      'retired': true,
                      'version': '2',
                      'scope': 'label_memberships',
                    },
                  },
                ],
              },
          ],
        }),
        'mutate' => {'status': 'retryable'},
        _ => throw StateError(name),
      };
    });
    await worker.run();
    expect((await store.read(NoteKey('note', local)))?['title'], 'Unpublished');
    expect((await store.read(const NoteKey('note', note)))?['title'], 'Remote');
    expect(await store.outstanding(), 1);
    expect(await store.list('membership'), hasLength(1));
    retirement = true;
    await worker.run();
    expect(await store.list('membership'), isEmpty);
    expect(await store.list('label'), isEmpty);
    expect((await store.read(NoteKey('note', local)))?['title'], 'Unpublished');
    expect(await store.outstanding(), 1);
    await store.closeScope();
  });

  test(
    'a stale note edit retains both versions for conflict resolution',
    () async {
      final store = AccountStore(
        AccountDatabase(NativeDatabase.memory(), testOwner),
      );
      addTearDown(store.closeScope);
      const note = NoteKey('note', 'shared-note');
      const original = {
        'account_id': testOwner,
        'note_id': 'shared-note',
        'title': 'Original',
        'version': '1',
      };
      const remote = {
        'account_id': testOwner,
        'note_id': 'shared-note',
        'title': 'Other device',
        'version': '2',
      };
      Document scoped(Document fields) => {
        'status': 'accepted',
        'account_id': testOwner,
        'epoch': '1',
        ...fields,
      };
      final worker = SyncWorker(store, (name, params) async {
        return switch (name) {
          'sync_state' => scoped({'head': '1', 'floor': '0'}),
          'snapshot_page' => scoped({
            'start': '1',
            'kind': params['p_kind'],
            'more': false,
            'records': params['p_kind'] == 'note' ? [original] : [],
          }),
          'pull' => scoped({
            'after': '1',
            'upper': '1',
            'more': false,
            'groups': [],
          }),
          'mutate' => {'status': 'conflict'},
          'get_entity' => {'value': remote},
          _ => throw StateError(name),
        };
      });
      await worker.run();
      await store.edit(
        note,
        'note.update',
        {'title': 'Unpublished'},
        {...original, 'title': 'Unpublished'},
      );
      await worker.run();
      expect(worker.status, isNull);
      expect((await store.read(note))?['title'], 'Unpublished');
      final conflict = (await store.conflicts()).single;
      expect(
        decodeDocument(conflict['local']! as String)['title'],
        'Unpublished',
      );
      expect(
        decodeDocument(conflict['remote']! as String)['title'],
        'Other device',
      );
      expect((await store.pending()).single.row['blocked'], 1);
      await worker.run();
      expect(await store.conflicts(), hasLength(1));
    },
  );
}
