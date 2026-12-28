import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';

/// Matches the approved surface-enter curve.
const enterCurve = Cubic(.2, 0, 0, 1);

/// Fades and lifts [child] into place once, when it first appears.
///
/// The decision to play and the stagger are fixed on first build, so data
/// refreshes and reordering never replay the entrance. Once finished, the
/// effect layers are removed and the child keeps its state.
class Reveal extends StatefulWidget {
  const Reveal({
    required this.child,
    this.order = 0,
    this.play = true,
    super.key,
  });
  final Widget child;
  final int order;
  final bool play;

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> {
  late final bool _play = widget.play;
  late final Duration _delay = Motion.stagger * widget.order.clamp(0, 5);
  final _content = GlobalKey();
  bool _finished = false;

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _content, child: widget.child);
    if (!_play || _finished || MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return child
        .animate(
          onComplete: (_) {
            if (mounted) setState(() => _finished = true);
          },
        )
        .fadeIn(delay: _delay, duration: Motion.content, curve: enterCurve)
        .moveY(
          begin: 8,
          end: 0,
          delay: _delay,
          duration: Motion.content,
          curve: enterCurve,
        );
  }
}

/// Eases [child] up to size each time [trigger] changes while [play] is true.
/// Never plays on first build.
class Pop extends StatefulWidget {
  const Pop({
    required this.trigger,
    required this.child,
    this.play = true,
    super.key,
  });
  final Object? trigger;
  final bool play;
  final Widget child;

  @override
  State<Pop> createState() => _PopState();
}

class _PopState extends State<Pop> {
  int _count = 0;

  @override
  void didUpdateWidget(Pop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger && widget.play) _count++;
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0 || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return widget.child
        .animate(key: ValueKey(_count))
        .scaleXY(
          begin: .8,
          end: 1,
          duration: Motion.selection,
          curve: Curves.easeOut,
        );
  }
}

/// Eases [child] down slightly while a pointer is held on it.
class PressScale extends StatefulWidget {
  const PressScale({required this.child, super.key});
  final Widget child;

  /// Size of anything held down, on every page.
  static const held = .97;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool value) {
    if (_down != value) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: widget.child
          .animate(target: _down ? 1 : 0)
          .scaleXY(
            begin: 1,
            end: PressScale.held,
            duration: Motion.state,
            curve: Curves.easeOut,
          ),
    );
  }
}

class CompletionRing extends StatelessWidget {
  const CompletionRing({
    this.done = false,
    this.soft = false,
    this.clear = false,
    super.key,
  });
  final bool done, soft;

  /// Stronger outline, for a ring that is a button of its own.
  final bool clear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.selection),
      width: soft ? 24 : 20,
      height: soft ? 24 : 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? p.action : p.action.withValues(alpha: 0),
        border: Border.all(
          width: soft && !clear ? 1 : 2,
          color: done
              ? p.action
              : soft && !clear
              ? Color.lerp(p.divider, p.outline, .2)!
              : p.outline,
        ),
      ),
      child: done ? Icon(Icons.check, size: 14, color: p.onAction) : null,
    );
  }
}

/// Weekday pill with the approved selection timing.
class DayDot extends StatelessWidget {
  const DayDot(this.day, this.selected, {super.key});
  final int day;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.selection),
      curve: Curves.easeOut,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: selected ? p.action : p.containerSurface,
      ),
      child: MediaQuery.withNoTextScaling(
        child: Text(
          'MTWTFSS'[day - 1],
          style: Theme.of(context).textTheme.labelMedium!.copyWith(
            color: selected ? p.onAction : p.body,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Keeps a dialog, sheet or menu open while it is still arriving. Otherwise the
/// second of two quick taps lands beside it and closes what the first opened.
/// Its own buttons work at once.
class Arriving extends StatelessWidget {
  const Arriving({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final arrival = ModalRoute.of(context)?.animation;
    if (arrival == null) return child;
    return AnimatedBuilder(
      animation: arrival,
      child: child,
      builder: (_, child) => PopScope<Object?>(
        canPop: arrival.status != AnimationStatus.forward,
        child: child!,
      ),
    );
  }
}

AnimationStyle sheetMotion(BuildContext context) => AnimationStyle(
  duration: Motion.of(context, Motion.sheet),
  reverseDuration: Motion.of(context, Motion.dismiss),
);

/// Material fade through: the old content leaves before the new one arrives.
class FadeThrough extends StatelessWidget {
  const FadeThrough({required this.child, super.key});

  /// Give it a key that changes with the content to be swapped.
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.through),
    switchInCurve: const Interval(.3, 1, curve: enterCurve),
    switchOutCurve: const Interval(.7, 1),
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.topCenter,
      children: [...previous, ?current],
    ),
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: animation.drive(Tween(begin: .96, end: 1.0)),
        child: child,
      ),
    ),
    child: child,
  );
}

