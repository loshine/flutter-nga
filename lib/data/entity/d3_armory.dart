import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/armory_cache.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 暗黑 3 人物卡片的数据，来自 NGA 缓存的英雄榜（网页版 `d3armory`）。
///
/// 找到指定的角色时有 [character]；没有指定角色或找不到时只有账号下的 [heroes]。
class D3Armory {
  const D3Armory({this.character, this.heroes = const [], this.updatedAt});

  final D3Character? character;
  final List<D3Hero> heroes;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  static final _idRegex = RegExp(r'^\d+$');

  /// [hero] 是角色编号；否则为角色名，要先从账号的角色列表查出编号。
  static bool isHeroId(String hero) => _idRegex.hasMatch(hero);

  /// 账号（[heroId] 为 null）或角色的缓存地址；[battleTag] 为 `昵称#1234` 或
  /// `昵称-1234`。
  static String cacheUrl({
    required String region,
    required String battleTag,
    String? heroId,
  }) => ArmoryCache.url(
    region: region,
    path:
        'api/d3/profile/${_encodeTag(battleTag)}/'
        '${heroId == null ? '' : 'hero/$heroId'}',
  );

  /// 官方人物页；国服的已经关闭，返回 null。
  static String? profileUrl({
    required String region,
    required String battleTag,
    required String hero,
  }) {
    final host = switch (region) {
      'tw' => 'kr',
      'us' || 'eu' => region,
      _ => null,
    };
    if (host == null || !isHeroId(hero)) return null;
    return 'https://$host.diablo3.blizzard.com/zh-tw/profile/'
        '${_encodeTag(battleTag)}/hero/$hero';
  }

  static String _encodeTag(String battleTag) =>
      Uri.encodeComponent(battleTag.replaceFirst('#', '-'));

  static D3Armory? fromHeroScript(String script) {
    final data = ArmoryCache.parse(script);
    if (data == null || asJsonInt(data.json['id']) == null) return null;
    return D3Armory(
      character: D3Character.fromJson(data.json),
      updatedAt: data.updatedAt,
    );
  }

  /// 账号的缓存以角色名分组：`{"角色名": [{角色}, …], …}`。
  static D3Armory? fromProfileScript(String script) {
    final data = ArmoryCache.parse(script);
    if (data == null) return null;
    final heroes = [
      for (final group in data.json.values)
        if (group is List)
          for (final hero in group)
            if (hero is Map && asJsonInt(hero['id']) != null)
              D3Hero.fromJson(Map<String, dynamic>.from(hero)),
    ];
    if (heroes.isEmpty) return null;
    return D3Armory(heroes: heroes, updatedAt: data.updatedAt);
  }
}

/// 角色的基本信息。
class D3Hero {
  const D3Hero({
    required this.id,
    required this.name,
    this.classSlug = '',
    this.isFemale = false,
    this.level = 0,
    this.paragonLevel = 0,
    this.isHardcore = false,
    this.isSeasonal = false,
  });

  D3Hero.fromJson(Map<String, dynamic> json)
    : this(
        id: asJsonInt(json['id']) ?? 0,
        name: json['name']?.toString() ?? '',
        classSlug: json['class']?.toString() ?? '',
        isFemale: asJsonInt(json['gender']) == 1,
        level: asJsonInt(json['level']) ?? 0,
        paragonLevel: asJsonInt(json['paragonLevel']) ?? 0,
        isHardcore: json['hardcore'] == true,
        isSeasonal: json['seasonal'] == true,
      );

  static const _classes = {
    'barbarian': '野蛮人', 'demon-hunter': '猎魔人', 'witch-doctor': '巫医', //
    'monk': '武僧', 'wizard': '魔法师', 'crusader': '圣教军',
    // 网页版漏了死灵法师，显示为 undefined。
    'necromancer': '死灵法师',
  };

  final int id;
  final String name;
  final String classSlug;
  final bool isFemale;
  final int level;
  final int paragonLevel;

  /// 专家模式。
  final bool isHardcore;

  /// 赛季角色。
  final bool isSeasonal;

  /// 例如 `lv70/813 魔法师`。
  String get summary => [
    'lv$level/$paragonLevel',
    if (classSlug.isNotEmpty) _classes[classSlug] ?? classSlug,
  ].join(' ');

  /// 网页版的职业头像，死灵法师没有。
  String? get portraitUrl => classSlug.isEmpty || classSlug == 'necromancer'
      ? null
      : '$ngaImage4Origin/ngabbs/nga_classic/d3/'
            '${classSlug.replaceAll('-', '')}_${isFemale ? 'female' : 'male'}.jpg';
}

/// 角色的技能与装备。
class D3Character {
  const D3Character({
    required this.hero,
    this.activeSkills = const [],
    this.passiveSkills = const [],
    this.items = const [],
  });

  factory D3Character.fromJson(Map<String, dynamic> json) {
    final skills = json['skills'];
    final items = json['items'];
    return D3Character(
      hero: D3Hero.fromJson(json),
      activeSkills: _skills(skills is Map ? skills['active'] : null),
      passiveSkills: _skills(skills is Map ? skills['passive'] : null),
      items: [
        if (items is Map)
          for (final MapEntry(key: slot, value: item) in items.entries)
            if (item case {'icon': final String icon, 'name': final name}
                when icon.isNotEmpty)
              D3Item(
                slot: '$slot',
                name: '$name',
                iconUrl: '$_iconBase/items/small/$icon.png',
                color: item['displayColor']?.toString() ?? '',
              ),
      ],
    );
  }

  /// 网页版用的 `media.blizzard.com` 不支持 https，这里是同一批图片。
  static const _iconBase = 'https://assets.diablo3.blizzard.com/d3/icons';

  final D3Hero hero;
  final List<D3Skill> activeSkills;
  final List<D3Skill> passiveSkills;
  final List<D3Item> items;

  // 没有选择技能的位置是空对象或空数组。
  static List<D3Skill> _skills(Object? list) => [
    if (list is List)
      for (final entry in list)
        if (entry case {
          'skill': {'icon': final String icon, 'name': final name},
        })
          D3Skill(
            name: [
              '$name',
              if (entry['rune'] case {'name': final rune}) '$rune',
            ].join(' / '),
            iconUrl: '$_iconBase/skills/42/$icon.png',
          ),
  ];
}

class D3Skill {
  const D3Skill({required this.name, required this.iconUrl});

  /// 技能名，主动技能带符文名。
  final String name;
  final String iconUrl;
}

class D3Item {
  const D3Item({
    required this.slot,
    required this.name,
    required this.iconUrl,
    this.color = '',
  });

  /// 部位，如 `head`、`leftFinger`。
  final String slot;
  final String name;
  final String iconUrl;

  /// 品质颜色，如 `orange`、`green`。
  final String color;
}
