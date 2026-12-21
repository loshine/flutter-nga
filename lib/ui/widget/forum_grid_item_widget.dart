import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

/// 手机竖屏及以下宽度的版块网格断点：小于此宽度固定为 3 列，确保从老小屏
/// （如 320dp）到现代大屏手机（如 411dp–440dp）均保持每行 3 个版块。
const double kForumGridMobileBreakpoint = 480.0;

/// 版块网格卡片的单一尺寸与排版规格，确保 [buildForumGridDelegate] 与
/// [ForumGridItemWidget] 使用完全一致的布局度量，避免高度估算与实际渲染漂移。
class _ForumCardMetrics {
  const _ForumCardMetrics({
    required this.topPadding,
    required this.iconSize,
    required this.iconRadius,
    required this.iconGap,
    required this.bottomReserve,
    required this.fontSize,
    required this.lineHeight,
    required this.lineHeightReserveMultiplier,
    required this.baseHeightCompact,
    required this.baseHeightWide,
  });

  final double topPadding;
  final double iconSize;
  final double iconRadius;
  final double iconGap;
  final double bottomReserve;
  final double fontSize;
  final double lineHeight;

  /// 为中英文混排字形上下伸部与系统字号缩放预留的估算行高倍率。
  final double lineHeightReserveMultiplier;
  final double baseHeightCompact;
  final double baseHeightWide;

  double get chromeHeight => topPadding + iconSize + iconGap + bottomReserve;

  double mainAxisExtent({
    required bool isWide,
    required TextScaler textScaler,
  }) {
    final scaledTwoLineHeight =
        (textScaler.scale(fontSize) * lineHeightReserveMultiplier * 2)
            .ceilToDouble();
    final baseHeight = isWide ? baseHeightWide : baseHeightCompact;
    return math.max(baseHeight, chromeHeight + scaledTwoLineHeight);
  }

  static const apple = _ForumCardMetrics(
    topPadding: 12.0,
    iconSize: 42.0,
    iconRadius: 10.0,
    iconGap: 6.0,
    bottomReserve: 14.0,
    fontSize: 12.0,
    lineHeight: 1.25,
    lineHeightReserveMultiplier: 1.35,
    baseHeightCompact: 108.0,
    baseHeightWide: 108.0,
  );

  static const material = _ForumCardMetrics(
    topPadding: 14.0,
    iconSize: 48.0,
    iconRadius: Dimen.radiusL,
    iconGap: 6.0,
    bottomReserve: 12.0,
    fontSize: 13.0,
    lineHeight: 1.25,
    lineHeightReserveMultiplier: 1.35,
    baseHeightCompact: 114.0,
    baseHeightWide: 116.0,
  );

  static _ForumCardMetrics of({required bool isAppleCard}) =>
      isAppleCard ? apple : material;
}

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
  final metrics = _ForumCardMetrics.of(isAppleCard: useAppleCards);
  final mainAxisExtent = metrics.mainAxisExtent(
    isWide: isWide,
    textScaler: textScaler,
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
    final isApple = context.isAppleStyle;
    final isAppleCard = cardStyle ?? context.isMacDesktopAppleStyle;
    final metrics = _ForumCardMetrics.of(isAppleCard: isAppleCard);
    final iconRadius = !isAppleCard && !isApple
        ? Dimen.radiusM
        : metrics.iconRadius;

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

    final defaultIcon = Image.asset(
      'images/default_forum_icon.png',
      width: metrics.iconSize,
      height: metrics.iconSize,
    );

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final iconUrl = forum.getIconUrl();
    final content = Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        SizedBox(height: metrics.topPadding),
        Container(
          width: metrics.iconSize,
          height: metrics.iconSize,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(iconRadius),
          ),
          clipBehavior: Clip.antiAlias,
          child: CachedNetworkImage(
            imageUrl: iconUrl,
            fit: BoxFit.cover,
            memCacheWidth: picture_utils.resolveImageMemCacheExtent(
              metrics.iconSize,
              dpr,
              url: iconUrl,
            ),
            placeholder: (context, url) => defaultIcon,
            errorWidget: (context, url, err) => defaultIcon,
          ),
        ),
        SizedBox(height: metrics.iconGap),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              forum.name,
              style: (isAppleCard ? textTheme.bodySmall : textTheme.bodyMedium)
                  ?.copyWith(
                    fontSize: metrics.fontSize,
                    height: metrics.lineHeight,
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
        borderRadius: BorderRadius.circular(
          isApple ? Dimen.radiusM : Dimen.radiusL,
        ),
        onTap: handleTap,
        onLongPress: onLongPress,
        child: content,
      ),
    );
  }
}
