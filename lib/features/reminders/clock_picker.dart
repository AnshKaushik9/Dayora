import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/surface.dart';

class AlarmClockPicker extends StatefulWidget {
  const AlarmClockPicker(this.initial, {this.quick = false, super.key});
  final TimeOfDay initial;
  final bool quick;
  @override
  State<AlarmClockPicker> createState() => _ClockState();
}

class _ClockState extends State<AlarmClockPicker> {
  late TimeOfDay value = widget.initial;
  bool minutes = false, keyboard = false;
  final h = TextEditingController(), m = TextEditingController();
  bool get full => MediaQuery.alwaysUse24HourFormatOf(context);
  int get hour => full
      ? value.hour
      : value.hourOfPeriod == 0
      ? 12
      : value.hourOfPeriod;
  String two(int n) => n.toString().padLeft(2, '0');
  @override
  void dispose() {
    h.dispose();
    m.dispose();
    super.dispose();
  }

  bool get valid {
    final a = int.tryParse(h.text), b = int.tryParse(m.text);
    return !keyboard ||
        a != null &&
            b != null &&
            a >= (full ? 0 : 1) &&
            a <= (full ? 23 : 12) &&
            b >= 0 &&
            b < 60;
  }

  void choose(int n, {bool advance = false}) {
    setState(() {
      if (minutes) {
        value = value.replacing(minute: n % 60);
      } else {
        value = value.replacing(
          hour: full ? n % 24 : n % 12 + value.periodOffset,
        );
        minutes = advance;
      }
    });
  }

  void digits() {
    if (!valid) return;
    setState(() {
      if (keyboard) {
        value = TimeOfDay(
          hour: full
              ? int.parse(h.text)
              : int.parse(h.text) % 12 + value.periodOffset,
          minute: int.parse(m.text),
        );
      } else {
        h.text = two(hour);
        m.text = two(value.minute);
      }
      keyboard = !keyboard;
    });
  }

