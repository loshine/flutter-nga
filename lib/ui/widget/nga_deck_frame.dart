import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/shrink_to_width.dart';
import 'package:flutter_nga/utils/route.dart';

/// 炉石、符文之地卡组的公共外观，取自网页版的样式表：米黄色底，颜色固定，不随
/// 主题变化。
class NgaDeckFrame extends StatelessWidget {
  const NgaDeckFrame({
    super.key,
    required this.maxTableWidth,
    required this.children,
  });

  final double maxTableWidth;
  final List<Widget> children;

  static const _padding = 8.0;

  /// 再窄时整体缩小，否则一行里放不下名称。
  static const _minWidth = 240.0;
  static const _textStyle = TextStyle(
    color: Color(0xFF10273F),
    fontSize: 13,
    height: 1.2,
  );
  static const numberStyle = TextStyle(
    color: Color(0xFFC0C0C0),
    fontWeight: FontWeight.w900,
  );
  static const silver = Color(0xFF888888);

  @override
  Widget build(BuildContext context) {
    return ShrinkToWidth(
      minWidth: _minWidth,
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxTableWidth + _padding * 2),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xFFFFF0CD),
              borderRadius: BorderRadius.all(Radius.circular(5)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(_padding),
              // 每行的高度固定，文字不随系统字号放大。
              child: MediaQuery.withNoTextScaling(
                child: DefaultTextStyle(
                  style: _textStyle,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 牌表的一行：费用、插画、名称、数量；无图模式只有文字。
class NgaDeckRow extends StatelessWidget {
  const NgaDeckRow({
    super.key,
    required this.cost,
    this.art,
    required this.artOpacity,
    required this.name,
    required this.nameColor,
    required this.count,
    this.url,
    this.spacing = 0,
  });

  final int cost;

  /// 放在 [Stack] 里的插画，一般是 [Positioned]，超出边框的部分不显示；无图模式为
  /// null，同时不显示费用前的图标。
  final Widget? art;
  final double artOpacity;
  final String name;
  final Color? nameColor;

  /// 数量的文字，两种卡组的写法不同。
  final String count;

  /// 点击名称打开的地址。
  final String? url;
  final double spacing;

  static const _bracketStyle = TextStyle(color: NgaDeckFrame.silver);

  @override
  Widget build(BuildContext context) {
    final title = Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: '[', style: _bracketStyle),
          TextSpan(
            text: name,
            style: TextStyle(color: nameColor),
          ),
          const TextSpan(text: ']', style: _bracketStyle),
        ],
      ),
      style: const TextStyle(fontWeight: FontWeight.bold),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        spacing: spacing,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (art != null)
                const SizedBox(
                  width: 17,
                  height: 14,
                  child: NgaArmoryImage(
                    '$ngaImage4Origin/ngabbs/nga_classic/costdot.png',
                    fit: BoxFit.none,
                  ),
                ),
              Text('$cost', style: NgaDeckFrame.numberStyle),
            ],
          ),
          if (art case final art?)
            Opacity(
              opacity: artOpacity,
              child: Container(
                width: 67,
                height: 18,
                foregroundDecoration: BoxDecoration(border: Border.all()),
                child: Stack(children: [art]),
              ),
            ),
          Flexible(
            child: switch (url) {
              final url? => NgaDeckLink(url: url, child: title),
              _ => title,
            },
          ),
          Text(count, style: NgaDeckFrame.numberStyle),
        ],
      ),
    );
  }
}

class NgaDeckLink extends StatelessWidget {
  const NgaDeckLink({super.key, required this.url, required this.child});

  final String url;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => Routes.onLinkTap(context, url),
        child: child,
      ),
    );
  }
}

/// 牌表，相邻的格子底色不同。
class NgaDeckTable extends StatelessWidget {
  const NgaDeckTable({super.key, required this.grid, required this.rows});

  final NgaDeckGrid grid;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _CheckerPainter(grid),
      child: CustomMultiChildLayout(
        delegate: _DeckLayout(grid),
        children: [
          for (final (index, row) in rows.indexed)
            LayoutId(id: index, child: row),
        ],
      ),
    );
  }
}

