import 'dart:io';

import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/shared/brand.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the transparent wordmark retains original dimensions', () async {
    final bytes = await rootBundle.load(DayoraWordmark.asset);
    expect(bytes.getUint32(16), 1600);
    expect(bytes.getUint32(20), 441);
  });

  testWidgets('wordmark scales and announces Dayora in all five palettes', (
    tester,
  ) async {
    const accents = [
      0xff4263eb,
      0xff91a7ff,
      0xffc2185b,
      0xffefff4f,
      0xffffce6b,
    ];
    const inks = [0xff191c1e, 0xfff3f4f6, 0xff241b20, 0xfff8fafc, 0xffffffff];
    for (final (index, palette) in Palette.values.indexed) {
      await tester.pumpWidget(
        MaterialApp(
          theme: dayoraTheme(palette),
          home: const Scaffold(body: Center(child: DayoraWordmark(width: 100))),
        ),
      );
      await tester.pumpAndSettle();
      final wordmark = find.bySemanticsLabel('Dayora');
      expect(wordmark, findsOneWidget);
      expect(tester.getSize(wordmark).width, 100);
      expect(tester.getSize(wordmark).aspectRatio, closeTo(1600 / 441, .01));
      final rendered = tester.element(find.byType(DayoraWordmark)).palette;
      expect(rendered.brand.toARGB32(), accents[index]);
      expect(rendered.ink.toARGB32(), inks[index]);
    }
  });

  test('one app icon for every launcher, independent of the theme', () {
    const res = 'android/app/src/main/res';
    String read(String path) => File(path).readAsStringSync();
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect('android:icon='.allMatches(manifest), hasLength(1));
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
    expect(manifest, contains('android:roundIcon="@mipmap/ic_launcher_round"'));
    expect(manifest, isNot(contains('activity-alias')));

    for (final name in ['ic_launcher', 'ic_launcher_round']) {
      final adaptive = read('$res/mipmap-anydpi/$name.xml');
      expect(adaptive, contains('@mipmap/ic_launcher_background'));
      expect(adaptive, contains('@mipmap/ic_launcher_foreground'));
    }
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(
        Directory('$res/mipmap-$density')
            .listSync()
            .map((file) => file.uri.pathSegments.last)
            .toSet(),
        {
          'ic_launcher.webp',
          'ic_launcher_background.webp',
          'ic_launcher_foreground.webp',
          'ic_launcher_round.webp',
        },
        reason: density,
      );
    }
    // A <bitmap> with an adaptive icon ends the app at its start up to Android 11.
    expect(
      read('$res/drawable/launch_background.xml'),
      isNot(contains('<bitmap')),
    );
    for (final folder in Directory(res).listSync().whereType<Directory>()) {
      for (final file in folder.listSync().whereType<File>()) {
        if (!file.path.endsWith('styles.xml')) continue;
        expect(
          file.readAsStringSync(),
          isNot(contains('windowSplashScreenAnimatedIcon')),
          reason: 'the splash screen shows the app icon itself: ${file.path}',
        );
      }
    }
  });
}
