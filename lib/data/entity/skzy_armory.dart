import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 深空之眼的玩家数据，来自 NGA 的 `auth_ys4fun` 接口（网页版
/// `js_bbscode_smiles.js` 的 `ubbcode.skzyArmory`）。数据是实时的，由发帖人的
/// NGA 用户编号决定。
class SkzyArmory {
  const SkzyArmory({
    required this.name,
    this.uid = '',
    this.level = '',
    this.days = '0',
    this.achievements = '0',
    this.avatarUrl,
    this.heroCount = 0,
    this.heroAvatars = const [],
  });

  /// 游戏内的昵称。
  final String name;

  /// 游戏内的编号，与 NGA 的用户编号无关。
  final String uid;
  final String level;

  /// 游戏天数。
  final String days;

  /// 已达成的成就数。
  final String achievements;
  final String? avatarUrl;

  /// 拥有的修正者数量。
  final int heroCount;

  /// 等级最高的几个修正者的头像，没有有效地址的为 null。
  final List<String?> heroAvatars;

  /// 网页版最多显示 8 个修正者。
  static const maxHeroes = 8;

  /// 深空之眼在接口里的编号。
  static const gameId = 128;

  /// 卡片背景图片的地址。
  static const imageBase = '$ngaImage4Origin/ngabbs/nga_classic/skzy_w_bg';

  /// 解析接口返回的 `data`，没有绑定游戏账号时是空对象，返回 null。
  static SkzyArmory? fromData(Object? data) {
    final profile = switch (data) {
      final List list => list.firstOrNull,
      final Map map => map['0'],
      _ => null,
    };
    if (profile is! Map) return null;
    final name = _text(profile['nick_name']);
    if (name.isEmpty) return null;
    final heroes = switch (profile['current_hero_info_list']) {
      final List list => list.whereType<Map>().toList(),
      final Map map => map.values.whereType<Map>().toList(),
      _ => <Map>[],
    };
    int number(Map hero, String key) => asJsonInt(hero[key]) ?? 0;
    // 与网页版一致：等级高的在前，等级相同时编号大的在前。
    heroes.sort((a, b) {
      final byLevel = number(b, 'level').compareTo(number(a, 'level'));
      return byLevel != 0
          ? byLevel
          : number(b, 'hero_id').compareTo(number(a, 'hero_id'));
    });
    return SkzyArmory(
      name: name,
      uid: _text(profile['skzy_uid']),
      level: _text(profile['current_level']),
      days: _text(profile['game_day_count'], '0'),
      achievements: _text(profile['current_achievement'], '0'),
      avatarUrl: _imageUrl(profile['user_avatar']),
      heroCount: heroes.length,
      heroAvatars: [
        for (final hero in heroes.take(maxHeroes))
          _imageUrl(hero['hero_avatar']),
      ],
    );
  }

  static String? _imageUrl(Object? value) =>
      value is String && value.startsWith('https://') ? value : null;

  static String _text(Object? value, [String fallback = '']) {
    final text = value == null ? '' : '$value'.trim();
    return text.isEmpty ? fallback : text;
  }
}
