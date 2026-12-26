import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 可在帖子上显示的道具种类。
typedef PostItemKind = ({String name, String description, String iconUrl});

/// 其他用户对帖子使用的道具（接口楼层的 `14` 字段）。
class PostItem {
  const PostItem(this.id, this.count);

  final int id;
  final int count;

  /// 名称与图标；网页版不展示的道具（如 18、19、27）为 null。
  ///
  /// 图标地址有规律，未收录的新道具按 id 直接取图，只是没有名称和说明。
  PostItemKind? get kind {
    final entry =
        _kinds[id] ??
        (id > _kinds.keys.last ? ('道具 $id', '', '5_$id.png') : null);
    if (entry == null) return null;
    final (name, description, icon) = entry;
    return (
      name: name,
      description: description,
      iconUrl: '$ngaImage4Origin/ngabbs/nga_classic/items/$icon',
    );
  }

  /// 解析 `{道具 id: 数量}`，按数量、id 从大到小排列（同网页版）。
  static List<PostItem> listFromJson(dynamic raw) {
    if (raw is! Map) return const [];
    return _sorted([
      for (final entry in raw.entries)
        (asJsonInt(entry.key), asJsonInt(entry.value)),
    ]);
  }

  /// 解析网页版 `postArg.proc` 的 `id,数量,id,数量…` 参数。
  static List<PostItem> listFromWebArg(String raw) {
    final parts = raw.split(',');
    return _sorted([
      for (var i = 0; i + 1 < parts.length; i += 2)
        (int.tryParse(parts[i].trim()), int.tryParse(parts[i + 1].trim())),
    ]);
  }

  static List<PostItem> _sorted(List<(int?, int?)> pairs) {
    final items = [
      for (final (id, count) in pairs)
        if (id != null && count != null && count > 0) PostItem(id, count),
    ];
    items.sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : b.id.compareTo(a.id);
    });
    return items;
  }

  static const _giftDescription = '虽然没用~但是花钱买它可以证明我的诚意~';
  static const _styleDescription = '帖子使用不同的样式,加以特殊效果';

  /// 取自网页版 `js_read.js` 的 `atItems._INFO`。
  static const _kinds = <int, (String, String, String)>{
    10: ('便当', _giftDescription, '5_10.png'),
    11: ('查水表', _giftDescription, '5_11.png'),
    12: ('肥皂', _giftDescription, '5_12.png'),
    13: ('给跪', _giftDescription, '5_13.png'),
    14: ('求交往', _giftDescription, '5_14.png'),
    15: ('张嘴吃药', _giftDescription, '5_15.png'),
    16: ('祝福', _giftDescription, '5_16.png'),
    17: ('祖传DNA', _giftDescription, '5_17.png'),
    20: ('红包', _giftDescription, '5_20.png'),
    21: ('高亮主题', '在主题列表中显示主题发布者的头像', '5_21.png'),
    23: ('浪', _styleDescription, '5_23.png'),
    24: ('联盟', _styleDescription, '5_24.png'),
    25: ('部落', _styleDescription, '5_25.png'),
    26: ('播放视频/JS沙盒', '允许贴子中嵌入视频播放/JS沙盒', '5_26.png'),
    28: ('嵌入JS', '允许贴子中嵌入JS 编辑内容会失效', '5_28.png'),
  };
}
