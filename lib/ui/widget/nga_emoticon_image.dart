import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// NGA 表情图片组件，统一服务于帖子正文渲染与发帖表情选择器。
///
/// 对于透明底纯黑线稿分组（AC 娘、新 AC 娘、外域三人组），在深色模式下直接加载
/// 离线生成的本地浅底贴纸资源 [darkAsset]；浅色模式或其他自带填色的表情分组
/// 继续走 [CachedNetworkImage] 加载官方原图。
class NgaEmoticonImage extends StatelessWidget {
  const NgaEmoticonImage({
    super.key,
    required this.url,
    this.darkAsset,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.fit,
    this.disableFade = false,
    required this.placeholder,
    required this.errorWidget,
  });

  final String url;
  final String? darkAsset;
  final double? width;
  final double? height;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final BoxFit? fit;
  final bool disableFade;
  final Widget placeholder;
  final Widget errorWidget;

  @override
  Widget build(BuildContext context) {
    final asset = darkAsset;
    if (asset != null && Theme.of(context).brightness == Brightness.dark) {
      return Image.asset(
        asset,
        width: width,
        height: height,
        fit: fit,
        cacheWidth: memCacheWidth,
        cacheHeight: memCacheHeight,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            return child;
          }
          return placeholder;
        },
        errorBuilder: (_, _, _) => errorWidget,
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
      fadeInDuration: disableFade
          ? Duration.zero
          : const Duration(milliseconds: 500),
      fadeOutDuration: disableFade
          ? Duration.zero
          : const Duration(milliseconds: 1000),
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => errorWidget,
    );
  }
}
