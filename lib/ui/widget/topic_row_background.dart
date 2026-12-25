import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

/// 主题列表行的背景图：靠右铺在 [child] 下方，从左到右淡入。
///
/// 网页版在图上叠一层「底色 → 透明」的渐变；这里改为让图片自身淡入，选中态和
/// 深色模式下不必知道底色。元信息行也压在图上，所以最右侧仍保留一定透明度。
class TopicRowBackground extends StatelessWidget {
  const TopicRowBackground({
    super.key,
    required this.imageUrl,
    required this.child,
  });

  static const double _widthFactor = 0.65;
  static const double _maxWidth = 420;
  static const double _maxOpacity = 0.4;

  /// 为 null 时只显示 [child]。
  final String? imageUrl;

  /// 行内容，通常是 `InkWell`；水波纹画在图片上方。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final imageUrl = this.imageUrl;
    if (imageUrl == null) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: FractionallySizedBox(
            alignment: Alignment.centerRight,
            widthFactor: _widthFactor,
            child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxWidth),
                child: _buildImage(context, imageUrl),
              ),
            ),
          ),
        ),
        Material(type: MaterialType.transparency, child: child),
      ],
    );
  }

  Widget _buildImage(BuildContext context, String imageUrl) {
    return ExcludeSemantics(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: picture_utils.resolveImageMemCacheExtent(
          _maxWidth,
          MediaQuery.devicePixelRatioOf(context),
          url: imageUrl,
        ),
        // 遮罩要放在图片加载后的淡入动画里面：反过来时动画不会让遮罩重画，
        // 画面停在第一帧，滚动后图片才出现。
        imageBuilder: (_, imageProvider) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => LinearGradient(
            colors: [
              Colors.black.withValues(alpha: 0),
              Colors.black.withValues(alpha: _maxOpacity),
            ],
          ).createShader(bounds),
          child: Image(
            image: imageProvider,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.cover,
            alignment: Alignment.centerRight,
          ),
        ),
        errorWidget: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }
}