  @override
  Widget build(BuildContext c) {
    final p = c.palette, t = Theme.of(c).textTheme;
    Widget number(bool min) {
      final active = minutes == min;
      return Flexible(
        child: AnimatedContainer(
          duration: Motion.of(c, Motion.selection),
          width: 86,
          height: 68,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? p.selected : p.containerSurface,
            borderRadius: Space.control,
            border: Border.all(
              width: 2,
              color: active ? p.action : p.containerSurface,
            ),
          ),
          child: keyboard
              ? TextField(
                  autofocus: active,
                  controller: min ? m : h,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  maxLength: 2,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: t.headlineLarge!.sized(
                    MediaQuery.sizeOf(context).width < 360 ? 28 : 40,
                    44,
                    FontWeight.w600,
                  ),
                  onChanged: (_) => setState(() {}),
                  onTap: () => setState(() => minutes = min),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    counterText: '',
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                )
              : InkWell(
                  onTap: () => setState(() => minutes = min),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        two(min ? value.minute : hour),
                        maxLines: 1,
                        style: t.headlineLarge!
                            .sized(56, 60, FontWeight.w500)
                            .copyWith(
                              letterSpacing: -2,
                              color: active ? p.action : p.ink,
                            ),
                      ),
                    ),
                  ),
                ),
        ),
      );
    }

    Widget dial(double side) {
      final center = Offset(side / 2, side / 2), radius = side / 2 - 26;
      final inner = !minutes && full && value.hour >= 12;
      final angle =
          (minutes ? value.minute / 60 : value.hour / 12) * 2 * math.pi;
      Offset point(double a, double r) =>
          center + Offset(math.sin(a) * r, -math.cos(a) * r);
      void touch(Offset at, bool advance) {
        final diff = at - center;
        final turn = (math.atan2(diff.dx, -diff.dy) / (math.pi * 2) + 1) % 1;
        choose(
          minutes
              ? (turn * 60).round() % 60
              : (turn * 12).round() % 12 +
                    (full && diff.distance < radius * .8 ? 12 : 0),
          advance: advance,
        );
      }

      final reach = inner ? radius * .6 : radius;
      return GestureDetector(
        // The dial numbers stay individually readable; typing is the alternative.
        excludeFromSemantics: true,
        onTapUp: (d) => touch(d.localPosition, true),
        onPanUpdate: (d) => touch(d.localPosition, false),
        onPanEnd: (_) => setState(() => minutes = true),
        child: Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.containerSurface,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.rotate(
                angle: angle,
                child: Transform.translate(
                  offset: Offset(0, -reach / 2),
                  child: Container(width: 2, height: reach, color: p.action),
                ),
              ),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: p.action,
                  shape: BoxShape.circle,
                ),
              ),
              Positioned(
                left: point(angle, reach).dx - 20,
                top: point(angle, reach).dy - 20,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: p.action,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              for (var i = 0; i < (full && !minutes ? 24 : 12); i++)
                Positioned(
                  left:
                      point(i * math.pi / 6, radius * (i >= 12 ? 0.6 : 1)).dx -
                      20,
                  top:
                      point(i * math.pi / 6, radius * (i >= 12 ? 0.6 : 1)).dy -
                      20,
                  child: Semantics(
                    button: true,
                    onTap: () => choose(minutes ? i * 5 : i, advance: true),
                    child: SizedBox.square(
                      dimension: 40,
                      child: Center(
                        child: Text(
                          minutes
                              ? two(i * 5)
                              : full
                              ? two(i)
                              : i == 0
                              ? '12'
                              : '$i',
                          style: t.labelLarge!.copyWith(
                            color:
                                (minutes
                                    ? value.minute == i * 5
                                    : full
                                    ? value.hour == i
                                    : value.hour % 12 == i)
                                ? p.onAction
                                : p.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    void done(bool details) {
      if (!valid) return;
      if (keyboard) digits();
      Navigator.pop(c, (value, details));
    }

    return Dialog(
      constraints: const BoxConstraints(maxWidth: 360),
      insetPadding: const EdgeInsets.symmetric(horizontal: 30, vertical: 20),
      backgroundColor: p.sheet,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(
                      widthFactor: 1,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        widget.quick ? 'Set alarm' : 'Time',
                        style: t.titleMedium,
                      ),
                    ),
                  ),
                  if (widget.quick)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: p.action,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: valid ? () => done(true) : null,
                      icon: const Icon(Icons.tune, size: 18),
                      label: Text(
                        'More options',
                        style: t.labelMedium!.copyWith(
                          color: p.action,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Row(
                    spacing: 8,
                    children: [
                      number(false),
                      Text(':', style: t.headlineLarge),
                      number(true),
                    ],
                  ),
                ),
                if (!full) ...[
                  Column(
                    children: [
                      for (final period in DayPeriod.values)
                        InkWell(
                          onTap: () => setState(
                            () => value = value.replacing(
                              hour: value.hourOfPeriod + period.index * 12,
                            ),
                          ),
                          child: Container(
                            alignment: Alignment.center,
                            width: 52,
                            height: 34,
                            decoration: BoxDecoration(
                              color: value.period == period
                                  ? p.selected
                                  : p.containerSurface,
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(
                                  period == DayPeriod.am ? 12 : 0,
                                ),
                                bottom: Radius.circular(
                                  period == DayPeriod.pm ? 12 : 0,
                                ),
                              ),
                            ),
                            child: Text(
                              period.name.toUpperCase(),
                              style: t.labelMedium!.copyWith(
                                color: value.period == period
                                    ? p.action
                                    : p.body,
                                fontWeight: value.period == period
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
            if (keyboard)
              Row(
                spacing: 8,
                children: [
                  for (final label in ['Hour', 'Minute'])
                    Flexible(
                      child: SizedBox(
                        width: label == 'Hour' ? 98 : 86,
                        child: Text(
                          label,
                          style: t.labelMedium!.copyWith(
                            color: p.body,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                    ),
                ],
              )
            else
              LayoutBuilder(builder: (_, b) => dial(math.min(b.maxWidth, 232))),
            Builder(
              builder: (c) {
                final input = IconButton(
                  onPressed: valid ? digits : null,
                  tooltip: keyboard ? 'Clock input' : 'Keyboard input',
                  icon: Icon(
                    keyboard ? Icons.schedule : Icons.keyboard_outlined,
                    size: 22,
                  ),
                );
                final cancel = QuietButton('Cancel', () => Navigator.pop(c));
                final apply = FilledButton(
                  onPressed: valid ? () => done(false) : null,
                  child: Text(widget.quick ? 'Set alarm' : 'Apply'),
                );
                if (MediaQuery.sizeOf(c).width < 360 ||
                    MediaQuery.textScalerOf(c).scale(14) > 18) {
                  return Wrap(spacing: 8, children: [input, cancel, apply]);
                }
                return Row(
                  children: [
                    input,
                    const Spacer(),
                    cancel,
                    const SizedBox(width: 8),
                    apply,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
