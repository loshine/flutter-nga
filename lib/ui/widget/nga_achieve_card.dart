import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

/// 自定义成就 `[customachieve]`：沿用网页版的成就框图片，左侧图标、右侧徽章按
/// 原尺寸显示，中间随屏幕宽度伸缩，说明较长时向下延伸。
class NgaAchieveCard extends StatelessWidget {
  const NgaAchieveCard({super.key, required this.iconUrl, required this.body});

  /// 成就图标；为 null 时显示默认图标。
  final String? iconUrl;

  /// 标题与说明。
  final Widget body;

  static const _styleBase = '$ngaImage4Origin/ngabbs/nga_classic';
  static const _backgroundUrl = '$_styleBase/achieve_bg.png';
  static const _defaultIconUrl = '$_styleBase/achieve_default.jpg';

  /// 网页版成就框的尺寸，以及图片中可以拉伸的区域。
  static const _size = Size(512, 74);
  static const _stretchArea = Rect.fromLTRB(80, 66, 425, 69);

  /// 标题和说明的文字颜色，成就框底色固定，不随主题变化。
  static const titleColor = Color(0xFFFFFFFF);
  static const textColor = Color(0xFF000000);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      constraints: BoxConstraints(
        // 图片两侧不能拉伸的部分不能重叠。
        minWidth: _size.width - _stretchArea.width + 8,
        maxWidth: _size.width,
        minHeight: _size.height,
      ),
      // 图片加载前先垫上接近的底色，保证黑色文字能看清。
      color: const Color(0xFFC49C54),
      child: Stack(
        children: [
          Positioned(
            left: 12,
            top: 9,
            width: 56,
            height: 56,
            child: ColoredBox(
              color: Colors.black,
              child: _buildIcon(context, iconUrl),
            ),
          ),
          Positioned.fill(
            child: CachedNetworkImage(
              imageUrl: _backgroundUrl,
              fadeInDuration: Duration.zero,
              placeholder: (_, _) => const SizedBox.shrink(),
              errorWidget: (_, _, _) => const SizedBox.shrink(),
              imageBuilder: (_, image) => Image(
                image: image,
                fit: BoxFit.fill,
                centerSlice: _stretchArea,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(75, 1, 75, 6),
            child: body,
          ),
        ],
      ),
    );
  }

  static Widget _buildIcon(BuildContext context, String? url) =>
      CachedNetworkImage(
        imageUrl: url ?? _defaultIconUrl,
        fit: BoxFit.cover,
        // 按显示尺寸的两倍解码，横图裁成方形后仍然清晰。
        memCacheWidth: picture_utils.resolveImageMemCacheExtent(
          112,
          MediaQuery.devicePixelRatioOf(context),
          url: url,
        ),
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => const SizedBox.shrink(),
        errorWidget: (_, _, _) =>
            url == null ? const SizedBox.shrink() : _buildIcon(context, null),
      );
}
