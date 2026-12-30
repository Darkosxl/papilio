import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lays table cells out in columns and rows, spans included. A column is as
/// wide as its widest cell needs, up to [maxColumn]; then lines wrap.
class Grid extends MultiChildRenderObjectWidget {
  const Grid({super.key, required this.maxColumn, required this.line, required super.children});
  final double maxColumn;
  final Color line;

  @override
  RenderGrid createRenderObject(BuildContext context) => RenderGrid(maxColumn, line);

  @override
  void updateRenderObject(BuildContext context, RenderGrid renderObject) => renderObject
    ..maxColumn = maxColumn
    ..line = line;
}

class GridCell extends ParentDataWidget<GridSpot> {
  const GridCell({super.key, required this.row, required this.column, this.rows = 1, this.columns = 1, required super.child});
  final int row, column, rows, columns;

  @override
  void applyParentData(RenderObject renderObject) {
    final d = renderObject.parentData! as GridSpot;
    if (d.row == row && d.column == column && d.rows == rows && d.columns == columns) return;
    d
      ..row = row
      ..column = column
      ..rows = rows
      ..columns = columns;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => Grid;
}

class GridSpot extends ContainerBoxParentData<RenderBox> {
  int row = 0, column = 0, rows = 1, columns = 1;
}

class RenderGrid extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, GridSpot>, RenderBoxContainerDefaultsMixin<RenderBox, GridSpot> {
  RenderGrid(this._maxColumn, this._line);

  double _maxColumn;
  set maxColumn(double v) {
    if (v == _maxColumn) return;
    _maxColumn = v;
    markNeedsLayout();
  }

  Color _line;
  set line(Color v) {
    if (v == _line) return;
    _line = v;
    markNeedsPaint();
  }

  List<double> _tops = const [];

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! GridSpot) child.parentData = GridSpot();
  }

  @override
  void performLayout() {
    final cells = getChildrenAsList();
    GridSpot at(RenderBox c) => c.parentData! as GridSpot;
    var columns = 0, rows = 0;
    for (final c in cells) {
      columns = math.max(columns, at(c).column + at(c).columns);
      rows = math.max(rows, at(c).row + at(c).rows);
    }
    final widths = List.filled(columns, 0.0), heights = List.filled(rows, 0.0);
    double sum(List<double> of, int from, int n) => of.skip(from).take(n).fold(0, (a, b) => a + b);
    // Grows the tracks a cell covers when it needs more than they have.
    void fit(List<double> tracks, int from, int n, double need) {
      final missing = need - sum(tracks, from, n);
      if (missing <= 0) return;
      for (var i = from; i < from + n; i++) {
        tracks[i] += missing / n;
      }
    }

    // single cells first, so a spanning one only adds what is still missing
    final byWidth = [...cells]..sort((a, b) => at(a).columns - at(b).columns);
    for (final c in byWidth) {
      c.layout(BoxConstraints(maxWidth: _maxColumn * at(c).columns), parentUsesSize: true);
      fit(widths, at(c).column, at(c).columns, c.size.width);
    }
    final byHeight = [...cells]..sort((a, b) => at(a).rows - at(b).rows);
    for (final c in byHeight) {
      c.layout(BoxConstraints.tightFor(width: sum(widths, at(c).column, at(c).columns)), parentUsesSize: true);
      fit(heights, at(c).row, at(c).rows, c.size.height);
    }
    for (final c in cells) {
      at(c).offset = Offset(sum(widths, 0, at(c).column), sum(heights, 0, at(c).row));
    }
    _tops = [for (var r = 0; r <= rows; r++) sum(heights, 0, r)];
    size = constraints.constrain(Size(sum(widths, 0, columns), sum(heights, 0, rows)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
    final spanning = [
      for (final c in getChildrenAsList())
        if ((c.parentData! as GridSpot).rows > 1) (c.parentData! as GridSpot, c.size.width),
    ];
    final paint = Paint()..color = _line;
    for (var r = 0; r < _tops.length; r++) {
      final y = offset.dy + _tops[r];
      var x = 0.0;
      // a line stops where a cell runs through it
      final through = [for (final (s, w) in spanning) if (s.row < r && r < s.row + s.rows) (s.offset.dx, s.offset.dx + w)]
        ..sort((a, b) => a.$1.compareTo(b.$1));
      for (final (from, to) in through) {
        if (from > x) context.canvas.drawRect(Rect.fromLTRB(offset.dx + x, y, offset.dx + from, y + 1), paint);
        x = to;
      }
      if (x < size.width) context.canvas.drawRect(Rect.fromLTRB(offset.dx + x, y, offset.dx + size.width, y + 1), paint);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}
