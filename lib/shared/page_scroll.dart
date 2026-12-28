import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';

/// The one scroll view of a page. Every page pulls, stretches and settles the
/// same way at both ends.
///
/// Android only stretches a view that can be dragged, so a page that is shorter
/// than the screen would not move at all. This one always can, and it fills the
/// screen, so a pull works below the last item too. Menus and sheets keep their
/// own scroll views: a drag there belongs to the sheet.
///
/// With [onRefresh], a pull at the top opens a gap with a spinner instead.
class PageScroll extends StatelessWidget {
  const PageScroll({
    required this.padding,
    required this.child,
    this.onRefresh,
    super.key,
  });
  final EdgeInsets padding;
  final Widget child;
  final RefreshCallback? onRefresh;

  static const physics = AlwaysScrollableScrollPhysics(
    parent: ClampingScrollPhysics(),
  );

  Widget _view(Widget child) => SingleChildScrollView(
    key: const ValueKey('screen-scroll'),
    physics: physics,
    padding: padding,
    child: child,
  );

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: switch (onRefresh) {
      final refresh? => PullToRefresh(
        onRefresh: refresh,
        view: _view,
        child: child,
      ),
      null => _view(child),
    },
  );
}

/// Pull to refresh. The page follows the finger with growing resistance and
/// leaves a gap for the spinner. The page itself never scrolls past its top, so
/// scrolling, flings and the stretch at the bottom are untouched.
class PullToRefresh extends StatefulWidget {
  const PullToRefresh({
    required this.onRefresh,
    required this.view,
    required this.child,
    super.key,
  });
  final RefreshCallback onRefresh;

  /// Builds the scroll view around [child].
  final Widget Function(Widget child) view;
  final Widget child;

  /// The gap that stays open during a refresh, and the pull that starts one.
  static const hold = 56.0, threshold = 72.0;

