import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The main pages in swiping order. Alarms and Reminders are two pages of one
/// destination, so the bottom bar shows the same item for both.
enum MainPage {
  home(0),
  notes(1),
  alarms(2),
  reminders(2),
  settings(3);

  const MainPage(this.branch);

  /// Index of the destination in the bottom bar.
  final int branch;

  /// First and last page of each destination.
  static final spans = [
    for (var b = 0; b <= settings.branch; b++)
      (
        values.firstWhere((p) => p.branch == b).index,
        values.lastWhere((p) => p.branch == b).index,
      ),
  ];
}

/// Where the main pages are, for everything that moves with them.
class TabPages extends InheritedWidget {
  const TabPages({
    required this.position,
    required this.current,
    required this.open,
    required super.child,
    super.key,
  });

  /// Index of the page in view. It lies between two pages during a swipe.
  final Animation<double> position;

  /// The page that is open or about to be. The tabs highlight this one.
  final ValueListenable<MainPage> current;

  /// Slides to a page next to the open one.
  final ValueChanged<MainPage> open;

  static TabPages of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabPages>()!;

  @override
  bool updateShouldNotify(TabPages old) =>
      position != old.position || current != old.current || open != old.open;
}

/// Lays pages side by side and shows the part that [position] is at. Only the
/// offset changes during a swipe: the pages are not built or laid out again.
class PageStrip extends StatelessWidget {
  const PageStrip({
    required this.position,
    required this.spans,
    required this.builder,
    super.key,
  });
  final Animation<double> position;

  /// First and last position at which each page fills the view.
  final List<(int, int)> spans;
  final Widget Function(int index, bool visible) builder;

  @override
  Widget build(BuildContext context) {
    final forward = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    return ClipRect(
      child: ListenableBuilder(
        listenable: position,
        builder: (_, _) {
          final at = position.value;
          return Stack(
            fit: StackFit.expand,
            children: [
              for (final (i, (first, last)) in spans.indexed)
                _place(
                  i,
                  forward *
                      (at < first
                          ? first - at
                          : at > last
                          ? last - at
                          : 0.0),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _place(int index, double offset) {
    final visible = offset.abs() < 1;
    return Offstage(
      key: ValueKey(index),
      offstage: !visible,
      child: FractionalTranslation(
        translation: Offset(visible ? offset : 0, 0),
        child: RepaintBoundary(child: builder(index, visible)),
      ),
    );
  }
}

/// The destinations of the bottom bar. Each is prepared shortly after the app
/// opens, so the first swipe already finds its content.
class BranchPages extends StatefulWidget {
  const BranchPages(this.branches, {super.key});
  final List<Widget> branches;

  @override
  State<BranchPages> createState() => _BranchPagesState();
}

class _BranchPagesState extends State<BranchPages>
    with SingleTickerProviderStateMixin {
  /// One hidden destination at a time, after the first page has settled.
  static const _start = .4, _step = .06;
  late final _warmUp =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1500),
          animationBehavior: AnimationBehavior.preserve,
        )
        ..addListener(_prepare)
        ..forward();
  final _ready = <int>{};
  int _prepared = 0;

  bool get _warming => _warmUp.isAnimating;

  void _prepare() {
    final count = _warmUp.isCompleted
        ? widget.branches.length + 1
        : ((_warmUp.value - _start) / _step).ceil().clamp(
            0,
            widget.branches.length,
          );
    if (count != _prepared) setState(() => _prepared = count);
  }

  @override
  void initState() {
    super.initState();
    _warmUp;
  }

  @override
  void dispose() {
    _warmUp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageStrip(
    position: TabPages.of(context).position,
    spans: MainPage.spans,
    builder: (i, visible) {
      if (visible || i < _prepared) _ready.add(i);
      if (!_ready.contains(i)) return const SizedBox.shrink();
      return TickerMode(
        enabled: visible || _warming && i < _prepared,
        child: widget.branches[i],
      );
    },
  );
}
