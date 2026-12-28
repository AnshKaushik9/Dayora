import 'package:material_ui/material_ui.dart';

/// Reads [load] once and again after [source] changes.
///
/// The previous result stays on screen while a new one is read, bursts of
/// changes share one read, and hidden tabs or covered pages wait until they
/// are visible again.
class LiveQuery<T> extends StatefulWidget {
  const LiveQuery({
    required this.source,
    required this.load,
    required this.builder,
    super.key,
  });
  final Listenable source;
  final Future<T> Function() load;
  final AsyncWidgetBuilder<T> builder;

  @override
  State<LiveQuery<T>> createState() => _LiveQueryState<T>();
}

class _LiveQueryState<T> extends State<LiveQuery<T>> {
  AsyncSnapshot<T> _result = const AsyncSnapshot.waiting();
  bool _visible = true;
  bool _stale = true;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    widget.source.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _read();
  }

  @override
  void didUpdateWidget(LiveQuery<T> old) {
    super.didUpdateWidget(old);
    if (identical(old.source, widget.source)) return;
    old.source.removeListener(_changed);
    widget.source.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    widget.source.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    _stale = true;
    _read();
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    while (mounted && _stale && _visible) {
      _stale = false;
      AsyncSnapshot<T> next;
      try {
        next = AsyncSnapshot.withData(
          ConnectionState.done,
          await widget.load(),
        );
      } catch (error, stack) {
        next = AsyncSnapshot.withError(ConnectionState.done, error, stack);
      }
      if (mounted) setState(() => _result = next);
    }
    _reading = false;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _result);
}

/// Appears only when loading is slow enough to need an explanation.
class QuietProgress extends StatelessWidget {
  const QuietProgress({this.size = 36, super.key});
  final double size;

  @override
  Widget build(BuildContext context) => Center(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      builder: (_, value, _) => value < 1
          ? SizedBox.square(dimension: size)
          : SizedBox.square(
              dimension: size,
              child: CircularProgressIndicator(
                strokeWidth: size < 24 ? 2 : 4,
                semanticsLabel: 'Loading',
              ),
            ),
    ),
  );
}
