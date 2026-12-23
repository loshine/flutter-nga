import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

/// 把 [HtmlTable] 拉宽到 [width]，对齐网页版「表格默认占满一行」的效果。
///
/// [HtmlTable] 自身只会按内容收缩，或把最小宽度平均分给各列。这里先让它按内容
/// 排一次得到各列宽度，内容没占满时再按比例放大重排；内容已经放不下时保持
/// 原有结果（换行或横向滚动），不会因为指定了列宽而挤压文字。
class StretchedTable extends SingleChildRenderObjectWidget {
  const StretchedTable._({
    required this.width,
    required this._columns,
    required HtmlTable super.child,
  });

  /// [cellPercents] 与 [table] 的单元格一一对应，为作者指定的列宽百分比；
  /// 数量对不上时忽略。
  factory StretchedTable({
    required HtmlTable table,
    required double width,
    List<double?> cellPercents = const [],
  }) {
    final columns = _TableColumns();
    final hasPercents = cellPercents.length == table.children.length;
    return StretchedTable._(
      width: width,
      columns: columns,
      child: HtmlTable(
        border: table.border,
        borderCollapse: table.borderCollapse,
        borderSpacing: table.borderSpacing,
        padding: table.padding,
        textDirection: table.textDirection,
        children: [
          for (final (index, cell) in table.children.indexed)
            if (cell is HtmlTableCell)
              HtmlTableCell(
                key: cell.key,
                border: cell.border,
                columnSpan: cell.columnSpan,
                columnStart: cell.columnStart,
                rowSpan: cell.rowSpan,
                rowStart: cell.rowStart,
                child: _StretchedCell(
                  columns: columns,
                  start: cell.columnStart,
                  span: cell.columnSpan,
                  percent: hasPercents ? cellPercents[index] : null,
                  child: cell.child,
                ),
              )
            else
              cell,
        ],
      ),
    );
  }

  final double width;
  final _TableColumns _columns;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStretchedTable(width, _columns);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderStretchedTable).update(width, _columns);
  }
}

/// 一张表格的列宽，由 [_RenderStretchedTable] 与各 [_RenderStretchedCell] 共享。
class _TableColumns {
  /// 各单元格按内容排版后的宽度。
  final _cells = <_StretchedCell, double>{};

  /// 只被跨列单元格覆盖的列。
  final _mergedOnly = <int>{};

  /// 放大后的列宽；为 null 时单元格按内容排版。
  List<double>? _stretched;

  void reset() {
    _cells.clear();
    _mergedOnly.clear();
    _stretched = null;
  }

  void record(_StretchedCell cell, double width) => _cells[cell] = width;

  /// 跨列单元格的宽度由它跨过的各列决定，只有这些列没有自己的单元格时才提出要求。
  double? stretchedWidth(int start, int span) {
    final widths = _stretched;
    if (widths == null) return null;
    final columns = [for (var i = 0; i < span; i++) start + i];
    if (span > 1 && !columns.any(_mergedOnly.contains)) return 0;
    return [for (final i in columns) widths[i]].sum;
  }

