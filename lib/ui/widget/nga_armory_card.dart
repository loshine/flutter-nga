import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 按服务器和角色名读取魔兽世界角色，没有数据时返回 null。
typedef WowCharacterLoader = Future<WowCharacter?> Function({
  required String region,
  required String realm,
  required String name,
});

/// 游戏角色 `[cnarmory 服务器 角色]` 等：显示游戏、服务器和角色名。
///
/// 魔兽世界再从 NGA 的缓存读取等级、装等和属性；其他游戏的数据源网页版也已经
/// 取不到，只显示名称。
class NgaArmoryCard extends StatefulWidget {
  const NgaArmoryCard({
    super.key,
    required this.game,
    required this.region,
    required this.realm,
    required this.name,
    this.loader,
  });

  /// 标签里的游戏：`wow` / `d3` / `ow` / `wot` / `jn`。
  final String game;
  final String region;
  final String realm;
  final String name;

  @visibleForTesting
  final WowCharacterLoader? loader;

  /// 本次运行中读取过的角色，列表滚动回来时直接显示，不重复请求。
  static final _cache = <(String, String, String), WowCharacter?>{};

  @visibleForTesting
  static void clearCache() => _cache.clear();

  @override
  State<NgaArmoryCard> createState() => _NgaArmoryCardState();
}

class _NgaArmoryCardState extends State<NgaArmoryCard> {
  WowCharacter? _character;
  var _loading = false;
  var _failed = false;

  (String, String, String) get _key =>
      (widget.region, widget.realm, widget.name);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant NgaArmoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game != widget.game ||
        (oldWidget.region, oldWidget.realm, oldWidget.name) != _key) {
      _load();
    }
  }

  Future<void> _load() async {
    final key = _key;
    _character = NgaArmoryCard._cache[key];
    _failed = false;
    _loading = widget.game == 'wow' && !NgaArmoryCard._cache.containsKey(key);
    if (!_loading) return;
    WowCharacter? character;
    var failed = false;
    try {
      final loader = widget.loader ?? Data().resourceRepository.getWowCharacter;
      character = await loader(
        region: widget.region,
        realm: widget.realm,
        name: widget.name,
      );
      NgaArmoryCard._cache[key] = character;
    } catch (error) {
      // 网络错误不写入缓存，下次显示时重试。
      failed = true;
      debugPrint('读取角色信息失败: $error');
    }
    if (!mounted || key != _key) return;
    setState(() {
      _character = character;
      _loading = false;
      _failed = failed;
    });
  }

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

  /// 暗黑 3 的参数是「战网昵称 角色编号」，昵称才是能认出来的名字。
  bool get _hasBattleTag => widget.game == 'd3' && widget.realm.isNotEmpty;

  String get _title => _hasBattleTag ? widget.realm : widget.name;

  String get _subtitle => switch ((widget.game, widget.realm)) {
    ('d3', _) when _hasBattleTag => '角色 ${widget.name}',
    ('wot', 'n') => '北区',
    ('wot', 's') => '南区',
    (_, final realm) => realm,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final character = _character;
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
              ?_games[widget.game],
              ?_regions[widget.region],
              if (_subtitle.isNotEmpty) _subtitle,
            ].join(' · '),
            style: secondary,
          ),
          Text(
            character?.name ?? _title,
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
          if (widget.game == 'wow' && character == null)
            Text(
              _loading
                  ? '正在读取角色信息…'
                  : _failed
                  ? '读取失败'
                  : '没有这个角色的数据',
              style: secondary,
            ),
          if (updatedAt != null)
            Text('数据日期 ${_formatDate(updatedAt)}', style: secondary),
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

  static String _formatDate(DateTime date) =>
      '${date.year}-${'${date.month}'.padLeft(2, '0')}-'
      '${'${date.day}'.padLeft(2, '0')}';
}
