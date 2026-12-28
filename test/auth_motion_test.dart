import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/features/auth/auth_motion.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (name, path) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(name)..addFont(rootBundle.load(path))).load();
    }
  });
  for (final reduced in [false, true]) {
    testWidgets('auth reveal, navigation and interruption reduced=$reduced', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(393, 852);
      t.view.padding = const FakeViewPadding(top: 30, bottom: 10);
      addTearDown(t.view.reset);
      t.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final session = SessionController(null);
      addTearDown(session.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWith((ref) => session)],
          child: const DayoraApp(),
        ),
      );
      await loadBrand(t);
      int frame = 0;
      Future<void> advance(int count) async {
        for (int i = 0; i < count; i++) {
          await t.pump(const Duration(milliseconds: 40));
          if (!reduced && const bool.fromEnvironment('RECORD_AUTH')) {
            await writeFrame(
              t,
              'motion/${(frame++).toString().padLeft(3, '0')}',
            );
          }
        }
      }

      await advance(14);
      expect(find.text('Make every day count.'), findsOneWidget);
      await session.start();
      await t.pump();
      await advance(reduced ? 2 : 25);
      expect(find.text('Your day, organized.'), findsOneWidget);
      if (reduced) {
        expect(
          find.descendant(
            of: find.byType(AuthEntrance),
            matching: find.byType(TweenAnimationBuilder<double>),
          ),
          findsNothing,
        );
      }
      await t.tap(find.text('Log in'));
      await t.pump();
      await advance(reduced ? 2 : 22);
      expect(find.text('Welcome back'), findsOneWidget);
      await t.tap(find.text('Create account'));
      await t.pump();
      await advance(reduced ? 2 : 22);
      expect(find.byType(TextFormField), findsNWidgets(4));
      await t.binding.handlePopRoute();
      await t.pump();
      await advance(reduced ? 2 : 22);
      await t.tap(find.byType(TextFormField).first);
      await t.pump();
      t.view.viewInsets = const FakeViewPadding(bottom: 310);
      await advance(5);
      expect(t.takeException(), isNull);
      t.view.viewInsets = FakeViewPadding.zero;
      await t.pumpAndSettle();
      await t.tap(find.text('Create account'));
      await t.pump(const Duration(milliseconds: 45));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      expect(t.takeException(), isNull);
    });
  }
}
