import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/auth/auth_motion.dart';
import 'package:dayora/features/auth/auth_page.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/shared/brand.dart';
import 'package:dayora/shared/controls.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Gateway implements AuthGateway {
  _Gateway([this.googleReady = true]);

  @override
  final bool googleReady;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const forms = [
  AuthView.login,
  AuthView.register,
  AuthView.verify,
  AuthView.forgot,
  AuthView.recover,
  AuthView.reset,
];

void main() {
  setUpAll(() async {
    for (final (name, path) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });

  void phone(WidgetTester t, [Size size = const Size(393, 852)]) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    t.view.padding = const FakeViewPadding(top: 30, bottom: 20);
    t.view.viewPadding = const FakeViewPadding(top: 30, bottom: 20);
    addTearDown(t.view.reset);
  }

  Future<SessionController> show(
    WidgetTester t,
    AuthView view, {
    Palette palette = Palette.light,
    void Function(SessionController)? set,
    bool google = true,
  }) async {
    final model = SessionController(_Gateway(google))
      ..email = 'casey@example.com';
    addTearDown(model.dispose);
    set?.call(model);
    await t.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [sessionProvider.overrideWithValue(model)],
        child: MaterialApp(
          theme: dayoraTheme(palette),
          home: AuthenticationPage(view),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    return model;
  }

  void change(SessionController model, void Function() how) {
    how();
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    model.notifyListeners();
  }

  testWidgets('every field and main button has the same height', (t) async {
    phone(t);
    final heights = <double>{};
    for (final view in forms) {
      await show(t, view);
      for (final e in find.byType(InputDecorator).evaluate()) {
        final box = find.descendant(
          of: find.byWidget(e.widget),
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_BorderContainer',
          ),
        );
        heights.add(t.getSize(box.first).height);
      }
      for (final e in find.byType(ActionButton).evaluate()) {
        if ((e.widget as ActionButton).hero) {
          heights.add(t.getSize(find.byWidget(e.widget)).height);
        }
      }
    }
    expect(heights, {54.0});
  });

  testWidgets('a label stays readable above what was typed', (t) async {
    phone(t);
    await show(t, AuthView.login);
    await t.enterText(find.byType(TextFormField).at(1), 'secret words');
    await t.pumpAndSettle();
    for (final (label, at) in [('Email', 0), ('Password', 1)]) {
      final field = t.getRect(find.byType(EditableText).at(at));
      final name = t.getRect(find.text(label));
      expect(name.bottom, lessThanOrEqualTo(field.top + 2), reason: label);
    }
  });

  testWidgets('an answer appears below the button and moves no field', (
    t,
  ) async {
    phone(t);
    for (final view in forms) {
      final model = await show(t, view);
      List<Rect> places() => [
        for (var i = 0; i < find.byType(EditableText).evaluate().length; i++)
          t.getRect(find.byType(EditableText).at(i)),
        t.getRect(find.byType(ActionButton).first),
      ];
      final before = places();
      change(model, () => model.error = 'It did not work.');
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(places(), before, reason: '${view.name} frame $i');
      }
      final notice = t.getRect(find.text('It did not work.'));
      expect(notice.top, greaterThan(before.last.bottom), reason: view.name);
      change(model, () => model.error = null);
      await t.pumpAndSettle();
      expect(places(), before, reason: view.name);
    }
  });

  testWidgets('waiting changes nothing but the button that was used', (
    t,
  ) async {
    phone(t);
    final model = await show(t, AuthView.login);
    List<Object?> look() => [
      for (final e in find.byType(ActionButton).evaluate())
        t
            .widget<TextButton>(
              find.descendant(
                of: find.byWidget(e.widget),
                matching: find.byType(TextButton),
              ),
            )
            .style!
            .backgroundColor!
            .resolve({}),
      for (final e in find.byType(TextField).evaluate())
        (e.widget as TextField).enabled,
    ];
    final before = look();
    final size = t.getSize(find.byType(ActionButton).first);
    change(model, () {
      model
        ..busy = true
        ..step = AuthStep.signIn;
    });
    await t.pump(const Duration(milliseconds: 200));
    expect(look(), before);
    expect(t.getSize(find.byType(ActionButton).first), size);
    expect(find.byType(Spinner), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    // The page does not listen meanwhile.
    await t.tap(find.text('Forgot password?'), warnIfMissed: false);
    await t.tap(find.text('Back'));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.takeException(), isNull);
    expect(find.text('Welcome back'), findsOneWidget);
    // While an account is being removed after signing out, nothing waits.
    change(model, () => model.step = null);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byType(Spinner), findsNothing);
    expect(look(), before);
  });

  testWidgets('a build without Google shows no trace of it', (t) async {
    for (final size in const [Size(393, 852), Size(320, 568)]) {
      phone(t, size);
      for (final (view, button) in [
        (AuthView.welcome, null),
        (AuthView.login, 'Log in'),
        (AuthView.register, 'Create account'),
      ]) {
        await show(t, view);
        expect(find.byType(Divider), findsNWidgets(2), reason: view.name);
        final width = t.getRect(find.byType(ActionButton).first);
        await show(t, view, google: false);
        expect(find.textContaining('Google'), findsNothing, reason: view.name);
        expect(find.text('or continue with'), findsNothing);
        expect(find.byType(Divider), findsNothing);
        // What stays keeps its size and stays centred.
        final rest = t.getRect(find.byType(ActionButton).first);
        expect((rest.left, rest.right), (width.left, width.right));
        expect(rest.center.dx, moreOrLessEquals(size.width / 2));
        if (button != null) {
          expect(find.widgetWithText(ActionButton, button), findsOneWidget);
        }
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets('an error takes the place of the advice', (t) async {
    phone(t);
    await show(t, AuthView.reset);
    expect(find.text('Use at least 12 characters.'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, 'short');
    await t.pump();
    expect(find.text('7 more characters needed.'), findsOneWidget);
    final button = find.text('Update password');
    final place = t.getRect(find.byType(EditableText).at(1));
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('7 more characters needed.'), findsNothing);
    expect(find.text('Use at least 12 characters.'), findsOneWidget);
    expect(t.getRect(find.byType(EditableText).at(1)), place);
  });

  testWidgets('a pasted code loses its spaces', (t) async {
    phone(t);
    await show(t, AuthView.verify);
    await t.enterText(find.byType(TextFormField), ' 1234 5678\n');
    expect(
      t.widget<EditableText>(find.byType(EditableText)).controller.text,
      '12345678',
    );
  });

  testWidgets('the keyboard moves the view, not the page', (t) async {
    phone(t);
    for (final view in forms) {
      await show(t, view);
      final page = find.descendant(
        of: find.byKey(const ValueKey('auth-scroll')),
        matching: find.byType(ConstrainedBox),
      );
      final size = t.getSize(page.first);
      await t.showKeyboard(find.byType(TextFormField).last);
      for (var inset = 0.0; inset <= 320; inset += 40) {
        t.view.viewInsets = FakeViewPadding(bottom: inset);
        t.view.padding = FakeViewPadding(top: 30, bottom: inset > 0 ? 0 : 20);
        await t.pump(const Duration(milliseconds: 16));
        expect(t.getSize(page.first), size, reason: view.name);
      }
      await t.pumpAndSettle();
      // The field and the start of what follows are above the keyboard.
      final field = t.getRect(find.byType(EditableText).last);
      expect(field.bottom, lessThan(852 - 320 - 40), reason: view.name);
      expect(field.top, greaterThan(30), reason: view.name);
      t.view.viewInsets = FakeViewPadding.zero;
      t.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      await t.pumpAndSettle();
    }
  });

  testWidgets('what two pages share stays in place while they change', (
    t,
  ) async {
    phone(t);
    final model = SessionController(null);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith((ref) {
            ref.onDispose(model.dispose);
            return model;
          }),
        ],
        child: const DayoraApp(),
      ),
    );
    await model.start();
    await t.pumpAndSettle();
    await t.tap(find.text('Log in'));
    await t.pumpAndSettle();
    final logo = t.getRect(find.byType(DayoraWordmark).last);
    await t.tap(find.text('Create account'));
    var frames = 0;
    for (; frames < 40; frames++) {
      await t.pump(const Duration(milliseconds: 16));
      for (final e in find.byType(DayoraWordmark).evaluate()) {
        final box = e.renderObject! as RenderBox;
        expect(box.localToGlobal(Offset.zero), logo.topLeft);
      }
      if (find.text('Welcome back').evaluate().isEmpty) break;
    }
    // One movement of 240 ms, not two after each other.
    expect(frames * 16, lessThanOrEqualTo(272));
    expect(find.text('Create your account'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('without animations every change is there at once', (t) async {
    phone(t);
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final model = await show(t, AuthView.login);
    change(model, () => model.error = 'It did not work.');
    await t.pump();
    final at = t.getRect(find.text('It did not work.'));
    await t.pump(const Duration(milliseconds: 80));
    expect(t.getRect(find.text('It did not work.')), at);
    expect(find.byType(AnimatedSize), findsNothing);
    for (final e in find.byType(AuthArrival).evaluate()) {
      final arrival = e.widget as AuthArrival;
      Element? inner;
      e.visitChildren((child) => inner = child);
      expect(inner!.widget, same(arrival.child));
    }
  });

  testWidgets('targets and names suit a screen reader', (t) async {
    phone(t);
    final handle = t.ensureSemantics();
    for (final palette in [Palette.light, Palette.dark]) {
      for (final view in forms) {
        await show(t, view, palette: palette);
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      }
    }
    await show(t, AuthView.login);
    final email = t.getSemantics(find.byType(EditableText).first);
    expect(email.label, contains('Email'));
    expect(email.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });
}
