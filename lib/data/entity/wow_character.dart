import 'package:flutter_nga/data/entity/armory_cache.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

/// 带名称的小图标：装备、天赋或雕文。旧格式的装备没有名称。
typedef WowIcon = ({String name, String url, int? quality});

typedef WowSpec = ({String name, bool isSelected});

/// 魔兽世界角色，来自 NGA 缓存的英雄榜数据（网页版 `js_armory.js`）。
///
/// 缓存有两种格式：旧的（2014 年及以前的国服）按 `profile`、`item` 等分组，对应
/// 网页版 `armory.proc_v2`；新的字段在最外层，对应 `armory.proc_v3`。
class WowCharacter {
  const WowCharacter({
    required this.name,
    this.titleFormat = '%s',
    this.realm = '',
    this.guild = '',
    this.level,
    this.race = '',
    this.className = '',
    this.classId,
    this.spec = '',
    this.insetUrl,
    this.avatarUrl,
    this.profileUrl,
    this.talents = const [],
    this.items = const [],
    this.itemLevel,
    this.achievementPoints,
    this.stats = const [],
    this.professions = const [],
    this.updatedAt,
  });

  final String name;

  /// 带头衔的角色名，`%s` 为角色名的位置。
  final String titleFormat;
  final String realm;
  final String guild;
  final int? level;
  final String race;
  final String className;

  /// 职业编号，决定职业颜色；无法识别时为 null。
  final int? classId;

  /// 当前专精。
  final String spec;

  /// 角色的横幅头像，很久没有登录的角色已经被官方删除。
  final String? insetUrl;

  /// 种族与性别的通用头像。
  final String? avatarUrl;

  /// 官方人物页，缓存里没有服务器英文名时为 null。
  final String? profileUrl;

  final List<WowTalents> talents;
  final List<WowIcon> items;

  /// 已装备物品的平均等级。
  final int? itemLevel;
  final int? achievementPoints;
  final List<({String label, String value})> stats;

  /// [recipes] 是已学会的配方数量，没有时为空。
  final List<({String label, String value, String recipes})> professions;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  /// 职业图标，缓存里没有头像时使用。
  String? get classIconUrl {
    final icon = _classIcons[classId];
    return icon == null ? null : _iconUrl('classicon_$icon');
  }

  /// 网页版的图标和头像地址都已失效，改用官方仍在提供的图片。
  static const _renderBase = 'https://render.worldofwarcraft.com';

  static String _iconUrl(String icon) =>
      '$_renderBase/icons/56/${icon.replaceFirst(_jpgRegex, '')}.jpg';

  static final _jpgRegex = RegExp(r'\.jpg$');
  static final _realmSlugRegex = RegExp(r'/static-render/\w+/([^/]+)/');
  static final _raceGenderRegex = RegExp(r'/(\d+-\d+)\.jpg$');

  static const _races = {
    1: '人类', 2: '兽人', 3: '矮人', 4: '暗夜精灵', 5: '亡灵', 6: '牛头人', //
    7: '侏儒', 8: '巨魔', 9: '地精', 10: '血精灵', 11: '德莱尼', 22: '狼人',
    24: '熊猫人', 25: '熊猫人', 26: '熊猫人',
  };
  static const _classes = {
    1: '战士', 2: '圣骑士', 3: '猎人', 4: '潜行者', 5: '牧师', 6: '死亡骑士', //
    7: '萨满祭司', 8: '法师', 9: '术士', 10: '武僧', 11: '德鲁伊', 12: '恶魔猎手',
  };
  static const _classIcons = {
    1: 'warrior', 2: 'paladin', 3: 'hunter', 4: 'rogue', 5: 'priest', //
    6: 'deathknight', 7: 'shaman', 8: 'mage', 9: 'warlock', 10: 'monk',
    11: 'druid', 12: 'demonhunter',
  };
  static const _statLabels = {
    'health': '生命', 'power': '能量', 'str': '力', 'agi': '敏', 'int': '智', //
    'sta': '耐', 'armor': '护甲', 'mainHandDps': '伤害', 'attackPower': '攻强',
    'crit': '爆击', 'haste': '急速', 'mastery': '精通', 'multistrike': '溅射',
    'spellPower': '法强', 'spellCrit': '法爆',
  };

  /// 网页版不显示急救和钓鱼。
  static const _hiddenProfessionIcons = {
    'spell_holy_sealofsacrifice',
    'trade_fishing',
  };

  /// 缓存文件的地址，与网页版 `armory.get` 一致。
  static String cacheUrl({
    required String region,
    required String realm,
    required String name,
  }) {
    final character =
        '${Uri.encodeComponent(realm)}/${Uri.encodeComponent(name)}';
    return ArmoryCache.url(
      region: region,
      path: region == 'cn'
          ? 'wow/zh/character/$character/advanced'
          : 'wow/character/$character'
                '?fields=guild,items,professions,stats,talents,titles,stats',
    );
  }

