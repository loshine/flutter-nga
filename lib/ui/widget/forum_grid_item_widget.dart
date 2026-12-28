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
    topPadding: 10.0,
    iconSize: 40.0,
    iconRadius: 10.0,
    iconGap: 6.0,
    bottomReserve: 10.0,
    fontSize: 12.0,
    lineHeight: 1.25,
    lineHeightReserveMultiplier: 1.25,
    baseHeightCompact: 80.0,
    baseHeightWide: 80.0,
  );

  static const appleCompact = _ForumCardMetrics(
    topPadding: 8.0,
    iconSize: 44.0,
    iconRadius: 11.0,
    iconGap: 6.0,
    bottomReserve: 8.0,
    fontSize: 13.0,
    lineHeight: 1.25,
    lineHeightReserveMultiplier: 1.25,
    baseHeightCompact: 80.0,
    baseHeightWide: 80.0,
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

  static _ForumCardMetrics of({
    required bool isAppleCard,
    bool isAppleStyle = false,
  }) {
    if (isAppleCard) return apple;
    if (isAppleStyle) return appleCompact;
    return material;
  }
}

/// 为版块网格（收藏版块 / 分类版块）构造统一的列数与尺寸代理。
///
/// 会结合系统文字缩放（[textScaler]）为两行版块名预留足够垂直空间，避免
/// 大字号或中英文混排时出现底部溢出。
SliverGridDelegate buildForumGridDelegate({
  required double availableWidth,
  required bool isWide,
  required bool useAppleCards,
  bool? isAppleStyle,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final metrics = _ForumCardMetrics.of(
    isAppleCard: useAppleCards,
    isAppleStyle: isAppleStyle ?? useAppleCards,
  );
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

/// Apple 风格版块网格的按行自适应高度 Sliver。
///
/// 相比固定 `mainAxisExtent` 的 [SliverGrid] 必须为所有项预留两行高度，按行布局
/// 会让纯单行排自然收紧到单行高度（消除底部大块留白），仅在包含双行版块名的那一
/// 排撑开；同时所有项顶对齐，保证同一排单/双行混排时图标与首行文字水平齐平，
/// 宽屏卡片排通过 [IntrinsicHeight] 保持同排卡片边框等高。
class SliverAppleForumGrid extends StatelessWidget {
  const SliverAppleForumGrid({
    super.key,
    required this.availableWidth,
    required this.contentWidth,
    required this.useAppleCards,
    required this.itemCount,
    required this.itemBuilder,
  });

  /// 外层容器总宽，用于与 [kForumGridMobileBreakpoint] 对齐手机 3 列断点。
  final double availableWidth;

  /// 扣除左右边距后的网格内容宽，用于按最大列宽计算宽屏列数。
  final double contentWidth;
  final bool useAppleCards;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  int _resolveCrossAxisCount() {
    if (availableWidth < kForumGridMobileBreakpoint) {
      return 3;
    }
    final maxCrossAxisExtent = useAppleCards ? 156.0 : 136.0;
    final crossAxisSpacing = useAppleCards ? 12.0 : 0.0;
    return math.max(
      1,
      ((contentWidth + crossAxisSpacing) /
              (maxCrossAxisExtent + crossAxisSpacing))
          .ceil(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final crossAxisCount = _resolveCrossAxisCount();
    final rowCount = (itemCount + crossAxisCount - 1) ~/ crossAxisCount;
    final spacing = useAppleCards ? 12.0 : 0.0;

    return SliverList.builder(
      itemCount: rowCount,
      itemBuilder: (context, rowIndex) {
        final start = rowIndex * crossAxisCount;
        final children = <Widget>[
          for (var col = 0; col < crossAxisCount; col++)
            if (start + col < itemCount)
              Expanded(child: itemBuilder(context, start + col))
            else
              const Expanded(child: SizedBox.shrink()),
        ];
        final row = useAppleCards
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: spacing,
                  children: children,
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: spacing,
                children: children,
              );
        if (spacing == 0 || rowIndex == rowCount - 1) {
          return row;
        }
        return Padding(
          padding: EdgeInsets.only(bottom: spacing),
          child: row,
        );
      },
    );
  }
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
    final metrics = _ForumCardMetrics.of(
      isAppleCard: isAppleCard,
      isAppleStyle: isApple,
    );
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
    final iconBox = Container(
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
    );
    final labelText = Text(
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
    );

    // Apple 风格由 [SliverAppleForumGrid] 按行自适应真实高度：统一顶对齐 + 对称上下
    // 内边距，既保证单/双行混排时图标与首行文字水平齐平，又避免单行项底部残留空白。
    final content = isApple
        ? Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isAppleCard ? 8 : 6,
              vertical: metrics.topPadding,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                iconBox,
                SizedBox(height: metrics.iconGap),
                labelText,
              ],
            ),
          )
        : Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              SizedBox(height: metrics.topPadding),
              iconBox,
              SizedBox(height: metrics.iconGap),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: labelText,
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
