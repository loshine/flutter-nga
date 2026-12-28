import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

/// 通用版块图标组件：统一处理圆角裁剪、内存解码尺寸与默认图标兜底。
class ForumIconWidget extends StatelessWidget {
  const ForumIconWidget(
    this.forum, {
    super.key,
    required this.size,
    this.radius = 10,
  });

  final Forum forum;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final iconUrl = forum.getIconUrl();
    final fallback = Image.asset(
      'images/default_forum_icon.png',
      width: size,
      height: size,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        width: size,
        height: size,
        fit: BoxFit.cover,
        imageUrl: iconUrl,
        memCacheWidth: picture_utils.resolveImageMemCacheExtent(
          size,
          dpr,
          url: iconUrl,
        ),
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}
