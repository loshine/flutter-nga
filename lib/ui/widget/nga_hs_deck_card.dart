import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/utils/route.dart';

/// 炉石卡组，布局和颜色取自网页版 `[hsdeck]`：上面是分列的牌表，下面是每种费用的
/// 张数。颜色固定，不随主题变化。
///
/// 网页版固定分三列，这里按宽度分一到三列。
class NgaHsDeckCard extends StatelessWidget {
  const NgaHsDeckCard({super.key, required this.cards});

  final List<HsDeckCard> cards;

  static const _padding = 8.0;
  static const _maxWidth = _DeckGrid.maxWidth + _padding * 2;
  static const _textStyle = TextStyle(
    color: Color(0xFF10273F),
    fontSize: 13,
    height: 1.2,
  );
  static const _numberStyle = TextStyle(
    color: Color(0xFFC0C0C0),
    fontWeight: FontWeight.w900,
  );

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: Container(
        constraints: const BoxConstraints(maxWidth: _maxWidth),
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
                  children: [
                    CustomPaint(
                      painter: _CheckerPainter(cards.length),
                      child: CustomMultiChildLayout(
                        delegate: _DeckLayout(cards.length),
                        children: [
                          for (final (index, card) in cards.indexed)
                            LayoutId(id: index, child: _DeckRow(card)),
                        ],
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final MapEntry(:key, :value)
                                in HsDeckCard.countByCost(cards).entries)
                              Flexible(
                                child: _CostBar(cost: key, count: value),
                              ),
                          ],
                        ),
                        _Link(
                          url: HsDeckCard.deckUrl(cards),
                          child: const Text(
                            '[卡组模拟]',
                            style: TextStyle(
                              color: Color(0xFF555555),
                              fontSize: 19.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 牌表的一行：费用、插画、名称、数量。
class _DeckRow extends StatelessWidget {
  const _DeckRow(this.card);

  final HsDeckCard card;

  static const _bracketStyle = TextStyle(color: Color(0xFF888888));

  /// 网页版显示的是卡面图片正中的一条，这里换成插画原图，按插画在卡面上的大小
  /// 和位置对齐。
  static const _artSize = 144.0;
  static const _artOffset = Offset(-37, -60);

  Color? get _nameColor => switch (card.rarity) {
    1 => const Color(0xFF808080),
    2 => const Color(0xFF2E8B57),
    3 => const Color(0xFF4169E1),
    4 => const Color(0xFF800080),
    5 => const Color(0xFFA0522D),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          const SizedBox(
            width: 17,
            height: 14,
            child: NgaArmoryImage(
              '$ngaImage4Origin/ngabbs/nga_classic/costdot.png',
              fit: BoxFit.none,
            ),
          ),
          Text('${card.cost}', style: NgaHsDeckCard._numberStyle),
          const SizedBox(width: 4),
          Opacity(
            opacity: 0.5,
            child: Container(
              width: 67,
              height: 18,
              foregroundDecoration: BoxDecoration(border: Border.all()),
              child: Stack(
                children: [
                  Positioned(
                    left: _artOffset.dx,
                    top: _artOffset.dy,
                    width: _artSize,
                    height: _artSize,
                    child: NgaArmoryImage(card.imageUrl),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: _Link(
              url: card.url,
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: '[', style: _bracketStyle),
                    TextSpan(
                      text: card.name,
                      style: TextStyle(color: _nameColor),
                    ),
                    const TextSpan(text: ']', style: _bracketStyle),
                  ],
                ),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text('x${card.count}', style: NgaHsDeckCard._numberStyle),
        ],
      ),
    );
  }
}

/// 一种费用的张数，方块的高度与张数成正比。
class _CostBar extends StatelessWidget {
  const _CostBar({required this.cost, required this.count});

  final int cost;
  final int count;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            // 正常的卡组最多 40 张，避免乱填的数量撑得很高。
            height: min(count, 40) * 2.6,
            color: const Color(0xFF423D35),
          ),
          // 窄屏时各列文字缩小的程度不同，固定高度让方块底边对齐。
          Container(
            height: 18,
            padding: const EdgeInsets.fromLTRB(1, 2, 1, 0),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('$cost x $count', style: NgaHsDeckCard._numberStyle),
            ),
          ),
        ],
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.url, required this.child});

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

/// 牌表的分列方式，与网页版一样先排满一列再排下一列。
class _DeckGrid {
  _DeckGrid(this.count, double width)
    : columns = (width / _minColumnWidth).floor().clamp(1, _maxColumns) {
    columnWidth = columns == 1 ? width : min(width / columns, _maxColumnWidth);
  }

  final int count;
  final int columns;
  late final double columnWidth;

  static const rowHeight = 32.0;
  static const _maxColumns = 3;

  /// 放得下九个字的名称。
  static const _minColumnWidth = 272.0;
  static const _maxColumnWidth = 300.0;
  static const maxWidth = _maxColumnWidth * _maxColumns;

  int get rows => (count / columns).ceil();

  Rect cell(int index) => Rect.fromLTWH(
    index ~/ rows * columnWidth,
    index % rows * rowHeight,
    columnWidth,
    rowHeight,
  );

  /// 相邻的格子底色不同。
  bool isTinted(int index) => (index ~/ rows + index % rows).isOdd;
}

/// 不用 `LayoutBuilder`：卡组可能在表格里，表格要查询自然尺寸。
class _DeckLayout extends MultiChildLayoutDelegate {
  _DeckLayout(this.count);

  final int count;

  @override
  Size getSize(BoxConstraints constraints) {
    // 表格询问自然宽度时没有上限，按一列回答。
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : _DeckGrid._minColumnWidth;
    final height = _DeckGrid(count, width).rows * _DeckGrid.rowHeight;
    return constraints.constrain(Size(width, height));
  }

  @override
  void performLayout(Size size) {
    final grid = _DeckGrid(count, size.width);
    for (var i = 0; i < count; i++) {
      final cell = grid.cell(i);
      layoutChild(i, BoxConstraints.tight(cell.size));
      positionChild(i, cell.topLeft);
    }
  }

  @override
  bool shouldRelayout(_DeckLayout oldDelegate) => oldDelegate.count != count;
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter(this.count);

  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = _DeckGrid(count, size.width);
    final paint = Paint()..color = const Color(0xFFFFF8E7);
    for (var i = 0; i < count; i++) {
      if (grid.isTinted(i)) canvas.drawRect(grid.cell(i), paint);
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => oldDelegate.count != count;
}
