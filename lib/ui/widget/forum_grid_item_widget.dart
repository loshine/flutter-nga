import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';

/// 手机竖屏及以下宽度的版块网格断点：小于此宽度固定为 3 列，确保从老小屏
/// （如 320dp）到现代大屏手机（如 411dp–440dp）均保持每行 3 个版块。
const double kForumGridMobileBreakpoint = 480.0;

/// 为版块网格（收藏版块 / 分类版块）构造统一的列数与尺寸代理。
///
/// 会结合系统文字缩放（[textScaler]）为两行版块名预留足够垂直空间，避免
/// 大字号或中英文混排时出现底部溢出。
SliverGridDelegate buildForumGridDelegate({
  required double availableWidth,
  required bool isWide,
  required bool useAppleCards,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final fontSize = useAppleCards ? 12.0 : 13.0;
  final scaledTwoLineHeight = (textScaler.scale(fontSize) * 1.35 * 2)
      .ceilToDouble();
  final baseHeight = useAppleCards ? 108.0 : (isWide ? 116.0 : 114.0);
  // 顶部留白 + 图标高度 + 间距 + 底部安全余量
  final chromeHeight = useAppleCards ? 74.0 : 80.0;
  final mainAxisExtent = math.max(
    baseHeight,
    chromeHeight + scaledTwoLineHeight,
  );

  if (availableWidth < kForumGridMobileBreakpoint) {
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      mainAxisExtent: mainAxisExtent,
    );
  }
  return SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: useAppleCards ? 156 : 136,
    mainAxisExtent: mainAxisExtent,
    crossAxisSpacing: useAppleCards ? 12 : 0,
    mainAxisSpacing: useAppleCards ? 12 : 0,
  );
}

class ForumGridItemWidget extends StatelessWidget {
  final Forum forum;
  final GestureLongPressCallback? onLongPress;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final bool? cardStyle;

  const ForumGridItemWidget(
    this.forum, {
    super.key,
    this.onLongPress,
    this.onTap,
    this.onSecondaryTapDown,
    this.cardStyle,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isAppleCard = cardStyle ?? context.isMacDesktopAppleStyle;

    void handleTap() {
      if (onTap != null) {
        onTap!();
        return;
      }
      Routes.navigateToWithParams(context, Routes.FORUM_DETAIL, {
        'fid': '${forum.fid}',
        'name': forum.name,
        'type': '${forum.type}',
      });
    }

    final content = Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        SizedBox(height: isAppleCard ? 12 : 14),
        Container(
          width: isAppleCard ? 42 : 48,
          height: isAppleCard ? 42 : 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              isAppleCard ? 10 : Dimen.radiusL,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: CachedNetworkImage(
            imageUrl: forum.getIconUrl(),
            fit: BoxFit.cover,
            placeholder: (context, url) => Image.asset(
              'images/default_forum_icon.png',
              width: isAppleCard ? 42 : 48,
              height: isAppleCard ? 42 : 48,
            ),
            errorWidget: (context, url, err) => Image.asset(
              'images/default_forum_icon.png',
              width: isAppleCard ? 42 : 48,
              height: isAppleCard ? 42 : 48,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              forum.name,
              style: (isAppleCard ? textTheme.bodySmall : textTheme.bodyMedium)
                  ?.copyWith(
                    fontSize: isAppleCard ? 12 : 13,
                    height: 1.25,
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );

    if (isAppleCard) {
      return GestureDetector(
        onSecondaryTapDown: onSecondaryTapDown,
        child: Material(
          color: colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: handleTap,
            onLongPress: onLongPress,
            child: content,
          ),
        ),
      );
    }

    return GestureDetector(
      onSecondaryTapDown: onSecondaryTapDown,
      child: InkWell(
        borderRadius: BorderRadius.circular(Dimen.radiusM),
        onTap: handleTap,
        onLongPress: onLongPress,
        child: content,
      ),
    );
  }
}
