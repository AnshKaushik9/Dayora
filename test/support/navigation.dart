import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/app/shell.dart';
import 'package:dayora/shared/page_scroll.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

ProviderContainer scope(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(DayoraApp)), listen: false);
GoRouter router(WidgetTester t) => scope(t).read(routerProvider);
String path(WidgetTester t) =>
    router(t).routerDelegate.currentConfiguration.uri.path;

/// The address of the page that a finger would touch.
String seen(WidgetTester t) =>
    GoRouterState.of(t.element(find.byType(PageScroll).hitTestable().last))
        .matchedLocation;

/// There, fully opaque and in reach.
bool barShown(WidgetTester t) {
  final bar = find.byType(BranchNavigation).hitTestable();
  if (bar.evaluate().isEmpty) return false;
  var shown = true;
  bar.evaluate().first.visitAncestorElements((e) {
    final w = e.widget;
    if (w is Opacity && w.opacity < 1) shown = false;
    if (w is FadeTransition && w.opacity.value < 1) shown = false;
    return true;
  });
  return shown;
}

Future<void> backGesture(
  WidgetTester t, {
  bool cancel = false,
  Future<void> Function()? meanwhile,
}) async {
  Future<void> send(String method, [Object? args]) =>
      t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
  Map<String, Object> at(double progress) => {
    'touchOffset': [5.0 + progress * 100, 300.0],
    'progress': progress,
    'swipeEdge': 0,
  };
  await send('startBackGesture', at(0));
  await t.pump();
  for (final p in [.2, .4, .6]) {
    await send('updateBackGestureProgress', at(p));
    await t.pump(const Duration(milliseconds: 16));
  }
  await meanwhile?.call();
  await send(cancel ? 'cancelBackGesture' : 'commitBackGesture');
}

Future<void> headerBack(WidgetTester t) => t.tap(
  find
      .byWidgetPredicate(
        (w) => w is Icon && (w.icon?.codePoint == Icons.arrow_back.codePoint),
      )
      .hitTestable()
      .first,
);

const android = TargetPlatformVariant({TargetPlatform.android});
