import 'dart:async';
import 'dart:io';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/app/shell.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/google_identity.dart' show SignInCancelled;
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const first = '81000000-0000-4000-8000-000000000001';
const second = '81000000-0000-4000-8000-000000000002';

/// A server that answers when the test says so.
class SlowGateway implements AuthGateway {
  SlowGateway([this.account]);
  String? account;
  String next = first;
  Duration signIn = const Duration(milliseconds: 60);
  Duration signOut = const Duration(milliseconds: 200);
  Object? refuseSignIn, refuseSignOut;
  int signIns = 0;

  @override
  Stream<void> get changes => const Stream.empty();
  @override
  bool get online => false;
  @override
  bool get googleReady => true;
  @override
  String? get email => 'casey@example.invalid';
  @override
  Future<String?> pendingRecoveryEmail() async => null;
  @override
  Future<AccountAccess?> restore() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final id = account;
    return id == null ? null : AccountAccess(id, online: false);
  }

  Future<void> _enter() async {
    signIns++;
    await Future<void>.delayed(signIn);
    if (refuseSignIn case final refused?) throw refused;
    account = next;
  }

  @override
  Future<void> login(String email, String password) => _enter();
  @override
  Future<void> google() => _enter();
  @override
  Future<void> logout() async {
    await Future<void>.delayed(signOut);
    if (refuseSignOut case final refused?) throw refused;
    account = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Accounts with one note and a theme of their own.
class SlowStorage implements AccountDatabaseFactory {
  SlowStorage(this.themes);
  final Map<String, String> themes;
  final _open = <String, AccountDatabase>{};
  bool broken = false;

  @override
  Future<AccountDatabase> open(String project, String owner) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (broken) throw const FileSystemException('disk');
    final db = AccountDatabase(NativeDatabase.memory(), owner);
    final store = AccountStore(db);
    await createNote(
      store,
      id: owner.replaceFirst('81', '91'),
      title: 'Private note of $owner',
      kind: 'text',
    );
    if (themes[owner] case final theme?) {
      await store.edit(
        const NoteKey('preferences', ''),
        'preferences.update',
        {'appearance': theme},
        {'appearance': theme},
      );
    }
    return _open[owner] = db;
  }

  @override
  Future<void> erase(String project, String owner) async {}
  @override
  Future<void> forget(String project, String owner) async {}
  @override
  Future<Directory?> images(String project, String owner) async => null;
}

typedef Frame = ({
  bool splash,
  bool form,
  bool shell,
  bool bar,
  bool store,
  String private,
  Palette? shellTheme,
  Palette page,
});

class Rig {
  Rig(this.t, this.gateway, {Map<String, String>? themes, this.first})
    : storage = SlowStorage(themes ?? const {}) {
    session = SessionController(gateway);
    runtime = AccountRuntime(session, null, storage);
  }
  final WidgetTester t;
  final SlowGateway gateway;
  final SlowStorage storage;
  final Appearance? first;
  late final SessionController session;
  late final AccountRuntime runtime;
  late final ProviderContainer scope;

  Future<void> start() async {
    scope = ProviderContainer(
      overrides: [
        sessionProvider.overrideWithValue(session),
        accountRuntimeProvider.overrideWithValue(runtime),
        if (first case final look?)
          firstAppearanceProvider.overrideWithValue(look),
      ],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: const RepaintBoundary(child: DayoraApp()),
      ),
    );
    unawaited(session.start());
  }

  Future<void> end() async {
    await t.pumpWidget(const SizedBox());
    scope.dispose();
    runtime.dispose();
    session.dispose();
    await t.pump(const Duration(seconds: 1));
  }

  Frame look() {
    final shell = find.byType(DayoraShell).evaluate().firstOrNull;
    return (
      splash: find.text('Make every day count.').evaluate().isNotEmpty,
      form: find.byType(TextFormField).evaluate().isNotEmpty,
      shell: shell != null,
      bar: find.byType(BranchNavigation).evaluate().isNotEmpty,
      store: runtime.store != null,
      private: [
        for (final e in find.textContaining('Private note').evaluate())
          (e.widget as Text).data ?? '',
      ].join(),
      shellTheme: shell?.palette,
      page: t.element(find.byType(Navigator).first).palette,
    );
  }

  /// Every frame of the next [time].
  Future<List<Frame>> watch([
    Duration time = const Duration(milliseconds: 1500),
  ]) async {
    final seen = <Frame>[];
    for (var at = Duration.zero; at < time; at += _frame) {
      await t.pump(_frame);
      expect(t.takeException(), isNull);
      seen.add(look());
    }
    return seen;
  }

  static const _frame = Duration(milliseconds: 16);
}

