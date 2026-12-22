import 'package:collection/collection.dart';

import 'package:flutter_nga/utils/json_cast.dart';

/// 帖子收藏夹（`topic_favor_v2/list_folder` 的单个条目）。
class FavouriteFolder {
  const FavouriteFolder({
    required this.id,
    required this.name,
    this.topicCount = 0,
    this.isDefault = false,
  });

  /// 添加收藏时代替收藏夹 id，让服务端新建一个收藏夹（与网页版「新建收藏夹」一致）。
  static const int createNewId = -1;

  final int id;
  final String name;
  final int topicCount;
  final bool isDefault;

  /// 缺少 id 时返回 null，由调用方跳过该条目。
  static FavouriteFolder? tryFromJson(Map<String, dynamic> json) {
    final id = asJsonInt(json['id']);
    if (id == null) return null;
    final name = json['name']?.toString().trim() ?? '';
    return FavouriteFolder(
      id: id,
      name: name.isEmpty ? '收藏夹 $id' : name,
      topicCount: asJsonInt(json['length']) ?? 0,
      // 仅默认收藏夹带 default 字段
      isDefault: (asJsonInt(json['default']) ?? 0) != 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'length': topicCount,
    if (isDefault) 'default': 1,
  };

  /// 默认收藏夹；服务端未标记默认时取第一个，没有任何收藏夹时返回 null。
  static FavouriteFolder? defaultOf(List<FavouriteFolder> folders) =>
      folders.firstWhereOrNull((folder) => folder.isDefault) ??
      folders.firstOrNull;
}
