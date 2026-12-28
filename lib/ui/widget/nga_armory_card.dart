import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/armory_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/nga_d3_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_jn_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_ow_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_skzy_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_wot_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_wow_armory_card.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';

/// 游戏角色 `[cnarmory 服务器 角色]` 等：显示游戏、服务器和角色名。
///
/// 能从 NGA 的缓存读到人物时，魔兽世界改用 [NgaWowArmoryCard]，暗黑 3 改用
/// [NgaD3ArmoryCard]，守望先锋改用 [NgaOwArmoryCard]，坦克世界改用
/// [NgaWotArmoryCard]，战舰少女改用 [NgaJnArmoryCard]，深空之眼改用
/// [NgaSkzyArmoryCard]；暗黑 3 只读到账号时列出角色。读不到时只显示名称。
class NgaArmoryCard extends ConsumerWidget {
  const NgaArmoryCard({
    super.key,
    required this.game,
    required this.region,
    required this.realm,
    required this.name,
  });

  /// 标签里的游戏：`wow` / `d3` / `ow` / `wot` / `jn` / `skzy`。
  final String game;
  final String region;
  final String realm;
  final String name;

  static const _games = {
    'wow': '魔兽世界',
    'd3': '暗黑破坏神 III',
    'ow': '守望先锋',
    'wot': '坦克世界',
    'jn': '战舰少女',
    'skzy': '深空之眼',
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
    final AsyncValue<Object?>? loading = switch (game) {
      'wow' => ref.watch(
        wowCharacterProvider((region: region, realm: realm, name: name)),
      ),
      'd3' => ref.watch(
        d3ArmoryProvider((region: region, battleTag: realm, hero: name)),
      ),
      'ow' => ref.watch(owArmoryProvider((region: region, battleTag: name))),
      'wot' => ref.watch(wotArmoryProvider((realm: realm, name: name))),
      'jn' => ref.watch(jnArmoryProvider((realm: realm, uid: name))),
      // 深空之眼的参数是「标签里的密钥 / 发帖人的用户编号」。
      'skzy' => ref.watch(
        skzyArmoryProvider((userId: int.tryParse(name) ?? 0, key: realm)),
      ),
      _ => null,
    };
    final data = loading?.value;
    final profileUrl = switch (game) {
      'd3' => D3Armory.profileUrl(region: region, battleTag: realm, hero: name),
      'ow' => OwArmory.profileUrl(region: region, battleTag: name),
      'wot' => WotArmory.profileUrl(name),
      _ => null,
    };
    if (data is WowCharacter) {
      return NgaWowArmoryCard(region: region, character: data);
    }
    if (data is OwArmory) {
      return NgaOwArmoryCard(region: region, battleTag: name, armory: data);
    }
    if (data is WotArmory) {
      return NgaWotArmoryCard(region: region, realm: realm, armory: data);
    }
    if (data is JnArmory) return NgaJnArmoryCard(armory: data);
    if (data is SkzyArmory) return NgaSkzyArmoryCard(armory: data);
    if (data case D3Armory(character: final character?, :final updatedAt)) {
      return NgaD3ArmoryCard(
        region: region,
        battleTag: realm,
        character: character,
        updatedAt: updatedAt,
        profileUrl: profileUrl,
      );
    }
    final (title, subtitle) = switch ((game, realm)) {
      // 暗黑 3 的参数是「战网昵称 角色编号」，昵称才是能认出来的名字。
      ('d3', final tag) => (tag, name.isEmpty ? '' : '角色 $name'),
      ('wot', 'n') => (name, '北区'),
      ('wot', 's') => (name, '南区'),
      ('skzy', _) => ('用户 $name', ''),
      _ => (name, realm),
    };
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final (heroes, updatedAt) = switch (data) {
      D3Armory(:final heroes, :final updatedAt) => (heroes, updatedAt),
      _ => (const <D3Hero>[], null),
    };
    final radius = BorderRadius.circular(
      context.isAppleStyle ? Dimen.radiusS : Dimen.radiusM,
    );
    final content = SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            if (heroes.isNotEmpty)
              Wrap(
                spacing: 12,
                runSpacing: 2,
                children: [
                  for (final hero in heroes)
                    Text('${hero.name} ${hero.summary}', style: secondary),
                ],
              ),
            if (loading != null && data == null)
              if (loading is AsyncLoading)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppActivityIndicator(radius: 8, strokeWidth: 2),
                    const SizedBox(width: 8),
                    Flexible(child: Text('正在读取角色信息…', style: secondary)),
                  ],
                )
              else
                Text(switch (loading) {
                  AsyncError() => '读取失败',
                  AsyncData() => '没有这个角色的数据',
                  _ => '正在读取角色信息…',
                }, style: secondary),
            if (updatedAt != null)
              Text(NgaArmoryFrame.dateLabel(updatedAt), style: secondary),
          ],
        ),
      ),
    );
    final card = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: profileUrl == null
            ? content
            : InkWell(
                borderRadius: radius,
                onTap: () => Routes.onLinkTap(context, profileUrl),
                child: content,
              ),
      ),
    );
    if (profileUrl == null) return card;
    return Semantics(button: true, child: card);
  }
}