  /// 解析缓存文件，没有角色数据时返回 null。
  static WowCharacter? fromScript(String script, {String region = 'cn'}) {
    final data = ArmoryCache.parse(script);
    return data == null
        ? null
        : fromJson(data.json, region: region, updatedAt: data.updatedAt);
  }

  static WowCharacter? fromJson(
    Map<String, dynamic> json, {
    String region = 'cn',
    DateTime? updatedAt,
  }) => switch (json['profile']) {
    final Map profile => _fromGrouped(json, profile, region, updatedAt),
    _ => _fromFlat(json, region, updatedAt),
  };

  static WowCharacter? _fromGrouped(
    Map<String, dynamic> json,
    Map profile,
    String region,
    DateTime? updatedAt,
  ) {
    final name = _text(profile['name']);
    if (name.isEmpty) return null;
    final title = _text(profile['title']);
    final className = _text(profile['className']);
    final items = json['item'];
    final stats = json['statAdv'];
    // 头像地址里有服务器的英文名，末尾是「种族-性别」。
    final avatar = _text(profile['avatar']);
    final raceGender = _raceGenderRegex.firstMatch(avatar)?.group(1);
    return WowCharacter(
      name: name,
      titleFormat: title.isEmpty ? '%s' : '%s $title',
      realm: _text(profile['realm']),
      guild: _text(profile['guild']),
      level: asJsonInt(profile['level']),
      race: _text(profile['race']),
      className: className,
      classId: asJsonInt(profile['classId']) ?? _classIdOf(className),
      spec: _text(profile['spec']),
      avatarUrl: raceGender == null ? null : _avatarUrl(raceGender),
      profileUrl: _profileUrl(
        region: region,
        realmSlug: _realmSlugRegex.firstMatch(avatar)?.group(1),
        name: name,
      ),
      talents: [
        if (json['talent'] case final Map groups)
          for (final MapEntry(:key, :value) in groups.entries)
            ?_groupedTalents(_text(key), value),
      ],
      items: [
        if (items is Map)
          for (final item in items.values)
            // [品质, 编号, 参数, 图标]，没有品质时为 [编号, 参数, 图标]。
            if (item is List)
              if (_text(item.elementAtOrNull(3)) case final icon
                  when icon.isNotEmpty)
                (name: '', url: _iconUrl(icon), quality: asJsonInt(item[0]))
              else if (_text(item.elementAtOrNull(2)) case final icon
                  when icon.isNotEmpty)
                (name: '', url: _iconUrl(icon), quality: null),
      ],
      itemLevel: items is Map ? asJsonInt(items['avgLevel']) : null,
      achievementPoints: asJsonInt(profile['achievements']),
      stats: [
        if (stats is Map)
          for (final group in [stats['Base'], stats['Other']])
            if (group is Map)
              for (final MapEntry(:key, :value) in group.entries)
                (label: _text(key), value: _text(value)),
      ],
      professions: [
        if (json['profession'] case final Map professions)
          for (final MapEntry(:key, :value) in professions.entries)
            (label: _text(key), value: _text(value), recipes: ''),
      ],
      updatedAt: updatedAt,
    );
  }

  static WowTalents? _groupedTalents(String name, Object? value) {
    final specs = [(name: name, isSelected: true)];
    if (value is List) {
      return WowTalents(specs: specs, points: value.map(_text).join('/'));
    }
    if (value is! Map) return null;
    List<WowIcon> icons(Object? list) => [
      if (list is List)
        for (final entry in list)
          if (entry case [final String icon, final name, ...]
              when icon.isNotEmpty)
            (name: _text(name), url: _iconUrl(icon), quality: null),
    ];
    final talents = icons(value['talent']);
    return talents.isEmpty
        ? null
        : WowTalents(
            specs: specs,
            icons: talents,
            glyphs: icons(value['glyphs']),
          );
  }

