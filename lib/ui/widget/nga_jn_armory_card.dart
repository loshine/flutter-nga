import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';

/// 战舰少女提督卡片，布局和颜色取自网页版 `jnArmory.proc`：左侧秘书舰，右侧是
/// 远征、演习次数和各舰队的舰娘。
class NgaJnArmoryCard extends StatelessWidget {
  const NgaJnArmoryCard({super.key, required this.armory});

  final JnArmory armory;

  static const _portraitWidth = 140.0;
  static const _secretaryWidth = 136.0;

  @override
  Widget build(BuildContext context) {
    // 网页版在 10 寸及以下的屏幕上用小一号的图标。
    final isPhone =
        MediaQuery.sizeOf(context).shortestSide < kCompactBreakpoint;
    final iconSize = isPhone ? 18.0 : 24.0;
    return NgaArmoryFrame(
      contentLeft: _portraitWidth,
      portrait: switch (armory.secretaryUrl) {
        final url? => Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: _secretaryWidth,
          child: NgaArmoryImage(
            url,
            fit: BoxFit.none,
            // 对应网页版的 background-position: 0 25%。
            alignment: const Alignment(-1, -0.5),
          ),
        ),
        _ => null,
      },
      children: [
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NgaArmoryTitle(
              url: JnArmory.siteUrl,
              spans: [
                const TextSpan(text: '提督 ['),
                TextSpan(text: armory.name, style: NgaArmoryFrame.nameStyle),
                TextSpan(
                  text: '] 远征${armory.expeditions}次 演习${armory.exercises}次 ',
                ),
                const TextSpan(
                  text: '[zj.p1p1game.com]',
                  style: TextStyle(color: NgaArmoryFrame.labelColor),
                ),
              ],
            ),
            if (armory.updatedAt case final date?)
              Text(
                NgaArmoryFrame.dateLabel(date),
                style: NgaArmoryFrame.textStyle.merge(NgaArmoryFrame.noteStyle),
              ),
          ],
        ),
        for (final row in armory.fleetRows)
          Wrap(
            spacing: 13,
            runSpacing: 4,
            children: [
              for (final fleet in row)
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final ship in fleet) _buildShip(ship, iconSize),
                  ],
                ),
            ],
          ),
      ],
    );
  }

  static Widget _buildShip(JnShip ship, double size) {
    // 部分图片没有缓存下来，留一个底色格子表示这里有舰娘。
    const missing = ColoredBox(color: Color(0xFF333333));
    final icon = SizedBox.square(
      dimension: size,
      child: switch (ship.iconUrl) {
        final url? => NgaArmoryImage(url, fallback: missing),
        _ => missing,
      },
    );
    if (ship.name.isEmpty) return icon;
    return Tooltip(
      message: ship.name,
      triggerMode: TooltipTriggerMode.tap,
      child: icon,
    );
  }
}
