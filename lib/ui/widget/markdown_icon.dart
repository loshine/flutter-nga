import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Markdown 标志（dcurtis/markdown-mark，CC0），图标库里没有对应图标。
class MarkdownIcon extends StatelessWidget {
  const MarkdownIcon({this.size, this.color, super.key});

  /// 默认取所在 [IconTheme] 的大小与颜色。
  final double? size;
  final Color? color;

  static const _svg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 208 128">'
      '<rect width="198" height="118" x="5" y="5" ry="10" fill="none" '
      'stroke="#000" stroke-width="12"/>'
      '<path d="M30 98V30h20l20 25 20-25h20v68H90V59L70 84 50 59v39zm125 '
      '0l-30-33h20V30h20v35h20z"/></svg>';

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final dimension = size ?? theme.size ?? 24;
    // 尺寸由外层约束：SvgPicture 同时设置宽高时只按高度缩放，会超出图标大小；
    // Center 避免被 IconButton 的最小尺寸撑大。
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox.square(
        dimension: dimension,
        child: SvgPicture.string(
          _svg,
          colorFilter: ColorFilter.mode(
            color ?? theme.color ?? Theme.of(context).colorScheme.onSurface,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }
}
