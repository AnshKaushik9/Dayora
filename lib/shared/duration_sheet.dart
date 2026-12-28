import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import 'controls.dart';
import 'surface.dart';

String durationLabel(int minutes) => minutes == 0 ? 'Off' : '$minutes minutes';
Future<int?> selectDuration(BuildContext context, bool snooze, int current) =>
    showDaySheet<int>(
      context,
      (sheet) => StatefulBuilder(
        builder: (c, update) {
          final p = c.palette;
          return SheetFrame(
            title: snooze ? 'Snooze duration' : 'Automatic stop duration',
            spacing: 4,
            footer: [
              QuietButton('Cancel', () => Navigator.pop(sheet)),
              ActionButton(
                'Apply',
                () => Navigator.pop(sheet, current),
                pill: true,
              ),
            ],
            children: [
              for (final n in snooze ? [5, 10, 15, 30] : [0, 5, 10, 15, 20, 30])
                Semantics(
                  button: true,
                  selected: n == current,
                  inMutuallyExclusiveGroup: true,
                  child: InkWell(
                    onTap: () => update(() => current = n),
                    borderRadius: Space.control,
                    child: AnimatedContainer(
                      duration: Motion.of(c, Motion.selection),
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: p.selected.withValues(
                          alpha: n == current ? 1 : 0,
                        ),
                        borderRadius: Space.control,
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  n == 0
                                      ? 'Off — Ring until stopped'
                                      : durationLabel(n),
                                  style: Theme.of(c).textTheme.bodyLarge!
                                      .copyWith(
                                        fontWeight: n == current
                                            ? FontWeight.w600
                                            : null,
                                        color: n == current ? p.focus : p.ink,
                                      ),
                                ),
                                if (n == (snooze ? 5 : 0))
                                  Pill(
                                    'Default',
                                    fill: n == current ? p.sheet : null,
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            current == n
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 20,
                            color: current == n ? p.action : p.outline,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
