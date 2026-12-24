import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// 金银铜币，币面为应用图标中的爪印。
enum Coin {
  gold('金币', 'images/coins/gold.svg'),
  silver('银币', 'images/coins/silver.svg'),
  copper('铜币', 'images/coins/copper.svg');

  const Coin(this.label, this.asset);

  final String label;
  final String asset;
}

/// 「数量 + 币图标」片段，图标随文字缩放，读屏时读作「数量 + 币名」。
InlineSpan coinSpan(int amount, Coin coin, {double iconSize = 14}) {
  return TextSpan(
    children: [
      // U+2060 避免在数量与图标之间换行。
      TextSpan(text: '$amount\u2060'),
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Semantics(
            label: coin.label,
            child: SvgPicture.asset(
              coin.asset,
              width: iconSize,
              height: iconSize,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    ],
  );
}

/// 将以铜币计的总数显示为金、银、铜，为 0 的单位省略。
///
/// [compact] 与网页版一致：有金币时不显示铜币，满 100 金时也不显示银币。
InlineSpan moneySpan(int money, {bool compact = false, double iconSize = 14}) {
  final value = money.abs();
  final gold = value ~/ 10000;
  final silver = value % 10000 ~/ 100;
  final copper = value % 100;
  final parts = [
    if (gold > 0) (gold, Coin.gold),
    if (silver > 0 && !(compact && gold >= 100)) (silver, Coin.silver),
    if (value == 0 || (copper > 0 && !(compact && gold > 0)))
      (copper, Coin.copper),
  ];
  return TextSpan(
    children: [
      if (money < 0) const TextSpan(text: '-'),
      for (final (index, (amount, coin)) in parts.indexed) ...[
        if (index > 0) const TextSpan(text: ' '),
        coinSpan(amount, coin, iconSize: iconSize),
      ],
    ],
  );
}