void main() {
  Future<Rig> open(
    WidgetTester t, {
    String? account,
    Map<String, String> themes = const {first: 'system_dark'},
    Appearance? look,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    final rig = Rig(t, SlowGateway(account), themes: themes, first: look);
    await rig.start();
    return rig;
  }

  /// A page of the workspace is only drawn with its account and its theme.
  void complete(List<Frame> frames, Palette theme) {
    for (final (i, frame) in frames.indexed) {
      if (frame.shell) {
        expect(frame.store, isTrue, reason: 'empty workspace in frame $i');
        expect(frame.shellTheme, theme, reason: 'theme in frame $i');
      }
      expect(
        frame.shell || frame.splash || frame.form,
        isTrue,
        reason: 'nothing in frame $i',
      );
    }
  }

  testWidgets('a start shows the logo, then the whole workspace', (t) async {
    final rig = await open(t, account: first, look: Appearance.dark);
    final frames = await rig.watch();
    complete(frames, Palette.dark);
    expect(frames.where((f) => f.form), isEmpty);
    // The logo already has the colours of the account.
    expect(frames.map((f) => f.page).toSet(), {Palette.dark});
    expect(frames.last.bar, isTrue);
    expect(frames.last.splash, isFalse);
    await rig.end();
  });

  testWidgets('without a remembered theme only the logo changes it', (t) async {
    final rig = await open(t, account: first);
    complete(await rig.watch(), Palette.dark);
    await rig.end();
  });

  testWidgets('the form stays until the workspace can be drawn', (t) async {
    final rig = await open(t);
    await rig.watch();
    await t.tap(find.text('Log in'));
    await rig.watch();
    await t.enterText(find.byType(TextFormField).at(0), 'casey@example.com');
    await t.enterText(find.byType(TextFormField).at(1), 'a good password');
    await t.tap(find.text('Log in'));
    await t.pump();
    final colours = find.byType(TextFormField);
    final before = t.getRect(colours.at(0));
    expect(find.bySemanticsLabel('Log in. Loading…'), findsOneWidget);
    // A second tap sends nothing.
    await t.tapAt(t.getCenter(find.bySemanticsLabel('Log in. Loading…')));
    await t.pump(const Duration(milliseconds: 20));
    expect(t.getRect(colours.at(0)), before);
    final frames = await rig.watch();
    expect(rig.gateway.signIns, 1);
    complete(frames, Palette.dark);
    expect(frames.where((f) => f.splash), isEmpty);
    expect(frames.last.bar, isTrue);
    expect(frames.last.form, isFalse);
    await rig.end();
  });

  testWidgets('signing out leaves nothing private for a single frame', (
    t,
  ) async {
    final rig = await open(t, account: first, look: Appearance.dark);
    await rig.watch();
    rig.scope.read(routerProvider).go('/notes');
    await rig.watch();
    expect(rig.look().private, contains(first));
    unawaited(rig.session.logout());
    final frames = await rig.watch();
    for (final (i, frame) in frames.indexed) {
      expect(frame.private, isEmpty, reason: 'note in frame $i');
      expect(frame.bar, isFalse, reason: 'navigation in frame $i');
    }
    expect(find.text('Your day, organized.'), findsOneWidget);
    expect(frames.last.page, Palette.light);
    await rig.end();
  });

  testWidgets('another account never shows the one before', (t) async {
    final rig = await open(
      t,
      account: first,
      look: Appearance.dark,
      themes: const {first: 'system_dark', second: 'raspberry_mint'},
    );
    await rig.watch();
    rig.scope.read(routerProvider).go('/notes');
    await rig.watch();
    unawaited(rig.session.logout(switching: true));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    // Signing in at once waits for the end of the first account.
    rig.gateway.next = second;
    unawaited(rig.session.login('other@example.com', 'a good password'));
    final frames = await rig.watch(const Duration(seconds: 2));
    expect(rig.gateway.signIns, 1);
    expect(frames.where((f) => f.private.contains(first)), isEmpty);
    complete(frames.skipWhile((f) => !f.form).toList(), Palette.pink);
    expect(frames.last.shellTheme, Palette.pink);
    rig.scope.read(routerProvider).go('/notes');
    await rig.watch();
    expect(rig.look().private, contains(second));
    await rig.end();
  });

  testWidgets('credentials that stay behind stop the next sign-in', (t) async {
    final rig = await open(t, account: first);
    await rig.watch();
    rig.gateway.refuseSignOut = const FileSystemException('keystore');
    unawaited(rig.session.logout());
    await t.pump();
    unawaited(rig.session.login('other@example.com', 'a good password'));
    await rig.watch();
    expect(rig.gateway.signIns, 0);
    expect(rig.session.signedIn, isFalse);
    expect(
      find.textContaining('Couldn’t remove your sign-in from this device'),
      findsOneWidget,
    );
    await rig.end();
  });

  testWidgets('storage that cannot be opened offers another attempt', (
    t,
  ) async {
    final rig = await open(t, account: first);
    rig.storage.broken = true;
    await rig.watch();
    expect(find.textContaining('Couldn’t open your workspace'), findsWidgets);
    rig.storage.broken = false;
    await t.tap(find.text('Retry').first);
    await rig.watch();
    expect(rig.runtime.store, isNotNull);
    expect(rig.look().bar, isTrue);
    await rig.end();
  });

  testWidgets('Google: pending, closed, refused and accepted', (t) async {
    final rig = await open(t);
    await rig.watch();
    final button = find.text('Continue with Google');
    final place = t.getRect(button);
    rig.gateway.refuseSignIn = const SignInCancelled();
    await t.tap(button);
    await t.tap(button, warnIfMissed: false);
    await t.pump();
    expect(
      find.bySemanticsLabel('Continue with Google. Loading…'),
      findsOneWidget,
    );
    await rig.watch();
    expect(rig.gateway.signIns, 1);
    expect(rig.session.error, isNull);
    expect(t.getRect(button), place);

    rig.gateway.refuseSignIn = const AuthNotice('Google is not reachable.');
    await t.tap(button);
    await rig.watch();
    expect(find.text('Google is not reachable.'), findsOneWidget);

    rig.gateway.refuseSignIn = null;
    await t.ensureVisible(button);
    await t.pump();
    await t.tap(button);
    final frames = await rig.watch();
    expect(find.text('Google is not reachable.'), findsNothing);
    expect(frames.last.bar, isTrue);
    expect(frames.where((f) => f.shell && !f.store), isEmpty);
    await rig.end();
  });

  test('Android hands over the theme of the last account', () {
    expect(LastAppearance.from(['lemon']), Appearance.lemon);
    // Nothing kept yet, or something this version does not know.
    expect(LastAppearance.from([]), Appearance.system);
    expect(LastAppearance.from(['unknown']), Appearance.system);
  });
}
