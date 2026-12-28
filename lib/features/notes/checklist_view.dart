import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/tokens.dart';
import '../../shared/surface.dart';
import 'checklist.dart';

/// The items of the open note, with the button that adds one.
///
/// An item is moved by dragging its handle. It follows the finger while its
/// neighbours make room, and the page scrolls near the edges. The rows stay in
/// place in the tree, so a field that has the cursor keeps it. Only the final
/// place is stored.
class ChecklistView extends StatefulWidget {
  const ChecklistView(this.list, {super.key});
  final Checklist list;

  @override
  State<ChecklistView> createState() => _ChecklistViewState();
}

class _ChecklistViewState extends State<ChecklistView>
    with SingleTickerProviderStateMixin {
  Checklist get _list => widget.list;

  /// The line under the finger, where it came from and where it would go.
  ChecklistEntry? _lifted;
  int _from = 0, _to = 0;
  List<double> _heights = const [];

  /// How far the lifted line is away from its old place.
  final _offset = ValueNotifier<double>(0);
  static const _still = AlwaysStoppedAnimation<double>(0);
  late final _settle = AnimationController(vsync: this);
  double _rest = 0;

  double _finger = 0, _start = 0, _startScroll = 0;
  ScrollPosition? _page;
  EdgeDraggingAutoScroller? _edge;

  @override
  void initState() {
    super.initState();
    _settle.addListener(() {
      _offset.value =
          _rest +
          (_released - _rest) *
              (1 - Curves.easeOutCubic.transform(_settle.value));
    });
  }

  double _released = 0;

  @override
  void dispose() {
    _release();
    _settle.dispose();
    _offset.dispose();
    super.dispose();
  }

  double _sum(int from, int to) =>
      _heights.getRange(from, to).fold(0, (sum, height) => sum + height);

  void _lift(ChecklistEntry entry, DragStartDetails details) {
    if (_lifted != null) _commit();
    final at = _list.entries.indexOf(entry);
    if (at < 0 || entry.leaving) return;
    _heights = [
      for (final line in _list.entries)
        (GlobalObjectKey(line).currentContext?.findRenderObject() as RenderBox?)
                ?.size
                .height ??
            0,
    ];
    final scrollable = Scrollable.of(context);
    _page = scrollable.position..addListener(_follow);
    _edge = EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: 100,
      // Goes on for as long as the finger rests at the edge.
      onScrollViewScrolled: _scrollAtEdge,
    );
    _start = _finger = details.globalPosition.dy;
    _startScroll = scrollable.position.pixels;
    _list.held = true;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _lifted = entry;
      _from = _to = at;
      _offset.value = 0;
    });
  }

  void _drag(DragUpdateDetails details) {
    if (_lifted == null || _page == null) return;
    _finger = details.globalPosition.dy;
    _follow();
    _scrollAtEdge();
  }

  void _scrollAtEdge() => _edge?.startAutoScrollIfNecessary(
    Rect.fromCenter(
      center: Offset(MediaQuery.sizeOf(context).width / 2, _finger),
      width: 1,
      height: Space.target * 1.5,
    ),
  );

  /// Follows the finger, also while the page scrolls below it.
  void _follow() {
    final page = _page;
    if (_lifted == null || page == null) return;
    final above = _sum(0, _from), height = _heights[_from];
    _offset.value = (_finger - _start + page.pixels - _startScroll).clamp(
      -above,
      math.max(-above, _sum(_from + 1, _heights.length)),
    );
    // A neighbour makes room once the line covers half of it.
    var to = _from;
    final top = above + _offset.value;
    for (var i = _from + 1, y = above + height; i < _heights.length; i++) {
      if (top + height <= y + _heights[i] / 2) break;
      y += _heights[i];
      to = i;
    }
    for (var i = _from - 1, y = above; i >= 0; i--) {
      y -= _heights[i];
      if (top >= y + _heights[i] / 2) break;
      to = i;
    }
    if (to != _to) setState(() => _to = to);
  }

  void _release() {
    _edge?.stopAutoScroll();
    _page?.removeListener(_follow);
    _edge = null;
    _page = null;
  }

  void _drop() {
    if (_lifted == null || _page == null) return;
    _release();
    _released = _offset.value;
    _rest = _to > _from ? _sum(_from + 1, _to + 1) : -_sum(_to, _from);
    final time = Motion.of(context, Motion.selection);
    if (time == Duration.zero || (_released - _rest).abs() < 1) {
      return _commit();
    }
    _settle.duration = time;
    unawaited(
      _settle.forward(from: 0).then((_) {
        if (mounted) _commit();
      }),
    );
  }

  /// The new order replaces the shifted rows within one frame.
  void _commit() {
    final entry = _lifted;
    if (entry == null) return;
    _release();
    _settle.stop();
    setState(() {
      _lifted = null;
      _offset.value = 0;
    });
    unawaited(_list.move(entry, _to));
    _list.held = false;
  }

  /// The way to move an item without dragging.
  void _step(ChecklistEntry entry, int Function(int at, int last) to) {
    if (_lifted != null) return;
    final lines = _list.lines.toList(), at = lines.indexOf(entry);
    if (at < 0) return;
    final next = to(at, lines.length - 1).clamp(0, lines.length - 1);
    if (next == at) return;
    unawaited(_list.move(entry, _list.entries.indexOf(lines[next])));
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        'Moved to position ${next + 1} of ${lines.length}',
        Directionality.of(context),
      ),
    );
  }

  /// A row listens to its item. Keeping its widget spares all other rows from
  /// being built again when one is added, moved or removed.
  final _rows = Expando<_ChecklistRow>();
  _ChecklistRow _row(ChecklistEntry entry) {
    final lifted = entry == _lifted, row = _rows[entry];
    if (row != null && row.lifted == lifted && row.list == _list) return row;
    return _rows[entry] = _ChecklistRow(
      entry,
      _list,
      key: GlobalObjectKey(entry),
      lifted: lifted,
      onLift: (d) => _lift(entry, d),
      onDrag: _drag,
      onDrop: _drop,
      onStep: (to) => _step(entry, to),
    );
  }

  double _shift(int i) {
    if (_lifted == null || i == _from) return 0;
    if (i > _from && i <= _to) return -_heights[_from];
    if (i < _from && i >= _to) return _heights[_from];
    return 0;
  }

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: ListenableBuilder(
      listenable: _list,
      builder: (context, _) {
        final theme = Theme.of(context);
        final soft = theme.colorScheme.onSurfaceVariant;
        final counted = _list.lines.where((e) => e.counts).toList();
        final moving = _lifted != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Rows(
              raised: moving ? _from : null,
              children: [
                for (final (i, entry) in _list.entries.indexed)
                  TweenAnimationBuilder<double>(
                    key: ObjectKey(entry),
                    tween: Tween(end: _shift(i)),
                    duration: moving
                        ? Motion.of(context, Motion.selection)
                        : Duration.zero,
                    curve: Curves.easeOutCubic,
                    child: IgnorePointer(
                      // A second finger changes nothing during a move.
                      ignoring: moving && entry != _lifted,
                      child: _row(entry),
                    ),
                    builder: (_, shift, child) => ListenableBuilder(
                      listenable: entry == _lifted ? _offset : _still,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(
                          0,
                          entry == _lifted ? _offset.value : shift,
                        ),
                        child: child,
                      ),
                      child: child,
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 42),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: soft,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.add, size: 20),
                    label: Text(
                      'Add item',
                      style: theme.textTheme.bodyLarge!.copyWith(color: soft),
                    ),
                    onPressed: () =>
                        _list.insertAfter(_list.entries.lastOrNull),
                  ),
                ),
                if (counted.isNotEmpty)
                  Expanded(
                    child: Text(
                      '${counted.where((e) => e.done).length} of ${counted.length} done',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall!.copyWith(color: soft),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    ),
  );
}

