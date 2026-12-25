import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';

/// NGA 对各游戏英雄榜接口的静态缓存（网页版 `js_armory.js`）。
///
/// 缓存最晚停在 2018 年，这里照常使用并由界面标明日期；网页版除魔兽世界外
/// 会丢弃超过 7 天的数据。
abstract final class ArmoryCache {
  static final _timestampRegex = RegExp(r'\d{9,}');

  /// 魔兽世界与暗黑 3 共用的缓存目录。
  static String url({required String region, required String path}) =>
      fileUrl(directory: 'cache_${region}wowarmory_new_2', path: path);

  /// 缓存文件的地址：文件名是英雄榜接口路径 [path] 的 MD5。
  static String fileUrl({
    required String directory,
    required String path,
    String extension = 'js',
  }) {
    final hash = md5.convert(utf8.encode(path)).toString();
    return '$ngaImage4Origin/proxy/$directory/'
        '${hash.substring(0, 2)}/${hash.substring(2, 4)}/$hash.$extension';
  }

  /// 解析缓存文件 `window.script_muti_get_var_store = [{数据}, '时间戳']`；
  /// 没有数据时返回 null。
  static ({Map<String, dynamic> json, DateTime? updatedAt})? parse(
    String script,
  ) {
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
    final seconds = _timestampRegex
        .firstMatch(script.substring(end + 1))
        ?.group(0);
    return (
      json: Map<String, dynamic>.from(json),
      updatedAt: seconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(int.parse(seconds) * 1000),
    );
  }
}
