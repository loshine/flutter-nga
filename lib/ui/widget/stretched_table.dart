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
///
/// 不需要拉宽的表格也用它包装（[width] 传 0），单元格内容的高度变化才能传给表格。
class StretchedTable extends SingleChildRenderObjectWidget {
  const StretchedTable._({
    required this.width,
    required this._columns,
    required this._frame,
    required HtmlTable super.child,
  });

  /// [cellPercents] 与 [table] 的单元格一一对应，为作者指定的列宽百分比；
  /// 数量对不上时忽略。[containsTable] 表示单元格里还有表格，见 [NestedTable]。
  factory StretchedTable({
    required HtmlTable table,
    required double width,
    List<double?> cellPercents = const [],
    bool containsTable = false,
  }) {
    final columns = _TableColumns();
    final border = table.border;
    final hasPercents = cellPercents.length == table.children.length;
    return StretchedTable._(
      width: width,
      columns: columns,
      frame: (
        edges: (border?.dimensions.horizontal ?? 0) + table.padding.horizontal,
        gap: border != null && table.borderCollapse
            ? -border.left.width
            : table.borderSpacing,
      ),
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
                  minWidth: containsTable ? _minCellWidth : 0,
                  child: cell.child,
                ),
              )
            else
              cell,
        ],
      ),
    );
  }

  /// 里面有嵌套表格时，其他单元格至少留这么宽（内容更窄时按内容），否则嵌套表格
  /// 占走宽度后，旁边的文字会被挤成竖排。
  static const _minCellWidth = 160.0;

  final double width;
  final _TableColumns _columns;
  final _TableFrame _frame;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStretchedTable(width, _columns, _frame);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderStretchedTable).update(width, _columns, _frame);
  }
}

/// 列宽以外的宽度：左右边框与内边距 [edges]，以及列间距 [gap]（合并边框时为负）。
typedef _TableFrame = ({double edges, double gap});

/// 含嵌套表格的多列表格最多排到多宽，内容更窄时按内容。
///
/// 网页手机版把表格放在 60em 宽的画布上，长文字不会在屏幕宽度处换行，各列因此
/// 比屏幕宽得多，里层表格指定的列宽也才有余量生效。
class TableCanvas extends InheritedWidget {
  const TableCanvas({super.key, required this.width, required super.child});

  final double width;

  static double widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TableCanvas>()?.width ?? 0;

  @override
  bool updateShouldNotify(TableCanvas oldWidget) => width != oldWidget.width;
}

/// 最外层表格可用的宽度，供里面的 [NestedTable] 使用。
class TableLineWidth extends InheritedWidget {
  const TableLineWidth({super.key, required this.width, required super.child});

  final double width;

  @override
  bool updateShouldNotify(TableLineWidth oldWidget) => width != oldWidget.width;
}

/// 包在嵌套表格外面，把它需要的宽度告诉外层表格。
///
/// 网页版只有最外层表格可以横向滚动，里层总是完整显示。[HtmlTable] 在宽度不够时
/// 按单元格的最小固有宽度压缩各列，而表格由 [HtmlLayoutBuilder] 构建，查询结果总
/// 是 0，里层会被压窄、裁掉。这里改为返回按内容排版的宽度；内容太长时只要求
/// 一行的 [_maxShare]，超出的部分换行。
class NestedTable extends SingleChildRenderObjectWidget {
  const NestedTable({super.key, required Widget super.child});

  /// 外层测量单元格时传给表格的宽度，代替无限宽。[HtmlTable] 只在宽度有限时才会
  /// 经过 `buildHorizontalScrollView`，有限宽才能得到 [StretchedTable]。
  static const unboundedWidth = 1e6;

  static const _maxShare = 0.75;

  static double _limitOf(BuildContext context) =>
      (context.dependOnInheritedWidgetOfExactType<TableLineWidth>()?.width ??
          0) *
      _maxShare;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNestedTable(_limitOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderNestedTable).limit = _limitOf(context);
  }
}

class _RenderNestedTable extends RenderProxyBox {
  _RenderNestedTable(this._limit);

  double _limit;
  set limit(double value) {
    if (value == _limit) return;
    _limit = value;
    markNeedsLayout();
  }

  /// 宽度不受限时的宽度。
  double _natural = 0;

  @override
  double computeMinIntrinsicWidth(double height) {
    // 向上取整，避免浮点误差让里层多出一点可滚动的距离，抢走外层的拖动手势。
    return math
        .max(_tableMinWidth(height), math.min(_natural, _limit))
        .ceilToDouble();
  }

  /// 跳过 [HtmlLayoutBuilder]，直接询问它构建出来的表格。
  double _tableMinWidth(double height) {
    RenderObject? node = child;
    while (node != null && node is! _RenderStretchedTable) {
      RenderObject? next;
      node.visitChildren((child) => next ??= child);
      node = next;
    }
    return node is _RenderStretchedTable
        ? node.getMinIntrinsicWidth(height)
        : 0;
  }

  @override
  void performLayout() {
    if (constraints.hasBoundedWidth) return super.performLayout();
    final child = this.child!;
    child.layout(
      constraints.copyWith(maxWidth: NestedTable.unboundedWidth),
      parentUsesSize: true,
    );
    size = child.size;
    _natural = size.width;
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
  _RenderStretchedTable(this._width, this._columns, this._frame);

  double _width;
  _TableColumns _columns;
  _TableFrame _frame;

  void update(double width, _TableColumns columns, _TableFrame frame) {
    _width = width;
    _columns = columns;
    _frame = frame;
    markNeedsLayout();
  }

  /// [HtmlTable] 没有实现固有宽度，按各单元格的最小宽度算出整张表格的。
  @override
  double computeMinIntrinsicWidth(double height) {
    final cells = <_RenderStretchedCell>[];
    child!.visitChildren((cell) {
      if (cell is _RenderStretchedCell) cells.add(cell);
    });
    // 先看不跨列的单元格，跨列单元格还不够宽时再平分给它跨过的列。
    cells.sortBy<num>((cell) => cell._cell.span);
    final widths = <int, double>{};
    for (final cell in cells) {
      final _StretchedCell(:start, :span) = cell._cell;
      final columns = [for (var i = 0; i < span; i++) start + i];
      final current =
          [for (final i in columns) widths[i] ?? 0.0].sum +
          (span - 1) * _frame.gap;
      final missing = cell.getMinIntrinsicWidth(double.infinity) - current;
      for (final i in columns) {
        widths[i] = (widths[i] ?? 0) + math.max(0, missing) / span;
      }
    }
    return widths.values.sum + _frame.edges + (widths.length + 1) * _frame.gap;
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
    required this.minWidth,
    required Widget super.child,
  });

  final _TableColumns columns;
  final int start;
  final int span;
  final double? percent;
  final double minWidth;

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

  /// 按内容排版的宽度。
  double _natural = 0;

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    super.computeMinIntrinsicWidth(height),
    math.min(_natural, _cell.minWidth),
  );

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
    // 不限制最大高度，内容才不会成为重排边界，高度变化能传到这里。
    final child = this.child!;
    child.layout(
      constraints.copyWith(maxHeight: double.infinity),
      parentUsesSize: true,
    );
    size = constraints.constrain(child.size);
    if (constraints.hasTightWidth) {
      _cell.columns.record(_cell, constraints.maxWidth);
    } else {
      _natural = child.size.width;
    }
  }
}
