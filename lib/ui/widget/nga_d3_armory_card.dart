import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';

/// 暗黑 3 人物卡片，布局和颜色取自网页版 `d3armory.proc`：左侧职业头像，右侧
/// 依次是技能、装备和两列首饰。
class NgaD3ArmoryCard extends StatelessWidget {
  const NgaD3ArmoryCard({
    super.key,
    required this.region,
    required this.battleTag,
    required this.character,
    this.updatedAt,
    this.profileUrl,
  });

  final String region;
  final String battleTag;
  final D3Character character;
  final DateTime? updatedAt;

  /// 官方人物页，点击角色名打开；为 null 时不能点击。
  final String? profileUrl;

  static const _portraitSize = 176.0;
  static const _iconSize = 26.0;
  static const _itemSize = Size(28, 56);

  static const _hardcoreColor = Color(0xFFE05A4E);
  static const _seasonalColor = Color(0xFF7DB85C);

  static const _activeBorder = Color(0xFFCA6D58);
  static const _passiveBorder = Color(0xFF7A5F45);

  /// 装备品质对应的边框和底色。
  static const _qualityColors = {
    'blue': (Color(0xFF90C8D3), Color(0xFF0C1119)),
    'green': (Color(0xFFAEC75C), Color(0xFF131D07)),
    'orange': (Color(0xFFD8B954), Color(0xFF211408)),
    'yellow': (Color(0xFFCDC75A), Color(0xFF1D1807)),
  };
  static const _defaultQuality = (_passiveBorder, Colors.black);

  /// 首饰在最后排成两列，顺序与网页版一致。
  static const _jewelrySlots = ['waist', 'neck', 'rightFinger', 'leftFinger'];

  @override
  Widget build(BuildContext context) {
    final portraitUrl = character.hero.portraitUrl;
    final jewelry = [
      for (final slot in _jewelrySlots)
        ...character.items.where((item) => item.slot == slot),
    ];
    return NgaArmoryFrame(
      portrait: portraitUrl == null
          ? null
          : Positioned(
              left: 0,
              bottom: 0,
              width: _portraitSize,
              height: _portraitSize,
              child: NgaArmoryImage(portraitUrl),
            ),
      children: [
        NgaArmoryTitle(url: profileUrl, spans: _titleSpans()),
        Wrap(
          spacing: NgaArmoryFrame.spacing,
          runSpacing: NgaArmoryFrame.spacing,
          children: [
            if (character.activeSkills.isNotEmpty ||
                character.passiveSkills.isNotEmpty)
              _iconGrid(6, [
                for (final skill in character.activeSkills)
                  _skillIcon(skill, _activeBorder),
                for (final skill in character.passiveSkills)
                  _skillIcon(skill, _passiveBorder),
              ]),
            for (final item in character.items)
              if (!_jewelrySlots.contains(item.slot))
                _itemIcon(item, _itemSize),
            if (jewelry.isNotEmpty)
              _iconGrid(2, [
                for (final item in jewelry)
                  _itemIcon(item, const Size.square(_iconSize)),
              ]),
          ],
        ),
      ],
    );
  }

  List<InlineSpan> _titleSpans() {
    final hero = character.hero;
    return [
      TextSpan(text: '[${hero.summary}] [ '),
      TextSpan(text: hero.name, style: NgaArmoryFrame.nameStyle),
      const TextSpan(text: ' / '),
      TextSpan(
        text: battleTag,
        style: const TextStyle(
          color: NgaArmoryFrame.labelColor,
          fontWeight: FontWeight.bold,
        ),
      ),
      const TextSpan(text: ' ]'),
      if (hero.isHardcore)
        const TextSpan(
          text: ' [专家]',
          style: TextStyle(color: _hardcoreColor),
        ),
      if (hero.isSeasonal)
        const TextSpan(
          text: ' [赛季]',
          style: TextStyle(color: _seasonalColor),
        ),
      TextSpan(
        text: [
          ' ($region)',
          if (updatedAt case final date?) NgaArmoryFrame.dateLabel(date),
        ].join(' '),
        style: NgaArmoryFrame.noteStyle,
      ),
    ];
  }

  /// 每行 [columns] 个图标，放不下时自动换行。
  static Widget _iconGrid(int columns, List<Widget> children) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: columns * _iconSize + (columns - 1) * NgaArmoryFrame.spacing,
    ),
    child: Wrap(
      spacing: NgaArmoryFrame.spacing,
      runSpacing: NgaArmoryFrame.spacing,
      children: children,
    ),
  );

  static Widget _skillIcon(D3Skill skill, Color borderColor) => NgaArmoryIcon(
    name: skill.name,
    url: skill.iconUrl,
    size: const Size.square(_iconSize),
    borderColor: borderColor,
  );

  static Widget _itemIcon(D3Item item, Size size) {
    final (border, background) = _qualityColors[item.color] ?? _defaultQuality;
    return NgaArmoryIcon(
      name: item.name,
      url: item.iconUrl,
      size: size,
      borderColor: border,
      backgroundColor: background,
    );
  }
}
