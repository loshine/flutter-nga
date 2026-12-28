import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';

/// 帖子头条 `[headline]` 里带图片的条目：一次显示一张，左右滑动或点下方的色条
/// 切换，标题叠在图片左上角。
class NgaHeadlineCarousel extends StatefulWidget {
  const NgaHeadlineCarousel({
    super.key,
    required this.images,
    required this.captions,
  });

  final List<String> images;

  /// 与 [images] 一一对应的标题。
  final List<Widget> captions;

  /// 标题文字颜色，与网页版一致；背后有渐变遮罩，不随主题变化。
  static const captionColor = Color(0xFFDFD6CB);

  @override
  State<NgaHeadlineCarousel> createState() => _NgaHeadlineCarouselState();
}

class _NgaHeadlineCarouselState extends State<NgaHeadlineCarousel> {
  static const _height = 200.0;

  var _index = 0;

  int get _count => widget.images.length;

  void _show(int index) => setState(() => _index = index % _count);

  @override
  void didUpdateWidget(covariant NgaHeadlineCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= _count) _index = 0;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final image = widget.images[_index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(
            context.isAppleStyle ? Dimen.radiusS : Dimen.radiusM,
          ),
          child: GestureDetector(
            onTap: () => Routes.openPhotoPreview(context, image),
            onHorizontalDragEnd: _count < 2
                ? null
                : (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    if (velocity == 0) return;
                    _show(velocity < 0 ? _index + 1 : _index - 1);
                  },
            child: SizedBox(
              height: _height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: colorScheme.surfaceContainerHighest,
                    child: DarkMediaDimmer(
                      child: CachedNetworkImage(
                        key: ValueKey(image),
                        imageUrl: image,
                        fit: BoxFit.cover,
                        memCacheWidth: resolveContentImageDecodeWidthOf(
                          context,
                          url: image,
                        ),
                        placeholder: (_, _) => const SizedBox.shrink(),
                        errorWidget: (_, _, _) => Icon(
                          Icons.broken_image_outlined,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                    ),
                  ),
                  // 标题超出图片的部分直接裁掉，与网页版一致。
                  ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minHeight: 0,
                      maxHeight: double.infinity,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(_index),
                          child: widget.captions[_index],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_count > 1)
          Row(
            children: [
              for (var i = 0; i < _count; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == _index,
                    label: '第 ${i + 1} 张，共 $_count 张',
                    child: InkWell(
                      onTap: () => _show(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 10,
                        ),
                        child: SizedBox(
                          height: 4,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? colorScheme.primary
                                  : colorScheme.outlineVariant,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// 帖子头条里没有图片的条目：左侧小标签，相邻两条底色交替。
class NgaHeadlineItem extends StatelessWidget {
  const NgaHeadlineItem({super.key, required this.isOdd, required this.child});

  final bool isOdd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: isOdd
          ? colorScheme.surfaceContainerHighest
          : colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Icon(Icons.label, size: 14, color: colorScheme.primary),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
