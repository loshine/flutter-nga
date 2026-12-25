import 'package:flutter_nga/data/entity/armory_cache.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 战舰少女的提督数据，来自 NGA 的缓存（网页版 `js_armory.js` 的 `jnArmory`）。
class JnArmory {
  const JnArmory({
    required this.name,
    this.expeditions = '0',
    this.exercises = '0',
    this.fleetRows = const [],
    this.secretaryUrl,
    this.updatedAt,
  });

  /// 提督的名字。
  final String name;

  /// 远征次数。
  final String expeditions;

  /// 演习次数。
  final String exercises;

  /// 各舰队的舰娘，按网页版的规则分行，每行最多两个舰队。
  final List<List<List<JnShip>>> fleetRows;

  /// 秘书舰的立绘。
  final String? secretaryUrl;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  /// 网页版卡片上的链接，网站已经停止服务。
  static const siteUrl = 'http://zj.p1p1game.com/';

  /// 缓存文件的地址，与网页版 `jnArmory.get` 一致；[realm] 是服务器编号，[uid]
  /// 是玩家编号。
  static String cacheUrl({required String realm, required String uid}) =>
      ArmoryCache.fileUrl(
        directory: 'cache_jn',
        path:
            'inter/getUserInfo/&uid=${Uri.encodeComponent(uid)}'
            '&sid=${Uri.encodeComponent(realm)}',
      );

  /// 解析缓存文件，没有数据时返回 null。
  static JnArmory? fromScript(String script) {
    final data = ArmoryCache.parse(script);
    return data == null ? null : fromJson(data.json, updatedAt: data.updatedAt);
  }

  static JnArmory? fromJson(Map<String, dynamic> json, {DateTime? updatedAt}) {
    final name = _text(json['rolename']);
    if (name.isEmpty) return null;
    final secretary = json['secretary'];
    return JnArmory(
      name: name,
      expeditions: _count(json['explore']),
      exercises: _count(json['pvp']),
      fleetRows: _fleetRows(json['fleets']),
      secretaryUrl: secretary is Map
          ? _imageUrl('nga_ship/Nga_ship', secretary['id'])
          : null,
      updatedAt: updatedAt,
    );
  }

  /// 网页版在编号为偶数的舰队后面换行。
  static List<List<List<JnShip>>> _fleetRows(Object? fleets) {
    final entries = switch (fleets) {
      final List list => list.asMap().entries.toList(),
      final Map map => [
        for (final MapEntry(:key, :value) in map.entries)
          MapEntry(asJsonInt(key) ?? 0, value),
      ]..sort((a, b) => a.key.compareTo(b.key)),
      _ => const <MapEntry<int, Object?>>[],
    };
    final rows = <List<List<JnShip>>>[[]];
    for (final MapEntry(:key, :value) in entries) {
      final ships = [
        if (value is List)
          for (final ship in value)
            if (ship is Map) JnShip.fromJson(ship),
      ];
      if (ships.isNotEmpty) rows.last.add(ships);
      if (key.isEven) rows.add([]);
    }
    return rows.where((row) => row.isNotEmpty).toList();
  }

  static String? _imageUrl(String prefix, Object? id) {
    final number = asJsonInt(id);
    if (number == null) return null;
    return ArmoryCache.fileUrl(
      directory: 'cache_jn_res',
      path: 'download/nga_tx/${prefix}_$number.png',
      extension: 'png',
    );
  }
}

class JnShip {
  const JnShip({this.name = '', this.iconUrl});

  factory JnShip.fromJson(Map json) => JnShip(
    name: _text(json['title']),
    iconUrl: JnArmory._imageUrl('nga_shipwar/Nga_shipwar', json['id']),
  );

  final String name;
  final String? iconUrl;
}

String _text(Object? value) => value == null ? '' : '$value'.trim();

String _count(Object? value) {
  final text = _text(value);
  return text.isEmpty ? '0' : text;
}
