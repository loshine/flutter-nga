import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

/// 帖子收藏夹（`topic_favor_v2/list_folder` 的单个条目）。
class FavouriteFolder {
  const FavouriteFolder({
    required this.id,
    required this.name,
    this.isDefault = false,
    this.isPublic = false,
  });

  /// 添加收藏时代替收藏夹 id，让服务端新建一个收藏夹（与网页版「新建收藏夹」一致）。
  static const int createNewId = -1;

  final int id;
  final String name;
  final bool isDefault;

  /// 其他用户是否可以查看该收藏夹。
  final bool isPublic;

  /// 缺少 id 时返回 null，由调用方跳过该条目。
  static FavouriteFolder? tryFromJson(Map<String, dynamic> json) {
    final id = asJsonInt(json['id']);
    if (id == null) return null;
    // 服务端返回的名称经过 HTML 转义
    final name = code_utils.unescapeHtml(json['name']?.toString()).trim();
    return FavouriteFolder(
      id: id,
      name: name.isEmpty ? '收藏夹 $id' : name,
      // 仅默认收藏夹带 default 字段
      isDefault: (asJsonInt(json['default']) ?? 0) != 0,
      isPublic: (asJsonInt(json['type']) ?? 0) & 1 != 0,
    );
  }

  FavouriteFolder copyWith({String? name, bool? isDefault}) => FavouriteFolder(
    id: id,
    name: name ?? this.name,
    isDefault: isDefault ?? this.isDefault,
    isPublic: isPublic,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (isDefault) 'default': 1,
    'type': (isPublic ? 1 : 0) | (isDefault ? 2 : 0),
  };
}
