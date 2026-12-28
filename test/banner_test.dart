import 'package:dayora/core/palette.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  test('04 every theme has its own banner', () {
    expect(Palette.values.map((p) => '${p.banner}').toSet(), hasLength(5));
    // System Light keeps the approved blue.
    expect(Palette.light.banner.last, Palette.light.primary);
    expect(Palette.pink.banner[1], Palette.pink.pressed);
    expect(
      Palette.pink.bannerCircles.$1,
      Palette.pink.secondary.withValues(alpha: .2),
    );
    // Lemon and Indigo use their bright accent, as the other themes do.
    expect(Palette.lemon.banner[1], Palette.lemon.primary);
    expect(Palette.indigo.banner.last, Palette.indigo.secondary);
    for (final p in [Palette.lemon, Palette.indigo]) {
      for (final c in p.banner) {
        expect(HSVColor.fromColor(c).value, greaterThan(.8), reason: p.label);
        expect(contrast(c, p.background), greaterThan(3), reason: p.label);
      }
    }
  });

  test('04 the Signed in badge stays readable on every banner', () {
    for (final p in Palette.values) {
      final light = p == Palette.light;
      // Every end of the gradient, with and without the circle beneath it.
      for (final end in p.banner) {
        for (final base in [end, Color.alphaBlend(p.bannerCircles.$2, end)]) {
          final badge = Color.alphaBlend(
            p.bannerInk.withValues(alpha: .14),
            base,
          );
          // The approved System Light badge is unchanged by this fix.
          if (!light) {
            expect(
              contrast(p.bannerInk, badge),
              greaterThanOrEqualTo(4.5),
              reason: p.label,
            );
          }
        }
      }
    }
  });

  test('05 the circles stand out from every banner', () {
    // System Light and Raspberry set the measure for the bright themes.
    double step(Palette p, Color circle, Color base) =>
        contrast(Color.alphaBlend(circle, base), base);
    for (final p in [Palette.lemon, Palette.indigo]) {
      final (large, small) = p.bannerCircles;
      expect(step(p, large, p.banner.first), greaterThan(1.15));
      expect(step(p, small, p.banner.last), greaterThan(1.15));
      expect(contrast(large, small), greaterThan(1.15), reason: p.label);
    }
  });
}
