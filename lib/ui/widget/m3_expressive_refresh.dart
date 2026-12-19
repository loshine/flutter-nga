import 'dart:math' as math;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/physics.dart' as physics;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';

const double _kHeaderIndicatorSize = 48.0;

/// Material 3 Expressive 下拉刷新 Header：
/// 拉动阶段使用定态 `LoadingIndicator.contained(value: progress)` 随手势从圆形平滑形变为
/// `softBurst`，进入刷新态后切换 `value: null` 无缝衔接不定态循环形变。
class M3ExpressiveRefreshHeader extends Header {
  const M3ExpressiveRefreshHeader({
    this.key,
    super.triggerOffset = 72,
    super.clamping = true,
    super.triggerMode,
    super.position,
    super.processedDuration = Motion.durationShort4,
    physics.SpringDescription? spring,
    super.springRebound = false,
    SpringBuilder? readySpringBuilder,
    FrictionFactor? frictionFactor,
    super.safeArea,
    super.infiniteOffset,
    super.hitOver,
    super.infiniteHitOver,
    super.hapticFeedback,
    super.triggerWhenRelease,
    super.maxOverOffset,
    this.color,
    this.containerColor,
    this.containerShape,
    this.semanticsLabel,
  }) : super(
         spring: spring ?? (clamping ? kMaterialSpring : null),
         readySpringBuilder: readySpringBuilder ?? kMaterialReadySpringBuilder,
         frictionFactor: frictionFactor ?? kMaterialFrictionFactor,
         horizontalFrictionFactor:
             frictionFactor ?? kMaterialHorizontalFrictionFactor,
       );

  final Key? key;
  final Color? color;
  final Color? containerColor;
  final ShapeBorder? containerShape;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context, IndicatorState state) {
    return _M3ExpressiveRefreshHeaderIndicator(
      key: key,
      state: state,
      disappearDuration: processedDuration,
      color: color,
      containerColor: containerColor,
      containerShape: containerShape,
      semanticsLabel: semanticsLabel,
    );
  }
}

class _M3ExpressiveRefreshHeaderIndicator extends StatelessWidget {
  const _M3ExpressiveRefreshHeaderIndicator({
    super.key,
    required this.state,
    required this.disappearDuration,
    this.color,
    this.containerColor,
    this.containerShape,
    this.semanticsLabel,
  });

  final IndicatorState state;
  final Duration disappearDuration;
  final Color? color;
  final Color? containerColor;
  final ShapeBorder? containerShape;
  final String? semanticsLabel;

  double? _resolveIndicatorValue() {
    switch (state.mode) {
      case IndicatorMode.drag:
      case IndicatorMode.armed:
        final span = state.actualTriggerOffset > 0
            ? state.actualTriggerOffset
            : state.triggerOffset;
        if (span <= 0) return 0.0;
        return (state.offset / span).clamp(0.0, 1.0);
      case IndicatorMode.ready:
      case IndicatorMode.processing:
        return null;
      case IndicatorMode.processed:
      case IndicatorMode.done:
      case IndicatorMode.inactive:
      case IndicatorMode.secondaryArmed:
      case IndicatorMode.secondaryReady:
      case IndicatorMode.secondaryOpen:
      case IndicatorMode.secondaryClosing:
        return 1.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    var offset = state.offset;
    if (state.indicator.infiniteOffset != null &&
        state.indicator.position == IndicatorPosition.locator &&
        (state.mode != IndicatorMode.inactive ||
            state.result == IndicatorResult.noMore)) {
      offset = state.actualTriggerOffset;
    }
    if (offset <= 0 && state.mode == IndicatorMode.inactive) {
      return const SizedBox.shrink();
    }

    final span = state.actualTriggerOffset > 0
        ? state.actualTriggerOffset
        : state.triggerOffset;
    final pullFraction = span > 0 ? (offset / span).clamp(0.0, 1.0) : 1.0;
    final isDisappearing =
        state.mode == IndicatorMode.processed ||
        state.mode == IndicatorMode.done;
    final reducedMotion = Motion.isReducedMotion(context);
    final dragScale = !reducedMotion && state.mode == IndicatorMode.drag
        ? 0.65 + 0.35 * pullFraction
        : 1.0;
    final dragOpacity = state.mode == IndicatorMode.drag
        ? (pullFraction * 1.4).clamp(0.0, 1.0)
        : 1.0;

    final indicator = Transform.scale(
      scale: dragScale,
      child: Opacity(
        opacity: dragOpacity,
        child: AnimatedScale(
          duration: Motion.resolveDuration(context, disappearDuration),
          curve: Motion.expressiveFastEffectsCurve,
          scale: isDisappearing ? 0.0 : 1.0,
          child: LoadingIndicator.contained(
            value: _resolveIndicatorValue(),
            color: color,
            containerColor: containerColor,
            containerShape: containerShape,
            semanticsLabel: semanticsLabel ?? '正在刷新',
          ),
        ),
      ),
    );

    final isVertical = state.axis == Axis.vertical;
    final extra = math.max(
      offset - state.safeOffset - _kHeaderIndicatorSize,
      0.0,
    );
    final edgePadding = extra / 2;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          width: isVertical ? double.infinity : offset,
          height: isVertical ? offset : double.infinity,
        ),
        Positioned(
          top: isVertical ? (state.reverse ? edgePadding : null) : 0,
          bottom: isVertical ? (state.reverse ? null : edgePadding) : 0,
          left: isVertical ? 0 : (state.reverse ? edgePadding : null),
          right: isVertical ? 0 : (state.reverse ? null : edgePadding),
          child: Center(child: indicator),
        ),
      ],
    );
  }
}

