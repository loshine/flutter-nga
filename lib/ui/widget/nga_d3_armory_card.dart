import 'package:cached_network_image/cached_network_image.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/utils/route.dart';

/// 暗黑 3 人物卡片，布局和颜色取自网页版 `d3armory.proc`：黑底，左侧职业头像，
/// 右侧依次是技能、装备和两列首饰。颜色固定，不随主题变化。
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

  static final _dateFormat = DateFormat('yyyy-MM-dd');

  /// 头像图片的边长，以及没有被内容盖住的宽度。
  static const _portraitSize = 176.0;
  static const _portraitWidth = 130.0;

  static const _iconSize = 26.0;
  static const _itemSize = Size(28, 56);
  static const _spacing = 3.0;

  static const _textColor = Color(0xFFDCD5C0);
  static const _tagColor = Color(0xFFBA9B6E);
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
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Stack(
        children: [
          if (portraitUrl != null)
            Positioned(
              left: 0,
              bottom: 0,
              width: _portraitSize,
              height: _portraitSize,
              child: _image(portraitUrl),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(_portraitWidth, 4, 4, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                _buildTitle(context),
                Wrap(
                  spacing: _spacing,
                  runSpacing: _spacing,
                  children: [
                    if (character.activeSkills.isNotEmpty ||
                        character.passiveSkills.isNotEmpty)
                      _iconGrid(6, [
                        for (final skill in character.activeSkills)
                          _icon(skill.name, skill.iconUrl, _activeBorder),
                        for (final skill in character.passiveSkills)
                          _icon(skill.name, skill.iconUrl, _passiveBorder),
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
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTitle(BuildContext context) {
    final hero = character.hero;
    final url = profileUrl;
    final title = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '[${hero.summary}] [ '),
          TextSpan(
            text: hero.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          const TextSpan(text: ' / '),
          TextSpan(
            text: battleTag,
            style: const TextStyle(
              color: _tagColor,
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
              if (updatedAt case final date?)
                '数据日期 ${_dateFormat.format(date)}',
            ].join(' '),
            style: const TextStyle(color: _tagColor, fontSize: 10),
          ),
        ],
      ),
      style: const TextStyle(color: _textColor, fontSize: 12, height: 1.4),
    );
    if (url == null) return title;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => Routes.onLinkTap(context, url),
        child: title,
      ),
    );
  }

  /// 每行 [columns] 个图标，放不下时自动换行。
  static Widget _iconGrid(int columns, List<Widget> children) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: columns * _iconSize + (columns - 1) * _spacing,
    ),
    child: Wrap(spacing: _spacing, runSpacing: _spacing, children: children),
  );

  static Widget _itemIcon(D3Item item, Size size) {
    final (border, background) = _qualityColors[item.color] ?? _defaultQuality;
    return _icon(
      item.name,
      item.iconUrl,
      border,
      size: size,
      background: background,
    );
  }

  /// 点按（电脑上为悬停）显示 [name]。
  static Widget _icon(
    String name,
    String url,
    Color border, {
    Size size = const Size.square(_iconSize),
    Color background = Colors.black,
  }) => Tooltip(
    message: name,
    triggerMode: TooltipTriggerMode.tap,
    child: Container(
      width: size.width,
      height: size.height,
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border),
      ),
      child: _image(url),
    ),
  );

  static Widget _image(String url) => CachedNetworkImage(
    imageUrl: url,
    fit: BoxFit.contain,
    fadeInDuration: Duration.zero,
    placeholder: (_, _) => const SizedBox.shrink(),
    errorWidget: (_, _, _) => const SizedBox.shrink(),
  );
}
