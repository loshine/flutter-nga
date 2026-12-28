import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/forum_icon_widget.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';

/// 手机竖屏及以下宽度的版块网格断点：小于此宽度固定为 3 列，确保从老小屏
/// （如 320dp）到现代大屏手机（如 411dp–440dp）均保持每行 3 个版块。
const double kForumGridMobileBreakpoint = 480.0;

const double _kMaterialGridBottomReserve = 12.0;
const double _kMaterialGridLineHeightReserveMultiplier = 1.35;
const double _kMaterialGridBaseHeightCompact = 114.0;
const double _kMaterialGridBaseHeightWide = 116.0;

/// 版块网格项的单一尺寸与排版规格，确保 [buildForumGridDelegate] 与
/// [ForumGridItemWidget] 使用完全一致的布局度量，避免高度估算与实际渲染漂移。
class _ForumCardMetrics {
  const _ForumCardMetrics({
    required this.topPadding,
    required this.iconSize,
    required this.iconRadius,
    required this.iconGap,
    required this.fontSize,
    required this.lineHeight,
  });

  final double topPadding;
  final double iconSize;
  final double iconRadius;
  final double iconGap;
  final double fontSize;
  final double lineHeight;

  static const apple = _ForumCardMetrics(
    topPadding: 10.0,
    iconSize: 40.0,
    iconRadius: 10.0,
    iconGap: 6.0,
    fontSize: 12.0,
    lineHeight: 1.25,
  );

  static const appleCompact = _ForumCardMetrics(
    topPadding: 8.0,
    iconSize: 44.0,
    iconRadius: 11.0,
    iconGap: 6.0,
    fontSize: 13.0,
    lineHeight: 1.25,
  );

  static const material = _ForumCardMetrics(
    topPadding: 14.0,
    iconSize: 48.0,
    iconRadius: Dimen.radiusM,
    iconGap: 6.0,
    fontSize: 13.0,
    lineHeight: 1.25,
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

/// 为 Material 版块网格（收藏版块 / 分类版块）构造统一的列数与尺寸代理。
///
/// 会结合系统文字缩放（[textScaler]）为两行版块名预留足够垂直空间，避免
/// 大字号或中英文混排时出现底部溢出。
SliverGridDelegate buildForumGridDelegate({
  required double availableWidth,
  required bool isWide,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  const metrics = _ForumCardMetrics.material;
  final chromeHeight =
      metrics.topPadding +
      metrics.iconSize +
      metrics.iconGap +
      _kMaterialGridBottomReserve;
  final scaledTwoLineHeight =
      (textScaler.scale(metrics.fontSize) *
              _kMaterialGridLineHeightReserveMultiplier *
              2)
          .ceilToDouble();
  final baseHeight = isWide
      ? _kMaterialGridBaseHeightWide
      : _kMaterialGridBaseHeightCompact;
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
    maxCrossAxisExtent: 136,
    mainAxisExtent: mainAxisExtent,
  );
}

/// 平台自适应版块网格 Sliver：
/// - Apple 风格：按行自适应高度（[SliverAppleForumGrid]），通过 [SliverLayoutBuilder]
///   直接读取真实内容宽，消除调用方手动扣边距耦合；
/// - Material You：固定 `mainAxisExtent` 的 [SliverGrid.builder]。
class SliverForumGrid extends StatelessWidget {
  const SliverForumGrid({
    super.key,
    required this.availableWidth,
    required this.isWide,
    required this.useAppleCards,
    required this.itemCount,
    required this.itemBuilder,
  });

  final double availableWidth;
  final bool isWide;
  final bool useAppleCards;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return SliverLayoutBuilder(
        builder: (_, sliverConstraints) => SliverAppleForumGrid(
          availableWidth: availableWidth,
          contentWidth: sliverConstraints.crossAxisExtent,
          useAppleCards: useAppleCards,
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        ),
      );
    }
    return SliverGrid.builder(
      gridDelegate: buildForumGridDelegate(
        availableWidth: availableWidth,
        isWide: isWide,
        textScaler: MediaQuery.textScalerOf(context),
      ),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );
  }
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

    final iconBox = ForumIconWidget(
      forum,
      size: metrics.iconSize,
      radius: metrics.iconRadius,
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