/// Material 3 Expressive 上拉加载 Footer：
/// 紧凑 [LoadingIndicator] + 状态文案，支持 `safeArea` 与悬浮底栏底部避让
///（[avoidFloatingBottomBar] / [bottomClearance]）。
class M3ExpressiveLoadFooter extends Footer {
  const M3ExpressiveLoadFooter({
    this.key,
    super.triggerOffset = 64,
    super.clamping = false,
    super.triggerMode,
    super.position,
    super.processedDuration = Duration.zero,
    super.spring,
    super.readySpringBuilder,
    super.springRebound,
    super.frictionFactor,
    bool? safeArea,
    super.infiniteOffset = 64,
    super.hitOver,
    super.infiniteHitOver,
    super.hapticFeedback,
    super.triggerWhenReach,
    super.triggerWhenRelease,
    super.maxOverOffset,
    this.avoidFloatingBottomBar = false,
    this.bottomClearance,
    this.dragText = '上拉加载更多',
    this.armedText = '松开加载更多',
    this.readyText = '正在加载…',
    this.processingText = '正在加载…',
    this.processedText = '加载完成',
    this.failedText = '加载失败',
    this.noMoreText = '已经到底了',
    this.showText = true,
    this.indicatorSize = 24,
  }) : super(safeArea: safeArea ?? !avoidFloatingBottomBar);

  final Key? key;

  /// 为 `Scaffold(extendBody: true)` + 悬浮底栏场景自动垫出 `MediaQuery.paddingOf(context).bottom`，
  /// 并在未显式传入 `safeArea` 时关闭内置 `safeArea` 避免重复留白。
  final bool avoidFloatingBottomBar;

  /// 显式指定底部避让高度；非空时优先于 [avoidFloatingBottomBar] 的 `MediaQuery.paddingOf(context).bottom`。
  final double? bottomClearance;

  final String dragText;
  final String armedText;
  final String readyText;
  final String processingText;
  final String processedText;
  final String failedText;
  final String noMoreText;
  final bool showText;
  final double indicatorSize;

  @override
  Widget build(BuildContext context, IndicatorState state) {
    return _M3ExpressiveLoadFooterIndicator(
      key: key,
      state: state,
      avoidFloatingBottomBar: avoidFloatingBottomBar,
      bottomClearance: bottomClearance,
      dragText: dragText,
      armedText: armedText,
      readyText: readyText,
      processingText: processingText,
      processedText: processedText,
      failedText: failedText,
      noMoreText: noMoreText,
      showText: showText,
      indicatorSize: indicatorSize,
    );
  }
}

