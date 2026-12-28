import 'dart:io';
import 'dart:ui' as ui;

import 'package:dayora/shared/brand.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where the pictures go. Another folder: --dart-define=DAYORA_CAPTURE_ROOT=…
const captureRoot = String.fromEnvironment(
  'DAYORA_CAPTURE_ROOT',
  defaultValue: 'build/captures',
);

/// Captures draw real shadows. Goldens keep the test renderer default.
Future<void> snap(WidgetTester t, String name) async {
  debugDisableShadows = false;
  void repaint(RenderObject node) {
    node.markNeedsPaint();
    node.visitChildren(repaint);
  }

  t.binding.renderViews.forEach(repaint);
  await t.pump();
  await t.pump(const Duration(milliseconds: 420));
  await t.pump(const Duration(milliseconds: 220));
  await writeFrame(t, 'actual/$name');
  debugDisableShadows = true;
  t.binding.renderViews.forEach(repaint);
  await t.pump();
}

Future<void> writeFrame(WidgetTester t, String name) async {
  final node = t.renderObject<RenderRepaintBoundary>(
    find.byType(RepaintBoundary).first,
  );
  await t.runAsync(() async {
    final image = await node.toImage(pixelRatio: t.view.devicePixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$captureRoot/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> loadBrand(WidgetTester t) async {
  await t.pump();
  final c = t.element(find.byType(DayoraWordmark).first);
  await t.runAsync(() async {
    await precacheImage(const AssetImage(DayoraWordmark.asset), c);
  });
  await t.pump();
}
