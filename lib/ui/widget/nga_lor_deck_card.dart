import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/lor_deck.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/nga_deck_frame.dart';

/// 符文之地传说卡组，布局和颜色取自网页版 `js_lor_deck.js`：上面是卡组代码，下面
/// 英雄、随从、法术各占一列。
///
/// 网页版固定分列，这里宽度不够时排成一列。
class NgaLorDeckCard extends StatelessWidget {
  const NgaLorDeckCard({
    super.key,
    required this.code,
    required this.cards,
    this.noImg = false,
  });

  final String code;
  final List<LorDeckCard> cards;

  /// 只显示文字。
  final bool noImg;

  /// 放得下八个字的名称。
  static const _minColumnWidth = 236.0;
  static const _maxColumnWidth = 260.0;

  static Color? _factionColor(String faction) => switch (faction) {
    'DE' => const Color(0xFFBFB083),
    'FR' => const Color(0xFF5AB8DA),
    'IO' => const Color(0xFFCF829B),
    'NX' => const Color(0xFFA0524F),
    'PZ' => const Color(0xFFE29F76),
    'SI' => const Color(0xFF3B7D6F),
    'BW' => const Color(0xFFB4563A),
    // 网页版没有给巨神峰设置颜色，用链接的颜色。
    _ => const Color(0xFF1A3959),
  };

  @override
  Widget build(BuildContext context) {
    final groups = [
      for (var type = 0; type < 3; type++)
        [
          for (final card in cards)
            if (card.type == type) card,
        ],
    ];
    return NgaDeckFrame(
      maxTableWidth: _maxColumnWidth * groups.length,
      children: [
        Text(
          code,
          maxLines: 10,
          softWrap: true,
          style: const TextStyle(color: NgaDeckFrame.silver),
        ),
        NgaDeckTable(
          grid: NgaGroupedDeckGrid(
            groupSizes: [for (final group in groups) group.length],
            minColumnWidth: _minColumnWidth,
            maxColumnWidth: _maxColumnWidth,
            evenColor: const Color(0xFFFFF8E7),
            oddColor: const Color(0xFFFFF3D5),
          ),
          rows: [
            for (final card in groups.expand((group) => group))
              NgaDeckRow(
                cost: card.cost,
                art: noImg
                    ? null
                    : Positioned.fill(
                        child: NgaArmoryImage(card.imageUrl, fit: BoxFit.cover),
                      ),
                artOpacity: 0.8,
                name: card.name,
                nameColor: _factionColor(card.faction),
                count: '${card.count}',
              ),
          ],
        ),
      ],
    );
  }
}
