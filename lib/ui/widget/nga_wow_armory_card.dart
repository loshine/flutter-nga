import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';

/// 魔兽世界人物卡片，布局和颜色取自网页版 `armory.proc_v3`：左侧头像，右侧依次
/// 是标题、天赋、装备、属性与专业。
class NgaWowArmoryCard extends StatelessWidget {
  const NgaWowArmoryCard({
    super.key,
    required this.region,
    required this.character,
  });

  final String region;
  final WowCharacter character;

  static const _iconSize = Size.square(22);
  static const _avatarSize = 84.0;

  /// 横幅头像宽 230，左边的 50 不显示。
  static const _insetWidth = 180.0;

  /// 横幅头像会伸到文字下面，网页版也是如此；这里向右渐隐，避免文字看不清。
  static const _insetFade = LinearGradient(
    colors: [Colors.transparent, Colors.black],
    stops: [
      (NgaArmoryFrame.portraitWidth - 30) / _insetWidth,
      NgaArmoryFrame.portraitWidth / _insetWidth,
    ],
  );

  static const _achievementIconUrl =
      '$ngaImage4Origin/ngabbs/nga_classic/achievements.gif';

  static const _guildColor = Color(0xFFFFD280);
  static const _professionColor = Color(0xFFAF9879);

  /// 网页版为 #555，在黑底上看不清，这里调亮。
  static const _dimColor = Color(0xFF8A8A8A);

  static const _classColors = {
    1: Color(0xFFC69B6D),
    2: Color(0xFFF48CBA),
    3: Color(0xFFAAD372),
    4: Color(0xFFFFF468),
    5: Color(0xFFFFFFFF),
    6: Color(0xFFC41E3B),
    7: Color(0xFF2359FF),
    8: Color(0xFF68CCEF),
    9: Color(0xFF9382C9),
    11: Color(0xFFFF7C0A),
  };

  static const _qualityColors = {
    0: Color(0xFF9D9D9D),
    1: Color(0xFFFFFFFF),
    2: Color(0xFF1EFF00),
    3: Color(0xFF0070DD),
    4: Color(0xFFA335EE),
    5: Color(0xFFFF8000),
    6: Color(0xFFE5CC80),
    7: Color(0xFFE5CC80),
  };
  static const _defaultBorder = Color(0xFF888888);

  @override
  Widget build(BuildContext context) {
    return NgaArmoryFrame(
      portrait: Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: _insetWidth,
        child: _buildPortrait(),
      ),
      children: [
        NgaArmoryTitle(url: character.profileUrl, spans: _titleSpans()),
        for (final talents in character.talents) _buildTalents(talents),
        if (character.items.isNotEmpty || character.itemLevel != null)
          _iconRow([
            for (final item in character.items) _icon(item),
            if (character.itemLevel case final level?)
              _stat('Avg lv', ' $level'),
          ]),
        Wrap(
          spacing: 8,
          children: [
            for (final (:label, :value) in character.stats) _stat(label, value),
            for (final (:label, :value, :recipes) in character.professions)
              _stat(label, value, note: recipes, labelColor: _professionColor),
            if (character.achievementPoints case final points?)
              Text.rich(
                TextSpan(
                  children: [
                    const WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: SizedBox.square(
                        dimension: 12,
                        child: NgaArmoryImage(_achievementIconUrl),
                      ),
                    ),
                    TextSpan(text: ' $points', semanticsLabel: '成就 $points'),
                  ],
                ),
                style: NgaArmoryFrame.textStyle,
              ),
          ],
        ),
      ],
    );
  }

  List<InlineSpan> _titleSpans() {
    final [before, ...rest] = character.titleFormat.split('%s');
    final after = rest.join();
    final summary = [
      if (character.level case final level?) 'lv$level',
      character.race,
      character.spec,
      character.className,
    ].where((text) => text.isNotEmpty).join(' ');
    return [
      TextSpan(text: '($region) ', style: NgaArmoryFrame.noteStyle),
      if (character.realm.isNotEmpty) TextSpan(text: '[${character.realm}] '),
      if (character.guild.isNotEmpty)
        TextSpan(
          text: '[${character.guild}] ',
          style: const TextStyle(color: _guildColor),
        ),
      if (summary.isNotEmpty)
        TextSpan(
          text: '[$summary] ',
          style: TextStyle(color: _classColors[character.classId]),
        ),
      TextSpan(text: '[$before'),
      TextSpan(text: character.name, style: NgaArmoryFrame.nameStyle),
      TextSpan(text: '$after]'),
      if (character.updatedAt case final date?)
        TextSpan(
          text: ' ${NgaArmoryFrame.dateLabel(date)}',
          style: NgaArmoryFrame.noteStyle,
        ),
    ];
  }

  Widget _buildTalents(WowTalents talents) => _iconRow([
    Text.rich(
      TextSpan(
        children: [
          for (final (index, spec) in talents.specs.indexed) ...[
            if (index > 0) const TextSpan(text: ' / '),
            TextSpan(
              text: spec.name,
              style: spec.isSelected ? null : const TextStyle(color: _dimColor),
            ),
          ],
          TextSpan(text: ': ${talents.points}'),
        ],
      ),
      style: NgaArmoryFrame.textStyle,
    ),
    for (final icon in talents.icons) _icon(icon),
    if (talents.glyphs.isNotEmpty) const SizedBox(width: 4),
    for (final icon in talents.glyphs) _icon(icon),
  ]);

  static Widget _iconRow(List<Widget> children) => Wrap(
    spacing: NgaArmoryFrame.spacing,
    runSpacing: NgaArmoryFrame.spacing,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );

  static Widget _icon(WowIcon icon) => NgaArmoryIcon(
    name: icon.name,
    url: icon.url,
    size: _iconSize,
    borderColor: _qualityColors[icon.quality] ?? _defaultBorder,
  );

  static Widget _stat(
    String label,
    String value, {
    String note = '',
    Color labelColor = NgaArmoryFrame.labelColor,
  }) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$label:',
          style: TextStyle(color: labelColor),
        ),
        TextSpan(text: value),
        if (note.isNotEmpty)
          TextSpan(
            text: ' $note',
            style: const TextStyle(color: _dimColor, fontSize: 10),
          ),
      ],
    ),
    style: NgaArmoryFrame.textStyle,
  );

  /// 依次尝试角色的横幅头像、种族头像和职业图标，网页版的头像地址都已失效。
  Widget _buildPortrait() {
    Widget portrait = const SizedBox.shrink();
    for (final url in [character.classIconUrl, character.avatarUrl]) {
      if (url == null) continue;
      final fallback = portrait;
      portrait = Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: NgaArmoryFrame.portraitWidth,
          child: Center(
            child: SizedBox.square(
              dimension: _avatarSize,
              child: NgaArmoryImage(
                url,
                fit: BoxFit.scaleDown,
                fallback: fallback,
              ),
            ),
          ),
        ),
      );
    }
    final insetUrl = character.insetUrl;
    if (insetUrl == null) return portrait;
    return Container(
      foregroundDecoration: const BoxDecoration(gradient: _insetFade),
      child: NgaArmoryImage(
        insetUrl,
        fit: BoxFit.none,
        alignment: Alignment.bottomRight,
        fallback: portrait,
      ),
    );
  }
}
