import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/motion.dart';
import '../../shared/page_scroll.dart';
import '../../shared/surface.dart';

class ThemePicker extends StatelessWidget {
  const ThemePicker(this.selected, this.select, {super.key});
  final int selected;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final auto = selected == 0;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ScreenColumn([
          Row(
            children: [
              SizedBox(
                width: 44,
                child: Transform.translate(
                  offset: const Offset(-10, 0),
                  child: IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.maybePop(context),
                    icon: Icon(Icons.arrow_back, size: 22, color: p.ink),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Appearance',
                  style: t.headlineMedium!.sized(24, 30, FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            selected: auto,
            button: true,
            child: PressScale(
              child: InkWell(
                onTap: () => select(0),
                borderRadius: Space.card,
                child: Container(
                  decoration: tileBox(
                    p,
                    radius: 16,
                    fill: auto ? p.selected : p.surface,
                    edge: auto ? p.action : p.divider,
                    stroke: auto ? 2 : 1,
                  ),
                  padding: EdgeInsets.all(auto ? 16 : 17),
                  child: Row(
                    spacing: 12,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.brightness_auto_outlined,
                          color: p.action,
                          size: 20,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text('Follow system', style: t.titleMedium),
                            Text(
                              "Match your device's light or dark mode automatically.",
                              style: t.bodyMedium!.copyWith(color: p.muted),
                            ),
                          ],
                        ),
                      ),
                      Pop(
                        trigger: auto,
                        play: auto,
                        child: Icon(
                          auto
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: auto ? p.action : p.muted,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: Text('Themes', style: t.titleMedium)),
              Expanded(
                child: Text(
                  'Applies immediately',
                  textAlign: TextAlign.end,
                  style: t.bodySmall!.copyWith(color: p.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (c, b) {
              final cols = MediaQuery.textScalerOf(c).scale(13) > 17
                  ? 1
                  : b.maxWidth > 550
                  ? 3
                  : 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (i, q) in Palette.values.indexed)
                    SizedBox(
                      width: (b.maxWidth - 8 * (cols - 1)) / cols,
                      child: Semantics(
                        button: true,
                        selected: selected == i + 1,
                        child: PressScale(
                          child: InkWell(
                            onTap: () => select(i + 1),
                            borderRadius: Space.card,
                            child: Container(
                              decoration: tileBox(
                                p,
                                radius: 16,
                                edge: selected == i + 1 ? p.action : p.divider,
                                stroke: selected == i + 1 ? 2 : 1,
                              ),
                              padding: EdgeInsets.all(
                                selected == i + 1 ? 7 : 8,
                              ),
                              child: Column(
                                spacing: 8,
                                children: [
                                  _Miniature(q),
                                  Row(
                                    spacing: 4,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          q.label,
                                          style: t.titleSmall,
                                        ),
                                      ),
                                      Pop(
                                        trigger: selected == i + 1,
                                        play: selected == i + 1,
                                        child: Icon(
                                          selected == i + 1
                                              ? Icons.check_circle
                                              : Icons.radio_button_unchecked,
                                          size: 18,
                                          color: selected == i + 1
                                              ? p.action
                                              : p.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ]),
      ),
    );
  }
}

class _Miniature extends StatelessWidget {
  const _Miniature(this.p);
  final Palette p;
  @override
  Widget build(BuildContext context) {
    final accent = p.action;
    Widget line(Color color, double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
    );
    return Container(
      height: 96,
      padding: const EdgeInsets.all(8),
      decoration: tileBox(p, fill: p.background, radius: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              line(p.ink.withValues(alpha: .68), 32, 6),
              line(accent, 10, 10),
            ],
          ),
          Row(
            spacing: 4,
            children: [
              for (var i = 0; i < 2; i++)
                Expanded(
                  child: Container(
                    height: 24,
                    padding: const EdgeInsets.all(4),
                    decoration: tileBox(
                      p,
                      radius: 6,
                      fill: i == 1 && p == Palette.pink
                          ? p.secondary
                          : p.surface,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        line(
                          i == 1 && p == Palette.pink
                              ? const Color(0xff225549)
                              : accent,
                          12,
                          4,
                        ),
                        line(p.ink.withValues(alpha: .3), 20, 4),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Container(
            height: 16,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: line(
              p.darkMode ? const Color(0xff292331) : Colors.white,
              24,
              4,
            ),
          ),
          Container(
            height: 10,
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                for (var i = 0; i < 3; i++)
                  line(i == 0 ? accent : p.muted.withValues(alpha: .35), 8, 4),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