  /// A refresh is shown for at least the first time, so that it does not flash.
  /// After the second it goes on quietly.
  static const shortest = Duration(milliseconds: 700),
      longest = Duration(seconds: 12);

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh>
    with TickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 320,
  );

  /// The open gap in logical pixels.
  late final _gap = AnimationController.unbounded(vsync: this);
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _physics = _PullPhysics(_drag);
  int _fingers = 0;
  bool _busy = false;

  /// What this touch has done: passed the threshold, or outlived a refresh. It
  /// is felt once, and it starts no second refresh.
  bool _felt = false, _late = false;

  @override
  void dispose() {
    _gap.dispose();
    _spin.dispose();
    super.dispose();
  }

  // The resistance of iOS and Instagram: the first pixels follow the finger
  // closely, later ones less and less.
  static const _firmness = .55;
  double get _room => context.size?.height ?? 800;
  double _gapFor(double travel) =>
      _room * (1 - 1 / (travel * _firmness / _room + 1));
  double _travelFor(double gap) =>
      _room / _firmness * (1 / (1 - math.min(gap / _room, .99)) - 1);

  /// Moves the gap by a finger's [delta] and returns the part that is left for
  /// scrolling.
  double _drag(ScrollMetrics page, double delta) {
    if (_fingers == 0) return delta;
    final open = _gap.value > 0;
    if (delta < 0 && !open) return delta;
    // The page first scrolls to its top.
    final scroll = delta > 0
        ? math.min(delta, page.pixels - page.minScrollExtent)
        : 0.0;
    final travel = _travelFor(math.max(0, _gap.value));
    final next = travel + delta - scroll;
    if (delta - scroll != 0) _gap.value = _gapFor(math.max(0, next));
    if (!_felt && _ready) {
      _felt = true;
      unawaited(HapticFeedback.lightImpact());
    }
    return scroll + math.min(0, next);
  }

  /// Letting go now refreshes the page.
  bool get _ready => !_busy && !_late && _gap.value >= PullToRefresh.threshold;

  void _down(PointerDownEvent _) {
    if (_fingers++ == 0) _felt = _late = false;
  }

  void _up(PointerEvent _) {
    if (_fingers == 0 || --_fingers > 0) return;
    if (_ready) {
      unawaited(_refresh());
    } else {
      // Content that was pushed back over the spinner stays there.
      _settle(_busy && _gap.value > 0 ? PullToRefresh.hold : 0);
    }
  }

  Future<void> _refresh() async {
    _busy = true;
    _spin.repeat();
    _settle(PullToRefresh.hold);
    final shortest = Future<void>.delayed(PullToRefresh.shortest);
    try {
      await widget.onRefresh().timeout(PullToRefresh.longest, onTimeout: () {});
    } catch (error, stack) {
      // The page keeps what it shows.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'dayora',
          context: ErrorDescription('while refreshing a page'),
        ),
      );
    }
    await shortest;
    if (!mounted) return;
    _busy = false;
    _late = true;
    if (_fingers == 0) _settle(0);
  }

  void _settle(double gap) {
    void arrived() {
      if (gap == 0 && !_busy) _spin.stop();
    }

    // Nobody sees a page that was swiped away.
    if (_gap.value == gap ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _gap.value = gap;
      return arrived();
    }
    _gap
        .animateWith(
          ScrollSpringSimulation(
            _spring,
            _gap.value,
            gap,
            0,
            tolerance: const Tolerance(distance: .3, velocity: 8),
          ),
        )
        .then((_) {
          if (mounted) arrived();
        });
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: PullToRefresh.hold,
            child: _Spinner(_gap, _spin),
          ),
          ListenableBuilder(
            listenable: _gap,
            builder: (_, child) => Transform.translate(
              offset: Offset(0, math.max(0, _gap.value)),
              child: child,
            ),
            child: RepaintBoundary(
              child: ScrollConfiguration(
                behavior: behavior.copyWith(
                  physics: _physics.applyTo(behavior.getScrollPhysics(context)),
                ),
                // Lists inside the page keep the normal behaviour.
                child: widget.view(
                  ScrollConfiguration(behavior: behavior, child: widget.child),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hands a finger's movement to the gap before the page scrolls.
class _PullPhysics extends ScrollPhysics {
  const _PullPhysics(this.drag, {super.parent});
  final double Function(ScrollMetrics page, double delta) drag;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(drag, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      drag(position, offset);
}

/// An open ring in the middle of the gap. It grows and turns with the pull and
/// keeps turning during the refresh.
class _Spinner extends StatelessWidget {
  const _Spinner(this.gap, this.spin);
  final Animation<double> gap, spin;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: gap,
    builder: (_, ring) {
      final open = (gap.value / PullToRefresh.hold).clamp(0.0, 1.0);
      if (open == 0) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: PullToRefresh.hold * open,
          child: Center(
            child: Opacity(
              opacity: Curves.easeIn.transform(open),
              child: Transform.scale(scale: open, child: ring),
            ),
          ),
        ),
      );
    },
    child: Semantics(
      label: 'Refreshing',
      child: CustomPaint(
        size: const Size.square(24),
        painter: _Ring(gap, spin, context.palette.action),
      ),
    ),
  );
}

class _Ring extends CustomPainter {
  _Ring(this.gap, this.spin, this.color)
    : super(repaint: Listenable.merge([gap, spin]));
  final Animation<double> gap, spin;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pulled = (gap.value / PullToRefresh.threshold).clamp(0.0, 1.6);
    canvas.drawArc(
      (Offset.zero & size).deflate(1.25),
      2 * math.pi * (pulled * .75 + spin.value - .25),
      2 * math.pi * .78 * math.min(1, pulled + .2),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.color != color;
}

/// The column of a page: safe edges, readable width, and pulling to refresh.
class ScreenColumn extends StatelessWidget {
  const ScreenColumn(
    this.children, {
    this.top = 8,
    this.bottom = 24,
    this.onRefresh,
    super.key,
  });
  final List<Widget> children;
  final double top, bottom;
  final RefreshCallback? onRefresh;
  @override
  Widget build(BuildContext context) => PageScroll(
    onRefresh: onRefresh,
    padding: EdgeInsets.fromLTRB(
      20,
      top,
      20,
      bottom + MediaQuery.paddingOf(context).bottom,
    ),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 728),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}