/// Page version of [FadeThrough].
Widget fadeThroughPage(
  BuildContext context,
  Animation<double> animation,
  Animation<double> _,
  Widget child,
) => FadeTransition(
  opacity: animation.drive(CurveTween(curve: const Interval(0, .3))),
  child: ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: FadeTransition(
      opacity: animation.drive(CurveTween(curve: const Interval(.3, 1))),
      child: ScaleTransition(
        scale: animation.drive(
          Tween(begin: .94, end: 1.0).chain(CurveTween(curve: enterCurve)),
        ),
        child: child,
      ),
    ),
  ),
);

/// Marks a card that a page can grow out of.
class OriginCard extends StatefulWidget {
  const OriginCard({required this.id, required this.child, super.key});
  final String id;
  final Widget child;

  /// Id of the card that was tapped last. Taken by the page it opens.
  static String? opened;
  static final _cards = <String, State>{};

  static Rect? _rectIn(String id, BuildContext navigator) {
    final card = _cards[id];
    if (card == null || !card.mounted) return null;
    final box = card.context.findRenderObject();
    final area = navigator.findRenderObject();
    if (box is! RenderBox || area is! RenderBox) return null;
    if (!box.attached || !box.hasSize || !area.hasSize) return null;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(area),
      Offset.zero & box.size,
    );
    return rect.overlaps(Offset.zero & area.size) ? rect : null;
  }

  @override
  State<OriginCard> createState() => _OriginCardState();
}

class _OriginCardState extends State<OriginCard> {
  @override
  Widget build(BuildContext context) {
    OriginCard._cards[widget.id] = this;
    return widget.child;
  }

  @override
  void dispose() {
    OriginCard._cards.removeWhere((_, card) => identical(card, this));
    super.dispose();
  }
}

/// Material container transform. The page grows out of its [OriginCard] and
/// returns to where that card is by then. Opened any other way, it uses the
/// ordinary page motion.
class ContainerOpen extends StatefulWidget {
  const ContainerOpen({
    required this.id,
    required this.animation,
    required this.secondary,
    required this.child,
    super.key,
  });
  final String id;
  final Animation<double> animation, secondary;
  final Widget child;

  @override
  State<ContainerOpen> createState() => _ContainerOpenState();
}

class _ContainerOpenState extends State<ContainerOpen> {
  late final bool _grows = OriginCard.opened == widget.id;
  late final _shape = CurvedAnimation(
    parent: widget.animation,
    curve: enterCurve,
    reverseCurve: enterCurve.flipped,
  );
  Rect? _origin;

  @override
  void initState() {
    super.initState();
    if (!_grows) return;
    OriginCard.opened = null;
    _locate();
    widget.animation.addStatusListener(_statusChanged);
  }

  void _locate() =>
      _origin = OriginCard._rectIn(widget.id, Navigator.of(context).context);

  void _statusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse && mounted) setState(_locate);
  }

  @override
  void dispose() {
    if (_grows) widget.animation.removeStatusListener(_statusChanged);
    _shape.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_grows) {
      return Theme.of(context).pageTransitionsTheme.buildTransitions<void>(
        ModalRoute.of(context)! as PageRoute<void>,
        context,
        widget.animation,
        widget.secondary,
        widget.child,
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final full = Offset.zero & box.biggest;
        return AnimatedBuilder(
          animation: _shape,
          child: SizedBox.fromSize(size: full.size, child: widget.child),
          builder: (context, child) {
            final t = _shape.value;
            // Without a card on screen it fades from slightly below full size.
            final from =
                _origin ??
                Rect.fromCenter(
                  center: full.center,
                  width: full.width * .92,
                  height: full.height * .92,
                );
            return Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: .24 * t),
                    ),
                  ),
                ),
                Positioned.fromRect(
                  rect: Rect.lerp(from, full, t)!,
                  child: Opacity(
                    opacity: (t / .3).clamp(0, 1),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12 * (1 - t)),
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
