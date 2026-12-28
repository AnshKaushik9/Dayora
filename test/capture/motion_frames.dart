// Explicit recording run only: 25 fps frames of real transitions.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture.dart';
import '../support/pages.dart';

void main() {
  prepare();
  testWidgets('record navigation, sheets and controls', (t) async {
    shape(t, const Size(393, 852));
    await seeded(t);
    var frame = 0;
    Future<void> roll(int count) async {
      for (var i = 0; i < count; i++) {
        await t.pump(const Duration(milliseconds: 40));
        await writeFrame(
          t,
          'motion-nav/${(frame++).toString().padLeft(3, '0')}',
        );
      }
    }

    Future<void> tap(Finder f, [int frames = 16]) async {
      await t.tap(f);
      await t.pump();
      await roll(frames);
    }

    await roll(12);
    for (final name in ['notes', 'reminders', 'settings', 'home']) {
      await tap(find.byKey(ValueKey('nav-$name')));
    }
    await tap(find.byKey(const ValueKey('nav-reminders')));
    await tap(find.text('Reminders'));
    await tap(find.text('Study DBMS'), 20);
    await tap(find.text('Priority'), 18);
    await tap(find.text('Low'), 10);
    await tap(find.text('Cancel'), 16);
    await t.binding.handlePopRoute();
    await roll(16);
    await tap(find.byKey(const ValueKey('nav-settings')));
    await tap(find.text('Alarm preferences'), 18);
    await t.binding.handlePopRoute();
    await roll(18);
    expect(t.takeException(), isNull);
  });
}
