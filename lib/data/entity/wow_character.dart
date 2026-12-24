import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

/// 魔兽世界角色，来自 NGA 缓存的英雄榜数据（网页版 `js_armory.js`）。
class WowCharacter {
  const WowCharacter({
    required this.name,
    this.realm = '',
    this.guild = '',
    this.level,
    this.race = '',
    this.classId,
    this.className = '',
    this.talent = '',
    this.itemLevel,
    this.achievementPoints,
    this.stats = const [],
    this.professions = const [],
    this.updatedAt,
  });

  final String name;
  final String realm;
  final String guild;
  final int? level;
  final String race;

  /// 职业编号，用于职业颜色；无法识别时为 null。
  final int? classId;
  final String className;

  /// 当前专精。
  final String talent;

  /// 已装备物品的平均等级。
  final int? itemLevel;
  final int? achievementPoints;
  final List<({String label, String value})> stats;
  final List<({String label, String value})> professions;

  /// 缓存生成的时间。
  final DateTime? updatedAt;

  static const _races = {
    1: '人类', 2: '兽人', 3: '矮人', 4: '暗夜精灵', 5: '亡灵', 6: '牛头人', //
    7: '侏儒', 8: '巨魔', 9: '地精', 10: '血精灵', 11: '德莱尼', 22: '狼人',
    24: '熊猫人', 25: '熊猫人', 26: '熊猫人',
  };
  static const _classes = {
    1: '战士', 2: '圣骑士', 3: '猎人', 4: '潜行者', 5: '牧师', 6: '死亡骑士', //
    7: '萨满祭司', 8: '法师', 9: '术士', 10: '武僧', 11: '德鲁伊', 12: '恶魔猎手',
  };
  static const _statLabels = {
    'health': '生命', 'power': '能量', 'str': '力量', 'agi': '敏捷', //
    'int': '智力', 'sta': '耐力', 'armor': '护甲', 'mainHandDps': '伤害',
    'attackPower': '攻强', 'spellPower': '法强', 'crit': '爆击', 'haste': '急速',
    'mastery': '精通',
  };

  /// 缓存文件的地址：路径是英雄榜接口路径的 MD5，与网页版 `armory.get` 一致。
  static String cacheUrl({
    required String region,
    required String realm,
    required String name,
  }) {
    final character =
        '${Uri.encodeComponent(realm)}/${Uri.encodeComponent(name)}';
    final path = region == 'cn'
        ? 'wow/zh/character/$character/advanced'
        : 'wow/character/$character'
              '?fields=guild,items,professions,stats,talents,titles,stats';
    final hash = md5.convert(utf8.encode(path)).toString();
    return '$ngaImage4Origin/proxy/cache_${region}wowarmory_new_2/'
        '${hash.substring(0, 2)}/${hash.substring(2, 4)}/$hash.js';
  }

  /// 解析缓存文件 `window.script_muti_get_var_store = [{角色}, '时间戳']`；
  /// 没有角色数据时返回 null。
  static WowCharacter? fromScript(String script) {
    final start = script.indexOf('[');
    final end = script.lastIndexOf('}');
    if (start < 0 || end < start) return null;
    final Object? json;
    try {
      json = jsonDecode(script.substring(start + 1, end + 1));
    } on FormatException {
      return null;
    }
    if (json is! Map) return null;
    final seconds = RegExp(r'\d{9,}')
        .firstMatch(script.substring(end + 1))
        ?.group(0);
    return fromJson(
      Map<String, dynamic>.from(json),
      updatedAt: seconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(int.parse(seconds) * 1000),
    );
  }

  static WowCharacter? fromJson(
    Map<String, dynamic> json, {
    DateTime? updatedAt,
  }) {
    final name = _text(json['name']);
    if (name.isEmpty) return null;
    final classId = asJsonInt(json['class']);
    final className = _classes[classId] ?? _text(json['class']);
    final stats = json['stats'];
    final items = json['items'];
    final guild = json['guild'];
    return WowCharacter(
      name: name,
      realm: _text(json['realm']),
      guild: guild is Map ? _text(guild['name']) : '',
      level: asJsonInt(json['level']),
      race: _races[asJsonInt(json['race'])] ?? _text(json['race']),
      classId: _classes.entries
          .where((entry) => entry.value == className)
          .firstOrNull
          ?.key,
      className: className,
      talent: _selectedTalent(json),
      itemLevel: items is Map
          ? asJsonInt(items['averageItemLevelEquipped'])
          : null,
      achievementPoints: asJsonInt(json['achievementPoints']),
      stats: [
        if (stats is Map)
          for (final MapEntry(:key, value: label) in _statLabels.entries)
            // 国服的数值是字符串；0 和缺失的属性对这个职业没有意义。
            if (_text(stats[key]) case final value
                when (num.tryParse(value) ?? 0) != 0)
              (label: label, value: value),
      ],
      professions: _professions(json['professions']),
      updatedAt: updatedAt,
    );
  }

  static String _selectedTalent(Map<String, dynamic> json) {
    final talents = json['talents'];
    if (talents is List) {
      for (final talent in talents) {
        if (talent case {'selected': true, 'spec': {'name': final name}}) {
          return _text(name);
        }
      }
    }
    return _text(json['talent']);
  }

  static List<({String label, String value})> _professions(Object? groups) => [
    if (groups is Map)
      for (final group in groups.values)
        if (group is List)
          for (final profession in group)
            if (profession case {'name': final name, 'rank': final rank})
              (label: _text(name), value: _text(rank)),
  ];

  static String _text(Object? value) => switch (value) {
    final String text => code_utils.unescapeHtml(text).trim(),
    final num number => '$number',
    _ => '',
  };
}