  static WowCharacter? _fromFlat(
    Map<String, dynamic> json,
    String region,
    DateTime? updatedAt,
  ) {
    final name = _text(json['name']);
    if (name.isEmpty) return null;
    final stats = json['stats'];
    final items = json['items'];
    final guild = json['guild'];
    final raceId = asJsonInt(json['race']);
    final gender = asJsonInt(json['gender']);
    final classId = asJsonInt(json['class']);
    final className = _classes[classId] ?? _text(json['class']);
    final title = _text(json['titleSelected']);
    final thumbnail = _text(json['thumbnail']);
    final talents = _flatTalents(json['talents']);
    return WowCharacter(
      name: name,
      titleFormat: title.contains('%s') ? title : '%s',
      realm: _text(json['realm']),
      guild: guild is Map ? _text(guild['name']) : '',
      level: asJsonInt(json['level']),
      race: _races[raceId] ?? _text(json['race']),
      className: className,
      classId: classId ?? _classIdOf(className),
      spec:
          talents?.specs.where((s) => s.isSelected).firstOrNull?.name ??
          _text(json['talent']),
      insetUrl: region == 'cn' || thumbnail.isEmpty
          ? null
          : '$_renderBase/$region/character/'
                '${thumbnail.replaceAll('avatar', 'inset')}',
      avatarUrl: raceId == null || gender == null
          ? null
          : _avatarUrl('$raceId-$gender'),
      // 头像地址的第一段是服务器的英文名。
      profileUrl: _profileUrl(
        region: region,
        realmSlug: thumbnail.contains('/') ? thumbnail.split('/').first : null,
        name: name,
      ),
      talents: [?talents],
      items: [
        if (items is Map)
          for (final item in items.values)
            if (item case {'icon': final String icon} when icon.isNotEmpty)
              (
                name: _text(item['name']),
                url: _iconUrl(icon),
                quality: asJsonInt(item['quality']),
              ),
      ],
      itemLevel: items is Map
          ? asJsonInt(items['averageItemLevelEquipped'])
          : null,
      achievementPoints: asJsonInt(json['achievementPoints']),
      stats: [
        if (stats is Map)
          for (final MapEntry(:key, value: label) in _statLabels.entries)
            // 外服数据没有攻强等几项，网页版显示为 undefined。
            if (_text(stats[key]) case final value when value.isNotEmpty)
              (label: label, value: value),
      ],
      professions: _flatProfessions(json['professions']),
      updatedAt: updatedAt,
    );
  }

  /// 每个专精一项，只显示当前专精的天赋和雕文；没有选择的天赋为 null。
  static WowTalents? _flatTalents(Object? list) {
    if (list is! List) return null;
    final specs = <WowSpec>[];
    final icons = <WowIcon>[];
    final glyphs = <WowIcon>[];
    void add(List<WowIcon> target, Object? entry) {
      if (entry case {'icon': final String icon, 'name': final name}) {
        target.add((name: _text(name), url: _iconUrl(icon), quality: null));
      }
    }

    for (final group in list) {
      if (group is! Map) continue;
      final isSelected = group['selected'] == true;
      if (group['spec'] case {'name': final name}) {
        specs.add((name: _text(name), isSelected: isSelected));
      }
      if (!isSelected) continue;
      if (group['talents'] case final List talents) {
        for (final talent in talents) {
          if (talent is Map) add(icons, talent['spell']);
        }
      }
      if (group['glyphs'] case final Map groups) {
        for (final entries in groups.values) {
          if (entries is! List) continue;
          for (final entry in entries) {
            add(glyphs, entry);
          }
        }
      }
    }
    if (specs.isEmpty && icons.isEmpty) return null;
    return WowTalents(specs: specs, icons: icons, glyphs: glyphs);
  }

  static List<({String label, String value, String recipes})> _flatProfessions(
    Object? groups,
  ) => [
    if (groups is Map)
      for (final group in groups.values)
        if (group is List)
          for (final profession in group)
            if (profession case {'name': final name, 'rank': final rank}
                when !_hiddenProfessionIcons.contains(profession['icon']))
              (
                label: _text(name),
                value: _text(rank),
                recipes: _text(profession['recipesCount']),
              ),
  ];

  static String? _profileUrl({
    required String region,
    required String? realmSlug,
    required String name,
  }) {
    if (realmSlug == null) return null;
    final path = '$realmSlug/${Uri.encodeComponent(name)}';
    return region == 'cn'
        ? 'https://wow.blizzard.cn/worldsoul/armory/#/$path'
        : 'https://worldofwarcraft.blizzard.com/zh-tw/character/$region/$path';
  }

  static String _avatarUrl(String raceGender) =>
      '$_renderBase/shadow/avatar/$raceGender.jpg';

  static int? _classIdOf(String className) => _classes.entries
      .where((entry) => entry.value == className)
      .firstOrNull
      ?.key;

  static String _text(Object? value) => switch (value) {
    final String text => code_utils.unescapeHtml(text).trim(),
    final num number => '$number',
    _ => '',
  };
}

/// 一行天赋：专精名，以及天赋和雕文的图标。
class WowTalents {
  const WowTalents({
    required this.specs,
    this.points = '',
    this.icons = const [],
    this.glyphs = const [],
  });

  final List<WowSpec> specs;

  /// 早期天赋树的加点，如 `31/2/8`，此时没有图标。
  final String points;
  final List<WowIcon> icons;
  final List<WowIcon> glyphs;
}
