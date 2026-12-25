import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';

/// 坦克世界玩家卡片，布局和颜色取自网页版 `wotArmory.proc`：左侧国家背景，右侧
/// 是各车型的效率和最近使用的坦克。
class NgaWotArmoryCard extends StatelessWidget {
  const NgaWotArmoryCard({
    super.key,
    required this.region,
    required this.realm,
    required this.armory,
  });

  final String region;

  /// `n` 北区或 `s` 南区。
  final String realm;
  final WotArmory armory;

  static const _backgroundSize = 188.0;
  static const _masterSize = 25.0;
  static const _tankSize = Size(132, 33);
  static const _tankIconSize = Size(124, 31);
  static const _tankBorder = BorderSide(color: Color(0xFF444444));

  /// 效率不高于各档数值时的颜色。
  static const _ratingColors = [
    (60, Color(0xFFBB0022)),
    (80, Color(0xFFFF3333)),
    (100, Color(0xFF22BB22)),
    (120, Color(0xFF55FF55)),
    (140, Color(0xFF66AAFF)),
    (160, Color(0xFFCC44FF)),
    (180, Color(0xFFDDCC00)),
  ];
  static const _topRatingColor = Color(0xFFFFAA33);
  static const _noRatingColor = Color(0xFF666666);

  static Color _ratingColor(String rating) {
    final value = double.tryParse(rating)?.truncate() ?? 0;
    if (value == 0) return _noRatingColor;
    for (final (limit, color) in _ratingColors) {
      if (value <= limit) return color;
    }
    return _topRatingColor;
  }

  @override
  Widget build(BuildContext context) {
    return NgaArmoryFrame(
      portrait: switch (armory.backgroundUrl) {
        final url? => Positioned(
          left: -10,
          top: -30,
          width: _backgroundSize,
          height: _backgroundSize,
          child: NgaArmoryImage(url),
        ),
        _ => null,
      },
      children: [
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NgaArmoryTitle(
              url: WotArmory.profileUrl(armory.name),
              spans: _titleSpans(),
            ),
            for (final rating in armory.ratings) _buildRating(rating),
            if (armory.updatedAt case final date?)
              Text(
                NgaArmoryFrame.dateLabel(date),
                style: NgaArmoryFrame.textStyle.merge(NgaArmoryFrame.noteStyle),
              ),
          ],
        ),
        Wrap(children: armory.tanks.map(_buildTank).toList()),
      ],
    );
  }

  List<InlineSpan> _titleSpans() => [
    TextSpan(text: '($region) ', style: NgaArmoryFrame.noteStyle),
    TextSpan(
      text: [
        realm == 'n' ? '北区' : '南区',
        armory.clan,
        armory.rank,
        '[',
      ].where((text) => text.isNotEmpty).join(' '),
    ),
    TextSpan(text: armory.name, style: NgaArmoryFrame.nameStyle),
    const TextSpan(text: ']'),
  ];

  static Widget _buildRating(
    ({String label, String description, String value}) rating,
  ) {
    final text = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${rating.label} ',
            style: const TextStyle(color: NgaArmoryFrame.labelColor),
          ),
          TextSpan(
            text: rating.value,
            style: TextStyle(color: _ratingColor(rating.value)),
          ),
        ],
      ),
      style: NgaArmoryFrame.textStyle,
    );
    if (rating.description.isEmpty) return text;
    return Tooltip(
      message: rating.description,
      triggerMode: TooltipTriggerMode.tap,
      child: text,
    );
  }

  static Widget _buildTank(WotTank tank) {
    const lineStyle = TextStyle(
      color: NgaArmoryFrame.textColor,
      fontSize: 12,
      height: 1.2,
    );
    return Tooltip(
      message: tank.summary,
      triggerMode: TooltipTriggerMode.tap,
      child: Container(
        width: _tankSize.width,
        height: _tankSize.height,
        clipBehavior: Clip.hardEdge,
        decoration: const BoxDecoration(
          border: Border(top: _tankBorder, bottom: _tankBorder),
        ),
        child: Stack(
          children: [
            if (tank.iconUrl case final url?)
              Positioned(
                left: 25,
                top: 0,
                width: _tankIconSize.width,
                height: _tankIconSize.height,
                child: NgaArmoryImage(url),
              ),
            if (tank.masterUrl case final url?)
              Positioned(
                left: 6,
                top: 0,
                width: _masterSize,
                height: _masterSize,
                child: NgaArmoryImage(url),
              ),
            Positioned(
              right: 10,
              top: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    tank.rating,
                    style: lineStyle.copyWith(color: _ratingColor(tank.rating)),
                  ),
                  Text(tank.seasonBattles, style: lineStyle),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
