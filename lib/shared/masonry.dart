import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Equal columns of cards that keep their own heights. Each card goes to the
/// shortest column, so a tall card never leaves a gap beside it.
class MasonryGrid extends MultiChildRenderObjectWidget {
  const MasonryGrid({
    required this.columns,
    required this.gap,
    required super.children,
    super.key,
  }) : assert(columns > 0);
  final int columns;

  /// Space between columns and between cards.
  final double gap;

  @override
  RenderMasonry createRenderObject(BuildContext context) =>
      RenderMasonry(columns, gap, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderMasonry renderObject) =>
      renderObject.update(columns, gap, Directionality.of(context));
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class RenderMasonry extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderMasonry(this._columns, this._gap, this._direction);
  int _columns;
  double _gap;
  TextDirection _direction;

  void update(int columns, double gap, TextDirection direction) {
    if (columns == _columns && gap == _gap && direction == _direction) return;
    _columns = columns;
    _gap = gap;
    _direction = direction;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    final full = constraints.maxWidth;
    final width = max(0.0, (full - _gap * (_columns - 1)) / _columns);
    final heights = List.filled(_columns, 0.0);
    final cell = BoxConstraints.tightFor(width: width);
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(cell, parentUsesSize: true);
      var column = 0;
      for (var c = 1; c < _columns; c++) {
        if (heights[c] < heights[column]) column = c;
      }
      final place = _direction == TextDirection.ltr
          ? column
          : _columns - 1 - column;
      (child.parentData! as _Slot).offset = Offset(
        place * (width + _gap),
        heights[column],
      );
      heights[column] += child.size.height + _gap;
    }
    final tallest = heights.reduce(max);
    size = constraints.constrain(Size(full, max(0, tallest - _gap)));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