/// A column that paints one of its children above the others.
class _Rows extends Column {
  const _Rows({required super.children, required this.raised})
    : super(crossAxisAlignment: CrossAxisAlignment.stretch);
  final int? raised;

  @override
  RenderFlex createRenderObject(BuildContext context) =>
      _RenderRows(textDirection: getEffectiveTextDirection(context))
        ..raised = raised;

  @override
  void updateRenderObject(BuildContext context, _RenderRows renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.raised = raised;
  }
}

class _RenderRows extends RenderFlex {
  _RenderRows({super.textDirection})
    : super(
        direction: Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
      );

  int? get raised => _raised;
  int? _raised;
  set raised(int? value) {
    if (_raised == value) return;
    _raised = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rows = getChildrenAsList(), at = _raised;
    if (at == null || at >= rows.length) return super.paint(context, offset);
    void draw(RenderBox row) => context.paintChild(
      row,
      (row.parentData! as FlexParentData).offset + offset,
    );
    for (final (i, row) in rows.indexed) {
      if (i != at) draw(row);
    }
    draw(rows[at]);
  }
}

/// Takes the finger at once. Waiting for a movement would let the page scroll.
class _Grab extends VerticalDragGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// One item. Every control lies inside the line, because a control drawn
/// outside its parent does not receive taps there.
class _ChecklistRow extends StatefulWidget {
  const _ChecklistRow(
    this.entry,
    this.list, {
    required this.lifted,
    required this.onLift,
    required this.onDrag,
    required this.onDrop,
    required this.onStep,
    super.key,
  });
  final ChecklistEntry entry;
  final Checklist list;
  final bool lifted;
  final GestureDragStartCallback onLift;
  final GestureDragUpdateCallback onDrag;
  final VoidCallback onDrop;
  final void Function(int Function(int at, int last) to) onStep;

  @override
  State<_ChecklistRow> createState() => _ChecklistRowState();
}

