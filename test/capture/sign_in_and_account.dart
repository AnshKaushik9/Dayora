import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/auth_page.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/account_fixture.dart';
import '../support/capture.dart';

/// Pictures of the sign-in screens and account dialogs, with synthetic
/// data. Run with
/// `flutter test test/capture/sign_in_and_account.dart --dart-define=DAYORA_CAPTURE_ROOT=…`.
void main() {
  setUpAll(() async {
    for (final (name, path) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });

  for (final palette in [Palette.light, Palette.dark]) {
    testWidgets('sign-in screens ${palette.name}', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 852);
      t.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      t.view.viewPadding = const FakeViewPadding(top: 30, bottom: 20);
      addTearDown(t.view.reset);
      Future<SessionController> open(
        AuthView view, {
        void Function(SessionController)? set,
        bool google = true,
      }) async {
        final model = SessionController(_NoGateway(google))
          ..email = 'sample@example.invalid';
        set?.call(model);
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [sessionProvider.overrideWith((ref) => model)],
            child: RepaintBoundary(
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: dayoraTheme(palette),
                home: AuthenticationPage(view),
              ),
            ),
          ),
        );
        await t.pump(const Duration(seconds: 1));
        await loadBrand(t);
        return model;
      }

      final at = 'auth-${palette.name}';
      for (final view in AuthView.values) {
        if (view == AuthView.callback) continue;
        await open(view);
        await snap(t, '$at/${view.name}');
      }
      for (final view in [
        AuthView.welcome,
        AuthView.login,
        AuthView.register,
      ]) {
        await open(view, google: false);
        await snap(t, '$at/email-only-${view.name}');
      }
      for (final (name, view, error) in [
        (
          'login-error',
          AuthView.login,
          'The email address or password is incorrect.',
        ),
        ('verify-error', AuthView.verify, 'This code is wrong or has expired.'),
      ]) {
        await open(view, set: (m) => m.error = error);
        if (view == AuthView.verify) {
          await t.enterText(find.byType(TextFormField), '12345678');
        }
        await snap(t, '$at/$name');
      }
      await open(
        AuthView.login,
        set: (m) => m
          ..busy = true
          ..step = AuthStep.signIn,
      );
      await snap(t, '$at/login-pending');
      await open(
        AuthView.login,
        set: (m) => m
          ..busy = true
          ..step = AuthStep.google,
      );
      await snap(t, '$at/google-pending');
      await open(AuthView.register);
      await t.enterText(find.byType(TextFormField).at(0), 'Casey Example');
      await t.enterText(find.byType(TextFormField).at(1), 'casey');
      await t.ensureVisible(find.text('Create account'));
      await t.tap(find.text('Create account'));
      await t.pump();
      await snap(t, '$at/register-errors');
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('account actions and dialogs', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    t.view.padding = const FakeViewPadding(top: 30, bottom: 20);
    t.view.viewPadding = const FakeViewPadding(top: 30, bottom: 20);
    addTearDown(t.view.reset);
    await startWorkspace(t);
    final scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    scope.read(accountRuntimeProvider)!.session.access = const AccountAccess(
      testOwner,
    );
    scope.read(routerProvider).go('/settings/profile');
    await t.pumpAndSettle();
    for (final look in Appearance.values.skip(1)) {
      scope.read(appearanceProvider.notifier).select(look);
      await t.pumpAndSettle();
      for (final label in ['Sign out', 'Switch account', 'Delete account']) {
        final open = find.text(label).last;
        await t.ensureVisible(open);
        await t.pumpAndSettle();
        if (label == 'Sign out') await snap(t, 'account/${look.name}');
        await t.tap(open);
        await t.pumpAndSettle();
        final name = label.split(' ').first.toLowerCase();
        await snap(t, 'account/${look.name}-$name');
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
      }
    }
  });
}

class _NoGateway implements AuthGateway {
  _NoGateway([this.googleReady = true]);

  @override
  final bool googleReady;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