  /// 把内容宽度为 [natural] 的表格放大到 [target]。
  void stretch({required double natural, required double target}) {
    final widths = <int, double>{};
    final percents = <int, double>{};
    var count = 0;
    _cells.forEach((cell, width) {
      final _StretchedCell(:start, :span, :percent) = cell;
      count = math.max(count, start + span);
      if (span != 1) return;
      widths[start] = width;
      if (percent != null) {
        percents[start] = math.max(percents[start] ?? 0, percent);
      }
    });
    if (count == 0) return;
    // 只被跨列单元格覆盖的列，平分该单元格多出来的宽度。
    _cells.forEach((cell, width) {
      final columns = [for (var i = 0; i < cell.span; i++) cell.start + i];
      final missing = columns.where((i) => !widths.containsKey(i)).toList();
      if (missing.isEmpty) return;
      final known = [for (final i in columns) widths[i] ?? 0.0].sum;
      _mergedOnly.addAll(missing);
      for (final i in missing) {
        widths[i] = math.max(0, width - known) / missing.length;
      }
    });

    final content = [for (var i = 0; i < count; i++) widths[i] ?? 0.0];
    final total = content.sum + target - natural;
    final wanted = [
      for (var i = 0; i < count; i++)
        math.max(content[i], (percents[i] ?? 0) / 100 * target),
    ];
    final fixedSum = [for (final i in percents.keys) wanted[i]].sum;
    final flexibleSum = [
      for (var i = 0; i < count; i++)
        if (!percents.containsKey(i)) content[i],
    ].sum;

    if (fixedSum + flexibleSum > total) {
      // 百分比之和过大：在不小于内容宽度的前提下按比例压缩。
      final ratio = (total - content.sum) / (wanted.sum - content.sum);
      _stretched = [
        for (var i = 0; i < count; i++)
          content[i] + (wanted[i] - content[i]) * ratio,
      ];
      return;
    }
    // 剩余宽度按内容多少分给未指定宽度的列；全都指定了就一起放大。
    final scale = flexibleSum > 0
        ? (total - fixedSum) / flexibleSum
        : total / fixedSum;
    _stretched = [
      for (var i = 0; i < count; i++)
        flexibleSum > 0 && percents.containsKey(i)
            ? wanted[i]
            : wanted[i] * scale,
    ];
  }
}

class _RenderStretchedTable extends RenderProxyBox {
  _RenderStretchedTable(this._width, this._columns);

  double _width;
  _TableColumns _columns;

  void update(double width, _TableColumns columns) {
    _width = width;
    _columns = columns;
    markNeedsLayout();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final natural = super.computeDryLayout(constraints);
    return constraints.constrain(
      Size(math.max(natural.width, _width), natural.height),
    );
  }

  @override
  void performLayout() {
    final child = this.child!;
    _columns.reset();
    child.layout(constraints.loosen(), parentUsesSize: true);
    final natural = child.size.width;
    if (natural < _width) {
      _columns.stretch(natural: natural, target: _width);
      // 换一组约束，表格才会重新排版。
      child.layout(
        BoxConstraints(maxWidth: _width + 1, maxHeight: constraints.maxHeight),
        parentUsesSize: true,
      );
    }
    size = constraints.constrain(child.size);
  }
}

class _StretchedCell extends SingleChildRenderObjectWidget {
  const _StretchedCell({
    required this.columns,
    required this.start,
    required this.span,
    required this.percent,
    required Widget super.child,
  });

  final _TableColumns columns;
  final int start;
  final int span;
  final double? percent;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStretchedCell(this);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderStretchedCell).cell = this;
  }
}

class _RenderStretchedCell extends RenderProxyBox {
  _RenderStretchedCell(this._cell);

  _StretchedCell _cell;
  set cell(_StretchedCell value) {
    _cell = value;
    markNeedsLayout();
  }

  /// HtmlTable 用固定宽高重排较矮的单元格，单元格因此成为重排边界；内容高度变化
  /// （如展开折叠块）时要主动通知表格重新计算行高，否则内容会盖住后文。
  @override
  void markNeedsLayout() {
    super.markNeedsLayout();
    if (parent != null) markParentNeedsLayout();
  }

  @override
  void performLayout() {
    // HtmlTable 先用宽松约束询问期望宽度，再用固定宽度正式排版。
    if (!constraints.hasTightWidth) {
      final width = _cell.columns.stretchedWidth(_cell.start, _cell.span);
      if (width != null) {
        size = constraints.constrain(Size(width, 0));
        return;
      }
    }
    final child = this.child;
    if (child == null) {
      super.performLayout();
    } else {
      // 不限制最大高度，内容才不会成为重排边界，高度变化能传到这里。
      child.layout(
        constraints.copyWith(maxHeight: double.infinity),
        parentUsesSize: true,
      );
      size = constraints.constrain(child.size);
    }
    if (constraints.hasTightWidth) {
      _cell.columns.record(_cell, constraints.maxWidth);
    }
  }
}