class _M3ExpressiveLoadFooterIndicator extends StatelessWidget {
  const _M3ExpressiveLoadFooterIndicator({
    super.key,
    required this.state,
    required this.avoidFloatingBottomBar,
    required this.bottomClearance,
    required this.dragText,
    required this.armedText,
    required this.readyText,
    required this.processingText,
    required this.processedText,
    required this.failedText,
    required this.noMoreText,
    required this.showText,
    required this.indicatorSize,
  });

  final IndicatorState state;
  final bool avoidFloatingBottomBar;
  final double? bottomClearance;
  final String dragText;
  final String armedText;
  final String readyText;
  final String processingText;
  final String processedText;
  final String failedText;
  final String noMoreText;
  final bool showText;
  final double indicatorSize;

  String _resolveLabel() {
    if (state.result == IndicatorResult.noMore) {
      return noMoreText;
    }
    switch (state.mode) {
      case IndicatorMode.drag:
        return dragText;
      case IndicatorMode.armed:
        return armedText;
      case IndicatorMode.ready:
        return readyText;
      case IndicatorMode.processing:
        return processingText;
      case IndicatorMode.processed:
      case IndicatorMode.done:
        return state.result == IndicatorResult.fail
            ? failedText
            : processedText;
      default:
        return dragText;
    }
  }

  Widget _buildLeading(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final constraints = BoxConstraints.tightFor(
      width: indicatorSize,
      height: indicatorSize,
    );
    if (state.result == IndicatorResult.noMore) {
      return Icon(
        Icons.done_all_rounded,
        size: 16,
        color: colorScheme.onSurfaceVariant,
      );
    }
    if (state.mode == IndicatorMode.ready ||
        state.mode == IndicatorMode.processing) {
      return LoadingIndicator(
        constraints: constraints,
        semanticsLabel: processingText,
      );
    }
    if (state.mode == IndicatorMode.processed ||
        state.mode == IndicatorMode.done) {
      if (state.result == IndicatorResult.fail) {
        return Icon(Icons.error_outline, size: 18, color: colorScheme.error);
      }
      return Icon(Icons.check_rounded, size: 18, color: colorScheme.primary);
    }
    final span = state.actualTriggerOffset > 0
        ? state.actualTriggerOffset
        : state.triggerOffset;
    final progress = span > 0 ? (state.offset / span).clamp(0.0, 1.0) : 0.0;
    return LoadingIndicator(value: progress, constraints: constraints);
  }

  @override
  Widget build(BuildContext context) {
    var effectiveOffset = state.offset;
    if (state.indicator.infiniteOffset != null &&
        state.indicator.position == IndicatorPosition.locator &&
        (state.mode != IndicatorMode.inactive ||
            state.result == IndicatorResult.noMore)) {
      effectiveOffset = state.actualTriggerOffset;
    }
    if (effectiveOffset <= 0) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isError =
        state.result == IndicatorResult.fail &&
        (state.mode == IndicatorMode.processed ||
            state.mode == IndicatorMode.done);

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildLeading(context),
        if (showText) ...[
          const SizedBox(width: Dimen.spacingS),
          Text(
            _resolveLabel(),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isError ? colorScheme.error : colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    final isVertical = state.axis == Axis.vertical;
    Widget result;
    if (isVertical) {
      result = SizedBox(
        width: double.infinity,
        height: effectiveOffset,
        child: ClipRect(
          child: OverflowBox(
            minHeight: 0,
            maxHeight: math.max(effectiveOffset, state.triggerOffset),
            alignment: state.reverse
                ? Alignment.bottomCenter
                : Alignment.topCenter,
            child: SizedBox(
              height: state.triggerOffset,
              child: Center(child: row),
            ),
          ),
        ),
      );
    } else {
      result = SizedBox(
        width: effectiveOffset,
        height: double.infinity,
        child: ClipRect(child: Center(child: _buildLeading(context))),
      );
    }

    final resolvedClearance =
        bottomClearance ??
        (avoidFloatingBottomBar ? MediaQuery.paddingOf(context).bottom : 0.0);
    if (isVertical && resolvedClearance > 0) {
      result = Padding(
        padding: EdgeInsets.only(bottom: resolvedClearance),
        child: result,
      );
    }
    return result;
  }
}