/// 牌表的分列方式和底色。
@immutable
sealed class NgaDeckGrid {
  const NgaDeckGrid({
    required this.minColumnWidth,
    required this.maxColumnWidth,
    this.evenColor,
    this.oddColor,
  });

  final double minColumnWidth;
  final double maxColumnWidth;

  /// 列号与行号之和为偶数、奇数的格子的底色。
  final Color? evenColor;
  final Color? oddColor;

  static const _rowHeight = 32.0;

  /// 宽度为 [width] 时每列的列号（只影响底色）和行数。
  List<({int index, int rows})> _columns(double width);

  /// 每张牌所在的位置和底色。
  List<({Rect rect, Color? color})> _cells(double width) {
    final columns = _columns(width);
    final columnWidth = columns.length == 1
        ? width
        : min(width / columns.length, maxColumnWidth);
    return [
      for (final (position, (:index, :rows)) in columns.indexed)
        for (var row = 0; row < rows; row++)
          (
            rect: Rect.fromLTWH(
              position * columnWidth,
              row * _rowHeight,
              columnWidth,
              _rowHeight,
            ),
            color: (index + row).isEven ? evenColor : oddColor,
          ),
    ];
  }

  Size _size(BoxConstraints constraints) {
    // 表格询问自然宽度时没有上限，按一列回答。
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : minColumnWidth;
    final rows = _columns(width).map((column) => column.rows).reduce(max);
    return constraints.constrain(Size(width, rows * _rowHeight));
  }
}

/// 所有的牌连续排列，先排满一列再排下一列，列数由宽度决定。
class NgaFlowDeckGrid extends NgaDeckGrid {
  const NgaFlowDeckGrid({
    required this.count,
    required this.maxColumns,
    required super.minColumnWidth,
    required super.maxColumnWidth,
    super.evenColor,
    super.oddColor,
  });

  final int count;
  final int maxColumns;

  @override
  List<({int index, int rows})> _columns(double width) {
    final columns = (width / minColumnWidth).floor().clamp(1, maxColumns);
    final rows = (count / columns).ceil();
    return [
      for (var i = 0; i < columns; i++)
        (index: i, rows: (count - i * rows).clamp(0, rows)),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is NgaFlowDeckGrid && other.count == count;

  @override
  int get hashCode => count;
}

/// 每组牌占一列，没有牌的组不占位置；宽度不够时各组接在一起排成一列。
class NgaGroupedDeckGrid extends NgaDeckGrid {
  const NgaGroupedDeckGrid({
    required this.groupSizes,
    required super.minColumnWidth,
    required super.maxColumnWidth,
    super.evenColor,
    super.oddColor,
  });

  final List<int> groupSizes;

  @override
  List<({int index, int rows})> _columns(double width) {
    final columns = [
      for (final (index, size) in groupSizes.indexed)
        if (size > 0) (index: index, rows: size),
    ];
    if (width >= columns.length * minColumnWidth) return columns;
    return [(index: 0, rows: groupSizes.reduce((a, b) => a + b))];
  }

  @override
  bool operator ==(Object other) =>
      other is NgaGroupedDeckGrid && listEquals(other.groupSizes, groupSizes);

  @override
  int get hashCode => Object.hashAll(groupSizes);
}

/// 不用 `LayoutBuilder`：卡组可能在表格里，表格要查询自然尺寸。
class _DeckLayout extends MultiChildLayoutDelegate {
  _DeckLayout(this.grid);

  final NgaDeckGrid grid;

  @override
  Size getSize(BoxConstraints constraints) => grid._size(constraints);

  @override
  void performLayout(Size size) {
    for (final (index, (:rect, color: _)) in grid._cells(size.width).indexed) {
      layoutChild(index, BoxConstraints.tight(rect.size));
      positionChild(index, rect.topLeft);
    }
  }

  @override
  bool shouldRelayout(_DeckLayout oldDelegate) => oldDelegate.grid != grid;
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter(this.grid);

  final NgaDeckGrid grid;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (:rect, :color) in grid._cells(size.width)) {
      if (color != null) canvas.drawRect(rect, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => oldDelegate.grid != grid;
}
