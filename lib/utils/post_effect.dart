import 'dart:ui';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/post_item.dart';

/// 发帖特效：由帖子上的特定道具产生，改变标题、正文的颜色和用户信息的背景。
class PostEffect {
  const PostEffect._(this._background, this._light, this._dark);

  final String _background;
  final Color _light;
  final Color _dark;

  String get backgroundUrl =>
      '$ngaImage4Origin/ngabbs/nga_classic/$_background';

  Color textColor(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  /// 有多个特效时与网页版一致，取 id 最大的一个。
  static PostEffect? of(List<PostItem> items) {
    PostItem? result;
    for (final item in items) {
      if (_effects.containsKey(item.id) &&
          (result == null || item.id > result.id)) {
        result = item;
      }
    }
    return _effects[result?.id];
  }

  /// 取自网页版 `js_read.js` 的 `atItems._SP`，颜色为日间与夜间的 `utxt8`、`utxt9`。
  static const _effects = <int, PostEffect>{
    18: PostEffect._('riotbg.png', Color(0xFFBF4385), Color(0xFFC48FA5)),
    19: PostEffect._('xishanbg.png', _pink, _pinkDark),
    23: PostEffect._('tidebg.png', _pink, _pinkDark),
    24: PostEffect._('alliancebg.png', _pink, _pinkDark),
    25: PostEffect._('hordebg.png', _pink, _pinkDark),
    27: PostEffect._('blizzconbg.png', Color(0xFF00668A), Color(0xFF90AABB)),
  };
  static const _pink = Color(0xFFA84979);
  static const _pinkDark = Color(0xFFC48FA5);
}
