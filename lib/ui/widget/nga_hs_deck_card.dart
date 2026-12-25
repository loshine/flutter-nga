import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/nga_deck_frame.dart';

/// 炉石卡组，布局和颜色取自网页版 `[hsdeck]`：上面是分列的牌表，下面是每种费用的
/// 张数。
///
/// 网页版固定分三列，这里按宽度分一到三列。
class NgaHsDeckCard extends StatelessWidget {
  const NgaHsDeckCard({super.key, required this.cards, this.noImg = false});

  final List<HsDeckCard> cards;

  /// 只显示文字。
  final bool noImg;

  static const _maxColumns = 3;

  /// 放得下九个字的名称。
  static const _minColumnWidth = 272.0;
  static const _maxColumnWidth = 300.0;

  /// 网页版显示的是卡面图片正中的一条，这里换成插画原图，按插画在卡面上的大小
  /// 和位置对齐。
  static const _artSize = 144.0;
  static const _artOffset = Offset(-37, -60);

  static Color? _rarityColor(int rarity) => switch (rarity) {
    1 => const Color(0xFF808080),
    2 => const Color(0xFF2E8B57),
    3 => const Color(0xFF4169E1),
    4 => const Color(0xFF800080),
    5 => const Color(0xFFA0522D),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    return NgaDeckFrame(
      maxTableWidth: _maxColumnWidth * _maxColumns,
      children: [
        NgaDeckTable(
          grid: NgaFlowDeckGrid(
            count: cards.length,
            maxColumns: _maxColumns,
            minColumnWidth: _minColumnWidth,
            maxColumnWidth: _maxColumnWidth,
            oddColor: const Color(0xFFFFF8E7),
          ),
          rows: [
            for (final card in cards)
              NgaDeckRow(
                cost: card.cost,
                art: noImg
                    ? null
                    : Positioned(
                        left: _artOffset.dx,
                        top: _artOffset.dy,
                        width: _artSize,
                        height: _artSize,
                        child: NgaArmoryImage(card.imageUrl),
                      ),
                artOpacity: 0.5,
                name: card.name,
                nameColor: _rarityColor(card.rarity),
                count: 'x${card.count}',
                url: card.url,
                spacing: 5,
              ),
          ],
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
                for (final MapEntry(:key, :value) in HsDeckCard.countByCost(
                  cards,
                ).entries)
                  Flexible(
                    child: _CostBar(cost: key, count: value),
                  ),
              ],
            ),
            NgaArmoryLink(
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
              child: Text('$cost x $count', style: NgaDeckFrame.numberStyle),
            ),
          ),
        ],
      ),
    );
  }
}
