import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/main.dart' as app;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('bootstrap renders the initial route inside Riverpod', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DayoraApp)),
    );
    final router = container.read(routerProvider);
    expect(router.routeInformationProvider.value.uri.path, '/auth/welcome');
    expect(router.canPop(), isFalse);
    expect(find.bySemanticsLabel('Dayora'), findsOneWidget);
    expect(find.text('Your day, organized.'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.debugShowCheckedModeBanner, isFalse);
    expect(materialApp.theme!.useMaterial3, isTrue);
    expect(tester.takeException(), isNull);

    // The root route cannot pop into an invalid or empty in-app route.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Your day, organized.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [
    const Size(320, 568),
    const Size(1024, 768),
    const Size(320, 240),
  ]) {
    testWidgets('layout fits $size with enlarged text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(const ProviderScope(child: DayoraApp()));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Dayora'), findsOneWidget);
      await tester.ensureVisible(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Create account').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
