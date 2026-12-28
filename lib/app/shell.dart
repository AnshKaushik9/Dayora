import 'package:flutter/gestures.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';

import '../shared/layout.dart';
import '../shared/motion.dart';
import '../shared/tab_pages.dart';
import 'destinations.dart';

/// Bottom bar and the five main pages. A sideways swipe moves between them and
/// follows the finger. The route changes once a page has arrived.
class DayoraShell extends StatefulWidget {
  const DayoraShell(
    this.shell, {
    required this.fullScreen,
    required this.uri,
    super.key,
  });
  final StatefulNavigationShell shell;
  final bool fullScreen;
  final Uri uri;

  @override
  State<DayoraShell> createState() => _DayoraShellState();
}

class _DayoraShellState extends State<DayoraShell>
    with TickerProviderStateMixin {
  /// The same spring as Flutter's own page view.
  static final _spring = SpringDescription.withDampingRatio(
    mass: .5,
    stiffness: 100,
    ratio: 1.1,
  );

  /// Slower than this, the nearest page wins. In logical pixels per second.
  static const _fling = 300.0;

  /// Alarms or Reminders, whichever was open last.
  MainPage _hub = MainPage.alarms;

  /// A sheet is open above Alarms and Reminders.
  bool _hubCovered = false;
  late MainPage _page = _routed();
  late final _current = ValueNotifier(_page);
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: _page.index.toDouble(),
  );
  late final _fade = AnimationController(
    vsync: this,
    duration: Motion.content,
    value: 1,
  );
  late final _opacity = _fade.drive(
    Tween(begin: .35, end: 1.0).chain(CurveTween(curve: Curves.easeOut)),
  );
  double _least = 0, _most = 0;

  /// The page the route asks for.
  MainPage _routed() {
    final branch = widget.shell.currentIndex;
    if (branch != Destination.reminders.index) {
      return MainPage.values.firstWhere((p) => p.branch == branch);
    }
    _hubCovered = widget.uri.path != Destination.reminders.path;
    final show =
        widget.uri.queryParameters['show'] ??
        switch (widget.uri.path) {
          '/reminders/new' => 'reminders',
          '/reminders/alarm/new' => 'alarms',
          _ => null,
        };
    // Back from Reminder activity keeps that page's own `show`, for example
    // `missed`. It says nothing about the two lists, so the open one stays.
    return _hub = switch (show) {
      'reminders' => MainPage.reminders,
      'alarms' => MainPage.alarms,
      _ => _hub,
    };
  }

  @override
  void didUpdateWidget(DayoraShell old) {
    super.didUpdateWidget(old);
    final next = _routed();
    // A page that opens during a swipe ends it, or it would stay out of place.
    final covered = widget.fullScreen && !old.fullScreen;
    if (!covered &&
        next == _page &&
        (_current.value == _page || widget.uri == old.uri)) {
      return;
    }
    // Opened by the bar, a button or a notification, not by a swipe.
    final other = next.branch != _page.branch;
    _page = next;
    _position.value = next.index.toDouble();
    _current.value = next;
    if (other && !MediaQuery.disableAnimationsOf(context)) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _fade.dispose();
    _current.dispose();
    super.dispose();
  }

  /// A tap on the bar.
  void _select(Destination to) {
    if (_current.value.branch == to.index) return;
    if (widget.shell.currentIndex == to.index) return _settle(_page);
    widget.shell.goBranch(to.index);
  }

  void _dragStart(DragStartDetails _) {
    FocusManager.instance.primaryFocus?.unfocus();
    _position.stop();
    // One page at a time, also when a moving page is caught.
    final at = _position.value.round();
    _least = (at - 1).clamp(0, MainPage.values.length - 1).toDouble();
    _most = (at + 1).clamp(0, MainPage.values.length - 1).toDouble();
  }

  /// Pages per logical pixel in reading direction.
  double get _scale =>
      (Directionality.of(context) == TextDirection.ltr ? -1 : 1) /
      (_body.currentContext?.size?.width ?? MediaQuery.sizeOf(context).width);
  final _body = GlobalKey();

  void _drag(DragUpdateDetails move) {
    _position.value = (_position.value + move.delta.dx * _scale).clamp(
      _least,
      _most,
    );
    _current.value = MainPage.values[_position.value.round()];
  }

  void _dragEnd(DragEndDetails end) {
    final speed = end.velocity.pixelsPerSecond.dx;
    final at = _position.value;
    final page = speed.abs() < _fling
        ? at.round()
        : speed * _scale > 0
        ? at.ceil()
        : at.floor();
    _settle(MainPage.values[page], speed * _scale);
  }

  void _settle(MainPage to, [double speed = 0]) {
    _current.value = to;
    final end = to.index.toDouble();
    if (MediaQuery.disableAnimationsOf(context) || _position.value == end) {
      _position.value = end;
      return _arrive(to);
    }
    _position
        .animateWith(
          ScrollSpringSimulation(
            _spring,
            _position.value,
            end,
            speed,
            tolerance: const Tolerance(distance: .002, velocity: .02),
          ),
        )
        .then((_) {
          if (mounted) _arrive(to);
        });
  }

  void _arrive(MainPage page) {
    if (page == _page) return;
    final other = page.branch != _page.branch;
    _page = page;
    if (page.branch != Destination.reminders.index) {
      return widget.shell.goBranch(page.branch);
    }
    _hub = page;
    if (!_hubCovered) {
      GoRouter.of(context).go('/reminders?show=${page.name}');
    } else if (other) {
      widget.shell.goBranch(page.branch);
    }
  }

  @override
  Widget build(BuildContext context) {
    final window = Window.of(context);
    final compact = window == Window.compact;
    final nav = ValueListenableBuilder(
      valueListenable: _current,
      builder: (_, page, _) =>
          BranchNavigation(Destination.values[page.branch], _select, window),
    );
    final still = widget.fullScreen;
    // Keep the navigator at the same location in the tree through all resizes.
    return TabPages(
      position: _position,
      current: _current,
      open: _settle,
      child: ValueListenableBuilder(
        valueListenable: _current,
        builder: (_, page, child) => PopScope<Object?>(
          canPop: page == MainPage.home,
          onPopInvokedWithResult: (popped, result) {
            if (!popped) _select(Destination.home);
          },
          child: child!,
        ),
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          // Pages scroll beneath the floating bar and pad themselves for it.
          extendBody: true,
          bottomNavigationBar: compact && !widget.fullScreen
              ? _NavReturn(child: nav)
              : null,
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact && !widget.fullScreen) nav,
              Expanded(
                key: const ValueKey('branches'),
                child: RawGestureDetector(
                  key: _body,
                  excludeFromSemantics: true,
                  gestures: {
                    if (!still)
                      _PageDrag:
                          GestureRecognizerFactoryWithHandlers<_PageDrag>(
                            () => _PageDrag(debugOwner: this),
                            (drag) => drag
                              ..edges = MediaQuery.systemGestureInsetsOf(
                                context,
                              )
                              ..width = MediaQuery.sizeOf(context).width
                              ..gestureSettings =
                                  MediaQuery.maybeGestureSettingsOf(context)
                              ..onStart = _dragStart
                              ..onUpdate = _drag
                              ..onEnd = _dragEnd,
                          ),
                  },
                  child: FadeTransition(opacity: _opacity, child: widget.shell),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Leaves the edges of the screen to Android's back gesture. The app sees the
/// start of that gesture too: it turned the page, and Back then came on top.
class _PageDrag extends HorizontalDragGestureRecognizer {
  _PageDrag({super.debugOwner});
  EdgeInsets edges = EdgeInsets.zero;
  double width = double.infinity;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx >= edges.left &&
      event.position.dx <= width - edges.right &&
      super.isPointerAllowed(event);
}

/// Waits for a closing page or sheet before the bar shows over it. Its space is
/// reserved from the first frame, so nothing underneath moves.
class _NavReturn extends StatelessWidget {
  const _NavReturn({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.dismiss + Motion.state,
      curve: const Interval(.68, 1, curve: Curves.easeOut),
      child: child,
      builder: (_, v, child) => Opacity(opacity: v, child: child),
    );
  }
}

class BranchNavigation extends StatelessWidget {
  const BranchNavigation(this.current, this.open, this.window, {super.key});
  final Destination current;
  final ValueChanged<Destination> open;
  final Window window;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final compact = window == Window.compact;
    final wide = window == Window.expanded;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    Widget item(Destination d, {bool horizontal = false}) {
      final active = d == current;
      final ink = active ? p.focus : p.muted;
      final label = Text(
        d.label,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelMedium!.copyWith(
          color: ink,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        ),
      );
      final icon = Icon(
        active ? d.selectedIcon : d.icon,
        size: Space.section,
        weight: 600,
        fill: active ? 1 : 0,
        color: compact
            ? (active ? p.activeNavInk : p.ink)
            : active
            ? p.action
            : ink,
      );
      void select() {
        if (!active) open(d);
      }

      return Semantics(
        key: ValueKey('nav-${d.name}'),
        label: d.label,
        selected: active,
        button: true,
        inMutuallyExclusiveGroup: true,
        excludeSemantics: true,
        onTap: select,
        child: Material(
          color: compact
              ? Colors.transparent
              : active
              ? p.selected
              : p.surface,
          borderRadius: Space.control,
          animationDuration: Motion.of(context),
          child: InkWell(
            onTap: select,
            borderRadius: compact ? BorderRadius.circular(32) : Space.control,
            child: Container(
              alignment: Alignment.center,
              constraints: const BoxConstraints(
                minHeight: Space.target,
                minWidth: Space.target,
              ),
              padding: EdgeInsets.symmetric(
                vertical: Space.sm,
                horizontal: wide ? Space.md : 0,
              ),
              child: horizontal
                  ? Row(
                      mainAxisAlignment: wide
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      spacing: Space.sm,
                      children: [
                        icon,
                        Flexible(child: label),
                      ],
                    )
                  : compact
                  ? AnimatedContainer(
                      duration: Motion.of(context, Motion.navigation),
                      curve: Curves.easeOut,
                      width: 64,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.activeNav.withValues(alpha: active ? 1 : 0),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Pop(trigger: active, play: active, child: icon),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Space.xs,
                      children: [icon, if (!compact) label],
                    ),
            ),
          ),
        ),
      );
    }

    const destinations = Destination.values;
    if (compact) {
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: p.divider),
            boxShadow: const [
              BoxShadow(
                color: Color(0x2e101828),
                blurRadius: 14,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (c, b) {
              final columns = b.maxWidth < 192 ? 2 : 4;
              return Wrap(
                children: [
                  for (final d in destinations)
                    SizedBox(
                      width: b.maxWidth / columns,
                      height: 58,
                      child: item(d),
                    ),
                ],
              );
            },
          ),
        ),
      );
    }
    final line = BorderSide(color: p.divider);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: compact ? Border(top: line) : Border(right: line),
      ),
      child: SafeArea(
        top: !compact,
        child: Padding(
          padding: const EdgeInsets.all(Space.xs),
          child: SizedBox(
            width: wide ? 232 : (88 * scale).clamp(96, 172),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: Space.lg),
              child: Column(
                spacing: Space.sm,
                children: [
                  for (final d in destinations) item(d, horizontal: wide),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