class _ChecklistRowState extends State<_ChecklistRow>
    with SingleTickerProviderStateMixin {
  ChecklistEntry get _entry => widget.entry;
  late final _space = AnimationController(
    vsync: this,
    duration: Motion.insert,
    value: _entry.entering ? 0 : 1,
  );
  late final _size = CurvedAnimation(
    parent: _space,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final _lines = LineBreaks(
    onEnter: () => widget.list.enter(_entry),
    onLines: (texts) => widget.list.insertAfter(_entry, texts),
  );
  late final Map<ShortcutActivator, VoidCallback> _keys = {
    const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
        widget.onStep((at, _) => at - 1),
    const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
        widget.onStep((at, _) => at + 1),
  };

  @override
  void initState() {
    super.initState();
    _space
      ..addListener(_stayVisible)
      ..addStatusListener(_done);
    _entry.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entry.entering = false;
    if (_space.value == 0 && !_entry.leaving) _run(open: true);
  }

  void _run({required bool open}) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _space.value = open ? 1 : 0;
      if (!open) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => widget.list.drop(_entry),
        );
      }
    } else {
      open ? _space.forward() : _space.reverse();
    }
  }

  void _done(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _entry.leaving) {
      widget.list.drop(_entry);
    }
  }

  /// The space of a removed item, which closes empty.
  double _height = 0;

  void _changed() {
    if (_entry.leaving && _space.value == 1) _height = context.size!.height;
    final open = _space.value == 1 || _space.isForwardOrCompleted;
    if (_entry.leaving == open) _run(open: !_entry.leaving);
    setState(() {});
  }

  /// Keeps a new item above the keyboard while its space opens.
  void _stayVisible() {
    if (_entry.leaving || !_entry.focus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_entry.leaving && _entry.focus.hasFocus) {
        Scrollable.ensureVisible(
          context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  void dispose() {
    _entry.removeListener(_changed);
    _size.dispose();
    _space.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final soft = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.bodyLarge!;
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        (style.height ?? 1.2);
    return SizeTransition(
      sizeFactor: _size,
      alignment: Alignment.topCenter,
      child: _entry.leaving
          ? SizedBox(height: _height)
          : FadeTransition(
              opacity: _size,
              child: AnimatedContainer(
                duration: Motion.of(context),
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor.withValues(
                    alpha: widget.lifted ? 1 : 0,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  // Only around the row. Below it, the shadow would darken the
                  // row for as long as its background fades in.
                  boxShadow: [
                    if (widget.lifted)
                      for (final shadow in softShadow(4, 16, .18))
                        shadow.copyWith(blurStyle: BlurStyle.outer),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _handle(soft),
                    SizedBox.square(
                      dimension: Space.target,
                      child: ListenableBuilder(
                        listenable: _entry.text,
                        builder: (_, _) => Checkbox(
                          semanticLabel: 'Done: ${_entry.text.text}',
                          value: _entry.done,
                          onChanged: (v) =>
                              unawaited(widget.list.tick(_entry, v ?? false)),
                        ),
                      ),
                    ),
                    Expanded(
                      child: CallbackShortcuts(
                        bindings: _keys,
                        child: TextField(
                          controller: _entry.text,
                          focusNode: _entry.focus,
                          style: style.copyWith(
                            color: _entry.done ? soft : null,
                            decoration: _entry.done
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                          maxLines: null,
                          maxLength: Checklist.limit,
                          inputFormatters: [_lines],
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          textCapitalization: TextCapitalization.sentences,
                          decoration:
                              const InputDecoration.collapsed(
                                hintText: 'List item',
                              ).copyWith(
                                counterText: '',
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: math.max(
                                    8,
                                    (Space.target - line) / 2,
                                  ),
                                ),
                              ),
                          onChanged: (_) => widget.list.typed(_entry),
                          onTapOutside: (_) => _entry.focus.unfocus(),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, size: 18, color: soft),
                      padding: EdgeInsets.zero,
                      alignment: Alignment.centerRight,
                      tooltip: 'Remove item',
                      onPressed: () => unawaited(widget.list.remove(_entry)),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _handle(Color color) => Semantics(
    container: true,
    customSemanticsActions: {
      const CustomSemanticsAction(label: 'Move up'): () =>
          widget.onStep((at, _) => at - 1),
      const CustomSemanticsAction(label: 'Move down'): () =>
          widget.onStep((at, _) => at + 1),
      const CustomSemanticsAction(label: 'Move to top'): () =>
          widget.onStep((_, _) => 0),
      const CustomSemanticsAction(label: 'Move to bottom'): () =>
          widget.onStep((_, last) => last),
    },
    child: Tooltip(
      message: 'Reorder item',
      // Holding the handle moves the item. A tooltip would take the finger.
      triggerMode: TooltipTriggerMode.manual,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        gestures: {
          _Grab: GestureRecognizerFactoryWithHandlers<_Grab>(
            _Grab.new,
            (grab) => grab
              ..onStart = widget.onLift
              ..onUpdate = widget.onDrag
              ..onEnd = ((_) => widget.onDrop())
              ..onCancel = widget.onDrop,
          ),
        },
        child: SizedBox(
          width: 36,
          height: Space.target,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Icon(Icons.drag_indicator, size: 18, color: color),
          ),
        ),
      ),
    ),
  );
}
