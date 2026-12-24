import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/wow_character_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 游戏角色 `[cnarmory 服务器 角色]` 等：显示游戏、服务器和角色名。
///
/// 魔兽世界再从 NGA 的缓存读取等级、装等和属性；其他游戏的数据源网页版也已经
/// 取不到，只显示名称。
class NgaArmoryCard extends ConsumerWidget {
  const NgaArmoryCard({
    super.key,
    required this.game,
    required this.region,
    required this.realm,
    required this.name,
  });

  /// 标签里的游戏：`wow` / `d3` / `ow` / `wot` / `jn`。
  final String game;
  final String region;
  final String realm;
  final String name;

  static final _dateFormat = DateFormat('yyyy-MM-dd');

  static const _games = {
    'wow': '魔兽世界',
    'd3': '暗黑破坏神 III',
    'ow': '守望先锋',
    'wot': '坦克世界',
  };

  static const _regions = {
    'cn': '国服',
    'tw': '台服',
    'us': '美服',
    'eu': '欧服',
    'kr': '韩服',
    'xb': 'Xbox',
    'ps': 'PlayStation',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final loading = game == 'wow'
        ? ref.watch(
            wowCharacterProvider((region: region, realm: realm, name: name)),
          )
        : null;
    final character = loading?.value;
    final (title, subtitle) = switch ((game, realm)) {
      // 暗黑 3 的参数是「战网昵称 角色编号」，昵称才是能认出来的名字。
      ('d3', final tag) when tag.isNotEmpty => (tag, '角色 $name'),
      ('wot', 'n') => (name, '北区'),
      ('wot', 's') => (name, '南区'),
      _ => (name, realm),
    };
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final details = character == null ? const <String>[] : _details(character);
    final updatedAt = character?.updatedAt;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(
          context.isAppleStyle ? Dimen.radiusS : Dimen.radiusM,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            [
              ?_games[game],
              ?_regions[region],
              if (subtitle.isNotEmpty) subtitle,
            ].join(' · '),
            style: secondary,
          ),
          Text(
            character?.name ?? title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          for (final detail in details)
            Text(
              detail,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          if (character != null && character.stats.isNotEmpty)
            Wrap(
              spacing: 12,
              runSpacing: 2,
              children: [
                for (final (:label, :value) in [
                  ...character.stats,
                  ...character.professions,
                ])
                  Text('$label $value', style: secondary),
              ],
            ),
          if (loading != null && character == null)
            Text(switch (loading) {
              AsyncError() => '读取失败',
              AsyncData() => '没有这个角色的数据',
              _ => '正在读取角色信息…',
            }, style: secondary),
          if (updatedAt != null)
            Text('数据日期 ${_dateFormat.format(updatedAt)}', style: secondary),
        ],
      ),
    );
  }

  static List<String> _details(WowCharacter character) => [
    [
      if (character.level case final level?) '$level 级',
      character.race,
      character.talent,
      character.className,
    ].where((text) => text.isNotEmpty).join(' '),
    if (character.guild.isNotEmpty) '公会 ${character.guild}',
    [
      if (character.itemLevel case final level?) '装等 $level',
      if (character.achievementPoints case final points?) '成就 $points',
    ].join(' · '),
  ].where((text) => text.isNotEmpty).toList();
}
