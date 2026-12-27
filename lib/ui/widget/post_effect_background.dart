import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// 楼层左上角、用户信息下方的特效背景图。
///
/// 网页版画在左侧的用户信息栏，窄屏没有这一栏时不显示；App 统一画在楼层头部。
class PostEffectBackground extends StatelessWidget {
  const PostEffectBackground({
    super.key,
    required this.imageUrl,
    required this.child,
  });

  /// 约等于头像加楼层号两行的高度。
  static const double _size = 112;

  /// 素材是按浅色底绘制的半透明深色图，深色模式下混入一半白色才看得清。
  static const _darkModeTint = Color(0x80FFFFFF);

  /// 为 null 时只显示 [child]。
  final String? imageUrl;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final imageUrl = this.imageUrl;
    if (imageUrl == null) return child;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned(
          left: 0,
          top: 0,
          child: ExcludeSemantics(
            child: CachedNetworkImage(
              imageUrl: imageUrl,
              width: _size,
              height: _size,
              color: isDark ? _darkModeTint : null,
              colorBlendMode: BlendMode.srcATop,
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
