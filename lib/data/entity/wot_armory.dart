import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/armory_cache.dart';
import 'package:flutter_nga/data/entity/wot_tank_icons.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 坦克世界玩家的效率数据，来自 NGA 的缓存（网页版 `js_armory.js` 的
/// `wotArmory`）。
class WotArmory {
  const WotArmory({
    required this.name,
    this.clan = '',
    this.rank = '',
    this.ratings = const [],
    this.tanks = const [],
    this.backgroundUrl,
    this.updatedAt,
  });

  final String name;
  final String clan;

  /// 军衔。
  final String rank;

  /// 综合与各车型的效率，[description] 是车型的中文名。
  final List<({String label, String description, String value})> ratings;
  final List<WotTank> tanks;

  /// 第一辆坦克所属国家的背景图。
  final String? backgroundUrl;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  static const _imageBase = '$ngaImage4Origin/ngabbs/wot';

  static const _ratings = [
    ('综合效率', '', 'totalrating'),
    ('HT', '重型坦克', 'htrating'),
    ('MT', '中型坦克', 'mtrating'),
    ('LT', '轻型坦克', 'ltrating'),
    ('TD', '反坦克炮', 'tdrating'),
    ('SPG', '自行火炮', 'spgrating'),
  ];

  /// 网页版只认中文国名，缓存里实际是英文，所以网页上看不到背景图。
  static const _countries = {
    'ussr': 1, '苏联': 1, 'germany': 2, '德国': 2, 'usa': 3, '美国': 3, //
    'china': 4, '中国': 4, 'france': 5, '法国': 5, 'uk': 6, '英国': 6,
    'japan': 7, '日本': 7,
  };

  /// 缓存文件的地址，与网页版 `wotArmory.get` 一致；[realm] 为 `n` 北区或 `s`
  /// 南区。
  static String cacheUrl({required String realm, required String name}) =>
      ArmoryCache.fileUrl(
        directory: 'cache_wot',
        path:
            'getUserJson?name=${Uri.encodeComponent(name)}'
            '&area=${realm == 'n' ? 'north' : 'south'}',
      );

  /// 国服官网的玩家搜索。网页版链接的 `rank.kongzhong.com` 已随运营方更换关闭，
  /// 缓存里的账号编号也已失效，只能按昵称查。
  static String profileUrl(String name) =>
      'https://wotgame.cn/zh-cn/community/accounts/'
      '#wot&at_search=${Uri.encodeComponent(name)}';

  /// 解析缓存文件，没有数据时返回 null。
  static WotArmory? fromScript(String script) {
    final data = ArmoryCache.parse(script);
    return data == null ? null : fromJson(data.json, updatedAt: data.updatedAt);
  }

  static WotArmory? fromJson(Map<String, dynamic> json, {DateTime? updatedAt}) {
    final player = json['player'];
    if (player is! Map) return null;
    // 查不到的玩家也有记录，各项都是空字符串。
    final name = asJsonText(player['username']);
    if (name.isEmpty) return null;
    final tanks = switch (json['ratinglist']) {
      final List list => list.whereType<Map>().toList(),
      final Map map => map.values.whereType<Map>().toList(),
      _ => const <Map>[],
    };
    final country = _countries[tanks.firstOrNull?['country']];
    return WotArmory(
      name: name,
      clan: asJsonText(player['clanname']),
      rank: asJsonText(player['levelname']),
      ratings: [
        for (final (label, description, key) in _ratings)
          (
            label: label,
            description: description,
            value: asJsonText(player[key]),
          ),
      ],
      tanks: tanks.map(WotTank.fromJson).toList(),
      backgroundUrl: country == null ? null : '$_imageBase/c$country.jpg',
      updatedAt: updatedAt,
    );
  }
}

class WotTank {
  const WotTank({
    required this.rating,
    this.seasonBattles = '',
    this.summary = '',
    this.iconUrl,
    this.masterUrl,
  });

  factory WotTank.fromJson(Map json) {
    final icon = wotTankIcons[asJsonInt(json['vid'])];
    final master = asJsonInt(json['mastermark']) ?? 0;
    final battles = _number(json['battles']);
    // 与网页版一样保留一位小数，不四舍五入，整数不带小数点。
    String perBattle(num total) {
      if (battles <= 0) return '0';
      final value = (total / battles * 10).floor() / 10;
      return value == value.truncate() ? '${value.truncate()}' : '$value';
    }

    final rating = asJsonText(json['effrate']);
    final seasonBattles = asJsonText(json['seasonbattles']);
    return WotTank(
      rating: rating,
      seasonBattles: seasonBattles,
      summary: [
        asJsonText(json['vname']),
        asJsonText(json['vtype']),
        '${asJsonText(json['vlevel'])}级',
        '当前版本场次$seasonBattles',
        '效率$rating',
        '胜率${perBattle(_number(json['wins']) * 100)}',
        '场均${perBattle(_number(json['damageDeal']))}',
        '场均助攻${perBattle(_number(json['damageAssist']))}',
        '场均吸收${perBattle(_number(json['potential_damage_received']))}',
      ].join(' '),
      iconUrl: icon == null ? null : '${WotArmory._imageBase}/$icon.png',
      masterUrl: master >= 1 && master <= 4
          ? '${WotArmory._imageBase}/master$master.png'
          : null,
    );
  }

  /// 效率。
  final String rating;

  /// 当前版本的场次。
  final String seasonBattles;

  /// 点击时显示的详细数据。
  final String summary;
  final String? iconUrl;

  /// 熟练度徽章，没有时为 null。
  final String? masterUrl;
}

num _number(Object? value) => num.tryParse(asJsonText(value)) ?? 0;
