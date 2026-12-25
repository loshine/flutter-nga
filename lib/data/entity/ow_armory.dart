import 'package:flutter_nga/data/entity/armory_cache.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 守望先锋生涯数据，来自 NGA 的缓存（网页版 `js_armory.js` 的 `owarmory`）。
class OwArmory {
  const OwArmory({
    this.level,
    this.levelIconUrl,
    this.total = const OwRecord(),
    this.heroes = const [],
    this.updatedAt,
  });

  final int? level;

  /// 等级边框，中间留空给等级数字。
  final String? levelIconUrl;

  /// 所有英雄的合计。
  final OwRecord total;

  /// 游戏时间最长的三个英雄，界面从中随机显示一个。
  final List<OwHero> heroes;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  static const _allHeroes = '所有英雄';

  static const _platforms = {'xb': 'xbox', 'ps': 'psn'};

  /// 缓存文件的地址，与网页版 `owarmory.get` 一致。
  static String cacheUrl({required String region, required String battleTag}) =>
      ArmoryCache.fileUrl(
        directory: 'cache_overwatch',
        path:
            'playerName=${_player(battleTag)}'
            '&areaLink=${Uri.encodeComponent(_area(region))}',
      );

  /// 网页版的玩家链接，网站已经停止服务。
  static String profileUrl({
    required String region,
    required String battleTag,
  }) =>
      'http://ow.766.com/search?name=${_player(battleTag)}'
      '&areaLink=${_area(region)}';

  static String _player(String battleTag) =>
      Uri.encodeComponent(battleTag.replaceFirst('#', '-'));

  static String _area(String region) =>
      '${_platforms[region] ?? 'pc/$region'}/';

  /// 解析缓存文件，没有数据时返回 null。
  static OwArmory? fromScript(String script) {
    final data = ArmoryCache.parse(script);
    return data == null ? null : fromJson(data.json, updatedAt: data.updatedAt);
  }

  static OwArmory? fromJson(Map<String, dynamic> json, {DateTime? updatedAt}) {
    final level = asJsonInt(json['level']);
    if (level == null) return null;
    final sections = _section(json, 'statsSectionMap');
    final heroes = [
      for (final MapEntry(:key, :value) in sections.entries)
        if (key != _allHeroes && value is Map) OwHero.fromJson(value),
    ]..sort((a, b) => b.record.seconds.compareTo(a.record.seconds));
    final icon = json['levelIcon'];
    return OwArmory(
      level: level,
      levelIconUrl: icon is String && icon.startsWith('https://') ? icon : null,
      total: OwRecord.fromJson(_section(_sections(sections[_allHeroes]), '游戏')),
      heroes: heroes.take(3).toList(),
      updatedAt: updatedAt,
    );
  }
}

/// 对战次数、时长与胜率。
class OwRecord {
  const OwRecord({
    this.games = 0,
    this.playTime = '',
    this.seconds = 0,
    this.winRate = 0,
    this.onFireRate = 0,
  });

  factory OwRecord.fromJson(Map game) {
    final games = _number(game['对战次数']).toInt();
    final seconds = _seconds(game['游戏总时间']);
    // 「火力全开」早期叫「最佳表現」。
    final onFire = _seconds(game['火力全开时间'] ?? game['最佳表現时间']);
    int percent(num part, num whole) => whole > 0 ? part * 100 ~/ whole : 0;
    return OwRecord(
      games: games,
      playTime: seconds > 0
          ? asJsonText(game['游戏总时间']).replaceAll(' ', '')
          : '',
      seconds: seconds,
      // 单个英雄有现成的胜率，合计只有胜场。
      winRate: game['胜率'] == null
          ? percent(_number(game['胜场']), games)
          : _number(game['胜率']).toInt(),
      onFireRate: percent(onFire, seconds),
    );
  }

  final int games;

  /// 带单位的游戏时间，如 `52小时`。
  final String playTime;
  final num seconds;

  /// 胜率的百分数。
  final int winRate;

  /// 火力全开占游戏时间的百分数。
  final int onFireRate;

  static final _durationRegex = RegExp(r'^([\d,.]+)\s?(小时|分钟|秒)?$');
  static final _clockRegex = RegExp(r'^\d+(:\d{2}){1,2}$');

  /// 时长有「52 小时」「2,148」（秒）和 `03:38:09` 几种写法。
  static num _seconds(Object? value) {
    final text = asJsonText(value);
    if (_clockRegex.hasMatch(text)) {
      return text.split(':').fold(0, (sum, part) => sum * 60 + int.parse(part));
    }
    final match = _durationRegex.firstMatch(text);
    if (match == null) return 0;
    return _number(match.group(1)) *
        switch (match.group(2)) {
          '小时' => 3600,
          '分钟' => 60,
          _ => 1,
        };
  }
}

class OwHero {
  const OwHero({
    required this.name,
    this.iconUrl,
    this.record = const OwRecord(),
    this.average = '0',
    this.finalBlows = '0',
    this.goldMedals = 0,
    this.abilities = const [],
  });

  factory OwHero.fromJson(Map json) {
    final id = asJsonText(json['selectId']);
    final sections = _sections(json);
    final record = OwRecord.fromJson(_section(sections, '游戏'));
    final average = _section(sections, '平均');
    final gold = _number(_section(sections, '对战奖励')['金牌']);
    String averageOf(String key) =>
        average[key] == null ? '0' : asJsonText(average[key]);
    return OwHero(
      name: asJsonText(json['selectName']),
      iconUrl: _idRegex.hasMatch(id) ? '$_iconBase/$id.png' : null,
      record: record,
      average: averageOf(id == _mercyId ? '平均治疗量' : '平均伤害量')
          .replaceFirst(_decimalRegex, ''),
      finalBlows: averageOf('平均最后一击数'),
      goldMedals: record.games > 0 ? gold / record.games : 0,
      abilities: [
        for (final MapEntry(:key, :value) in _section(sections, '英雄特定').entries)
          if (key != _hiddenAbility)
            (
              label: asJsonText(key).replaceFirst(_countSuffixRegex, ''),
              value: asJsonText(value),
            ),
      ],
    );
  }

  final String name;
  final String? iconUrl;
  final OwRecord record;

  /// 场均伤害，天使为场均治疗。
  final String average;

  /// 场均最后一击。
  final String finalBlows;

  /// 场均金牌。
  final double goldMedals;

  /// 英雄专属的技能数据。
  final List<({String label, String value})> abilities;

  static const _iconBase =
      'https://d1u1mce87gyfbn.cloudfront.net/game/heroes/small';
  static const _mercyId = '0x02E0000000000004';

  /// 每个英雄都有的一项，网页版不显示。
  static const _hiddenAbility = '近战攻击单场最高最后一击数';

  static final _idRegex = RegExp(r'^0x[0-9A-Fa-f]+$');
  static final _decimalRegex = RegExp(r'\.\d+$');
  static final _countSuffixRegex = RegExp(r'数$');
}

Map _sections(Object? hero) =>
    hero is Map ? _section(hero, 'statsSectionMap') : const <String, dynamic>{};

/// PHP 会把空对象输出成 `[]`，按没有数据处理。
Map _section(Map map, String key) => switch (map[key]) {
  final Map section => section,
  _ => const <String, dynamic>{},
};

final _numberMarkRegex = RegExp('[,%]');

/// 数值带千位分隔符，有的还带百分号。
num _number(Object? value) =>
    num.tryParse(asJsonText(value).replaceAll(_numberMarkRegex, '')) ?? 0;
