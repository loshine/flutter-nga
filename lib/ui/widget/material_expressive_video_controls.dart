import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';

/// Material 3 Expressive 风格视频控制栏：
/// - 上下柔和渐变遮罩，中段画面通透；
/// - 居中主播放/暂停钮带 M3 Expressive 形态变形（暂停圆形 ↔ 播放圆角方）与主题色；
/// - 顶部右侧悬浮倍速胶囊、静音与更多菜单（M3 圆角 BottomSheet）；
/// - 底部独立宽进度条（M3 Expressive 竖胶囊滑块）+ 时间与全屏操作行。
class MaterialExpressiveVideoControls extends StatefulWidget {
  const MaterialExpressiveVideoControls({super.key});

  @override
  State<MaterialExpressiveVideoControls> createState() =>
      _MaterialExpressiveVideoControlsState();
}

class _MaterialExpressiveVideoControlsState
    extends State<MaterialExpressiveVideoControls>
    with VideoControlsStateMixin<MaterialExpressiveVideoControls> {
  Future<void> _openSpeedSheet() async {
    final video = videoController;
    if (video == null) return;
    cancelHideTimer();
    final speeds = chewie.playbackSpeeds;
    final current = latestValue.playbackSpeed;
    final titleText =
        chewie.optionsTranslation?.playbackSpeedButtonText ?? '倍速播放';

    final selected = await showModalBottomSheet<double>(
      context: context,
      useRootNavigator: chewie.useRootNavigator,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colorScheme = theme.colorScheme;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titleText,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final speed in speeds)
                      ChoiceChip(
                        label: Text(formatPlaybackSpeed(speed)),
                        selected: (speed - current).abs() < 0.01,
                        selectedColor: colorScheme.primaryContainer,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: (speed - current).abs() < 0.01
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.onSurface,
                        ),
                        shape: const StadiumBorder(),
                        onSelected: (_) =>
                            Navigator.of(sheetContext).pop(speed),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected != null && mounted) {
      await video.setPlaybackSpeed(selected);
    }
    restartHideTimerIfPlaying();
  }

  Future<void> _openOptionsSheet({
    bool includeSpeedOption = false,
    bool includeMuteOption = false,
  }) async {
    final extra = chewie.additionalOptions?.call(context) ?? const [];
    final showSpeed = includeSpeedOption && chewie.allowPlaybackSpeedChanging;
    final showMute = includeMuteOption && chewie.allowMuting;
    if (extra.isEmpty && !showSpeed && !showMute) return;
    cancelHideTimer();

    var openSpeedAfterClose = false;
    var toggleMuteAfterClose = false;
    final isMuted = latestValue.volume <= 0;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: chewie.useRootNavigator,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showMute)
                  ListTile(
                    leading: Icon(
                      isMuted
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    title: Text(isMuted ? '取消静音' : '静音'),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dimen.radiusM),
                    ),
                    onTap: () {
                      toggleMuteAfterClose = true;
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                if (showSpeed)
                  ListTile(
                    leading: Icon(
                      Icons.speed_rounded,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    title: const Text('播放速度'),
                    trailing: Text(
                      formatPlaybackSpeed(latestValue.playbackSpeed),
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dimen.radiusM),
                    ),
                    onTap: () {
                      openSpeedAfterClose = true;
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                for (final item in extra)
                  ListTile(
                    leading: Icon(
                      item.iconData,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    title: Text(item.title),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Dimen.radiusM),
                    ),
                    onTap: () => item.onTap(sheetContext),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (toggleMuteAfterClose && mounted) {
      await toggleMute();
    }
    if (openSpeedAfterClose && mounted) {
      await _openSpeedSheet();
      return;
    }
    restartHideTimerIfPlaying();
  }

  /// 恒定黑色视频遮罩上的高对比前景强调色（亮色模式取 tone 80 的 inversePrimary，
  /// 暗色模式取 tone 80 的 primary，避免直接使用 primaryContainer 导致暗底对比度不足）。
  static Color _accentOnDarkScrim(ColorScheme colorScheme) {
    return colorScheme.brightness == Brightness.dark
        ? colorScheme.primary
        : colorScheme.inversePrimary;
  }

  static double _measureSingleLineWidth(
    String text, {
    required TextStyle? style,
    required TextScaler textScaler,
    required TextDirection textDirection,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    if (latestValue.hasError) {
      return buildControlsErrorFallback(
        context,
        fallbackIcon: Icons.error_outline_rounded,
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final accentOnDark = _accentOnDarkScrim(colorScheme);
    final isFullScreen = chewie.isFullScreen;
    final duration = latestValue.duration;

    final isBuffering = latestValue.isBuffering && !dragging;

    return MouseRegion(
      onHover: (_) => onControlsHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: toggleControlsVisibility,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isBuffering && hideControls)
              Center(
                child: SizedBox.square(
                  dimension: 36,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: accentOnDark,
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: hideControls ? 0.0 : 1.0,
              duration: Motion.resolveDuration(
                context,
                Motion.expressiveDefaultEffectsDuration,
              ),
              curve: Motion.expressiveDefaultEffectsCurve,
              child: IgnorePointer(
                ignoring: hideControls,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final availableHeight = constraints.maxHeight;
                    final availableWidth = constraints.maxWidth;
                    // 仅按当前控件的实际布局高度判定紧凑模式：全屏路由过渡期间共享控制器的
                    // isFullScreen 会先翻转为 true，而原内联播放器仍按小尺寸重建。
                    final isCompactHeight =
                        availableHeight.isFinite && availableHeight < 192;
                    final isUltraCompactHeight =
                        isCompactHeight && availableHeight < 130;
                    final useFullScreenMetrics =
                        isFullScreen && !isCompactHeight;
                    final topInset = useFullScreenMetrics ? 12.0 : 6.0;
                    final bottomInset = useFullScreenMetrics
                        ? 12.0
                        : (isCompactHeight ? 2.0 : 4.0);
                    final buttonExtent = useFullScreenMetrics
                        ? 44.0
                        : (isUltraCompactHeight
                              ? 32.0
                              : (isCompactHeight ? 36.0 : 40.0));
                    final sliderHeight = isUltraCompactHeight
                        ? 22.0
                        : (isCompactHeight ? 24.0 : 40.0);
                    final playButtonSize = isUltraCompactHeight
                        ? 44.0
                        : (isCompactHeight ? 48.0 : 56.0);
                    final secondaryButtonExtent = isUltraCompactHeight
                        ? 40.0
                        : (isCompactHeight ? 44.0 : 48.0);
                    final textTheme = Theme.of(context).textTheme;
                    final textScaler = MediaQuery.textScalerOf(context);
                    final textDirection = Directionality.of(context);
                    final labelSmallSize =
                        textTheme.labelSmall?.fontSize ?? 11.0;
                    final scaledTimeHeight =
                        textScaler.scale(labelSmallSize) * 1.45 + 10.0;
                    final estimatedMetaRowHeight = math.max(
                      buttonExtent,
                      scaledTimeHeight,
                    );
                    const minPlayableCenterHeight = 40.0;
                    // 超矮视频（如窄容器内 3:1 视频或叠加 2x 大字号）若继续渲染两行底栏会挤占
                    // 中央播放钮至不可操作甚至溢出，切换为精简单行控制区以保住 >=40dp 主按钮热区。
                    final isMinimalHeight =
                        isCompactHeight &&
                        (availableHeight -
                                (sliderHeight +
                                    estimatedMetaRowHeight +
                                    bottomInset)) <
                            minPlayableCenterHeight;
                    final showMinimalSlider =
                        isMinimalHeight && availableHeight >= 64.0;
                    // 高度充足时三段分区（顶部浮岛 / 中央播放组 / 底部栏）；
                    // 紧凑高度下将顶部辅助动作收进底部元信息行；窄屏或大字号下依据实测文本宽度
                    // 依次将倍速、静音收进「更多」菜单，避免顶部浮岛溢出或时间胶囊被挤到省略。
                    final showTopCluster = !isCompactHeight;
                    final speedLabel = formatPlaybackSpeed(
                      latestValue.playbackSpeed,
                    );
                    final speedTextStyle = textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    );
                    final measuredSpeedWidth = _measureSingleLineWidth(
                      speedLabel,
                      style: speedTextStyle,
                      textScaler: textScaler,
                      textDirection: textDirection,
                    );
                    final topSpeedButtonWidth =
                        math.max(buttonExtent, measuredSpeedWidth + 16.0) + 2.0;
                    final topInnerBudget = math.max(0.0, availableWidth - 24.0);
                    final topMuteWidth = chewie.allowMuting
                        ? buttonExtent
                        : 0.0;
                    final baseTopMoreWidth = hasMoreOptions
                        ? buttonExtent
                        : 0.0;
                    final showTopSpeedInline =
                        showTopCluster &&
                        chewie.allowPlaybackSpeedChanging &&
                        (topSpeedButtonWidth +
                                topMuteWidth +
                                baseTopMoreWidth <=
                            topInnerBudget);
                    final includeSpeedInTopMore =
                        showTopCluster &&
                        chewie.allowPlaybackSpeedChanging &&
                        !showTopSpeedInline;
                    final topNeedsMore =
                        hasMoreOptions || includeSpeedInTopMore;
                    final showTopMuteInline =
                        showTopCluster &&
                        chewie.allowMuting &&
                        ((showTopSpeedInline ? topSpeedButtonWidth : 0.0) +
                                topMuteWidth +
                                (topNeedsMore ? buttonExtent : 0.0) <=
                            topInnerBudget);
                    final includeMuteInTopMore =
                        showTopCluster &&
                        chewie.allowMuting &&
                        !showTopMuteInline;
                    final showTopMore =
                        hasMoreOptions ||
                        includeSpeedInTopMore ||
                        includeMuteInTopMore;

                    final bottomHorizontalPadding =
                        (isCompactHeight && availableWidth < 220) ? 8.0 : 12.0;
                    final metaRowWidth = math.max(
                      0.0,
                      availableWidth - bottomHorizontalPadding * 2,
                    );
                    final fullTimeText =
                        '${formatMediaDuration(displayedPosition)} / ${formatMediaDuration(duration)}';
                    final timeTextStyle = textTheme.labelSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    );
                    final measuredFullTimeWidth = _measureSingleLineWidth(
                      fullTimeText,
                      style: timeTextStyle,
                      textScaler: textScaler,
                      textDirection: textDirection,
                    );
                    final proportionalFullTimeWidth =
                        textScaler.scale(labelSmallSize) *
                        fullTimeText.length *
                        0.54;
                    final targetTimeTextWidth = math.min(
                      measuredFullTimeWidth,
                      proportionalFullTimeWidth,
                    );
                    final targetTimePillWidth = targetTimeTextWidth + 18.0;
                    final fullScreenWidth = chewie.allowFullScreen
                        ? buttonExtent
                        : 0.0;
                    final compactSpeedButtonWidth =
                        math.max(buttonExtent, measuredSpeedWidth + 12.0) + 2.0;
                    final compactMuteWidth = chewie.allowMuting
                        ? buttonExtent
                        : 0.0;
                    final showSpeedInline =
                        !showTopCluster &&
                        !isMinimalHeight &&
                        availableWidth >= 280 &&
                        chewie.allowPlaybackSpeedChanging &&
                        (targetTimePillWidth +
                                4.0 +
                                compactSpeedButtonWidth +
                                compactMuteWidth +
                                (hasMoreOptions ? buttonExtent : 0.0) +
                                fullScreenWidth <=
                            metaRowWidth);
                    final includeSpeedInBottomMore =
                        !showTopCluster &&
                        !showSpeedInline &&
                        chewie.allowPlaybackSpeedChanging;
                    final compactNeedsMoreBeforeMute =
                        hasMoreOptions || includeSpeedInBottomMore;
                    final showMuteInlineInCompact =
                        !showTopCluster &&
                        !isMinimalHeight &&
                        chewie.allowMuting &&
                        (targetTimePillWidth +
                                4.0 +
                                (showSpeedInline
                                    ? compactSpeedButtonWidth
                                    : 0.0) +
                                compactMuteWidth +
                                (compactNeedsMoreBeforeMute
                                    ? buttonExtent
                                    : 0.0) +
                                fullScreenWidth <=
                            metaRowWidth);
                    final showMuteInlineInMinimal =
                        isMinimalHeight &&
                        availableWidth >= 200 &&
                        chewie.allowMuting;
                    final showBottomMuteInline = isMinimalHeight
                        ? showMuteInlineInMinimal
                        : showMuteInlineInCompact;
                    final includeMuteInBottomMore =
                        !showTopCluster &&
                        chewie.allowMuting &&
                        !showBottomMuteInline;
                    final showBottomMore =
                        hasMoreOptions ||
                        includeSpeedInBottomMore ||
                        includeMuteInBottomMore;
                    final usedMetaActionWidth =
                        (!showTopCluster && showSpeedInline
                            ? compactSpeedButtonWidth
                            : 0.0) +
                        (!showTopCluster && showMuteInlineInCompact
                            ? buttonExtent
                            : 0.0) +
                        (!showTopCluster && showBottomMore
                            ? buttonExtent
                            : 0.0) +
                        fullScreenWidth +
                        4.0;
                    final availableTimeTextWidth =
                        metaRowWidth - usedMetaActionWidth - 18.0;
                    final showCompactPositionOnly =
                        !isMinimalHeight &&
                        availableTimeTextWidth < targetTimeTextWidth;

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // 顶部柔和渐变
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: 68,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x9E000000),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 底部柔和渐变
                        const Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          height: 92,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xC2000000),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 按实际内容高度物理划分三段/两段/极简控制区，确保大字号与任意尺寸下零重叠
                        Positioned.fill(
                          child: Column(
                            children: [
                              if (showTopCluster)
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    8,
                                    topInset,
                                    8,
                                    0,
                                  ),
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: _buildTopFloatingCluster(
                                      accentOnDark: accentOnDark,
                                      buttonExtent: buttonExtent,
                                      showSpeed: showTopSpeedInline,
                                      showMute: showTopMuteInline,
                                      showMore: showTopMore,
                                      includeSpeedInMore: includeSpeedInTopMore,
                                      includeMuteInMore: includeMuteInTopMore,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: isMinimalHeight
                                        ? _buildMinimalExpressiveActions(
                                            colorScheme,
                                            isBuffering: isBuffering,
                                            isFullScreen: isFullScreen,
                                            showMute: showMuteInlineInMinimal,
                                            showMore: showBottomMore,
                                            includeSpeedInMore:
                                                includeSpeedInBottomMore,
                                            includeMuteInMore:
                                                includeMuteInBottomMore,
                                          )
                                        : _buildCenterExpressiveActions(
                                            colorScheme,
                                            isBuffering: isBuffering,
                                            playButtonSize: playButtonSize,
                                            secondaryButtonExtent:
                                                secondaryButtonExtent,
                                            actionGap: isCompactHeight
                                                ? 12.0
                                                : 18.0,
                                          ),
                                  ),
                                ),
                              ),
                              if (!isMinimalHeight)
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    bottomHorizontalPadding,
                                    0,
                                    bottomHorizontalPadding,
                                    bottomInset,
                                  ),
                                  child: _buildBottomExpressiveBar(
                                    accentOnDark: accentOnDark,
                                    isFullScreen: isFullScreen,
                                    buttonExtent: buttonExtent,
                                    sliderHeight: sliderHeight,
                                    includeInlineCluster: !showTopCluster,
                                    showSpeedInline: showSpeedInline,
                                    showMuteInline: showMuteInlineInCompact,
                                    showMore: showBottomMore,
                                    includeSpeedInMore:
                                        includeSpeedInBottomMore,
                                    includeMuteInMore: includeMuteInBottomMore,
                                    showCompactPositionOnly:
                                        showCompactPositionOnly,
                                    displayedPosition: displayedPosition,
                                    totalDuration: duration,
                                    progressFraction: progressFraction,
                                    bufferedFraction: bufferedFraction,
                                  ),
                                )
                              else if (showMinimalSlider)
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    bottomInset,
                                  ),
                                  child: MaterialExpressiveProgressSlider(
                                    key: const Key(
                                      'm3_video_controls_progress_slider',
                                    ),
                                    progress: progressFraction,
                                    buffered: bufferedFraction,
                                    activeColor: accentOnDark,
                                    inactiveColor: Colors.white.withValues(
                                      alpha: 0.24,
                                    ),
                                    bufferedColor: Colors.white.withValues(
                                      alpha: 0.44,
                                    ),
                                    thumbColor: accentOnDark,
                                    height: 18,
                                    dragging: dragging,
                                    enabled:
                                        chewie.draggableProgressBar &&
                                        duration > Duration.zero,
                                    onTapSeek: (f) => unawaited(onSeekTap(f)),
                                    onDragStart: onSeekDragStart,
                                    onDragUpdate: onSeekDragUpdate,
                                    onDragEnd: (f) =>
                                        unawaited(onSeekDragEnd(f)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayPauseMorphButton(
    ColorScheme colorScheme, {
    required bool isBuffering,
    required double playButtonSize,
  }) {
    final isPlaying = latestValue.isPlaying;
    final isDark = colorScheme.brightness == Brightness.dark;
    // 视频遮罩恒为深色背景：亮色主题 primaryContainer（tone 90）与暗色主题 primary（tone 80）
    // 均保持高亮底色 + 深色图标，避免暗色下 primaryContainer（tone 30）沉入黑底。
    final centerBackground =
        (isDark ? colorScheme.primary : colorScheme.primaryContainer)
            .withValues(alpha: 0.96);
    final centerForeground = isDark
        ? colorScheme.onPrimary
        : colorScheme.onPrimaryContainer;
    final playIcon = isPlaying
        ? Icons.pause_rounded
        : (isCompleted ? Icons.replay_rounded : Icons.play_arrow_rounded);
    final playIconSize = playButtonSize >= 56
        ? 32.0
        : (playButtonSize >= 44 ? 28.0 : 24.0);

    return MaterialExpressiveMorphButton(
      key: const Key('m3_video_play_pause_button'),
      surfaceKey: const Key('m3_video_play_pause_button_surface'),
      tooltip: isPlaying ? '暂停' : (isCompleted ? '重播' : '播放'),
      size: playButtonSize,
      borderRadius: isPlaying
          ? (playButtonSize >= 44 ? 16 : 12)
          : playButtonSize / 2,
      backgroundColor: centerBackground,
      foregroundColor: centerForeground,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.28),
          blurRadius: 12,
          offset: const Offset(0, 3),
        ),
      ],
      onTap: () => unawaited(togglePlayPause()),
      child: isBuffering
          ? SizedBox.square(
              dimension: playButtonSize >= 44 ? 24 : 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.8,
                color: centerForeground,
              ),
            )
          : Icon(playIcon, color: centerForeground, size: playIconSize),
    );
  }

  Widget _buildMinimalExpressiveActions(
    ColorScheme colorScheme, {
    required bool isBuffering,
    required bool isFullScreen,
    required bool showMute,
    required bool showMore,
    required bool includeSpeedInMore,
    required bool includeMuteInMore,
  }) {
    final isMuted = latestValue.volume <= 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        key: const Key('m3_video_controls_center_actions'),
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildPlayPauseMorphButton(
            colorScheme,
            isBuffering: isBuffering,
            playButtonSize: 40,
          ),
          if (showMute || showMore || chewie.allowFullScreen)
            const SizedBox(width: 8),
          if (showMute)
            _ExpressiveSmallIconButton(
              tooltip: isMuted ? '取消静音' : '静音',
              icon: isMuted
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              iconSize: 18,
              touchExtent: 36,
              onTap: () => unawaited(toggleMute()),
            ),
          if (showMore)
            _ExpressiveSmallIconButton(
              tooltip: '更多操作',
              icon: Icons.more_vert_rounded,
              iconSize: 18,
              touchExtent: 36,
              onTap: () => unawaited(
                _openOptionsSheet(
                  includeSpeedOption: includeSpeedInMore,
                  includeMuteOption: includeMuteInMore,
                ),
              ),
            ),
          if (chewie.allowFullScreen)
            _ExpressiveSmallIconButton(
              tooltip: isFullScreen ? '退出全屏' : '全屏播放',
              icon: isFullScreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              iconSize: 20,
              touchExtent: 36,
              onTap: () {
                chewie.toggleFullScreen();
                restartHideTimerIfPlaying();
              },
            ),
        ],
      ),
    );
  }

  Widget _buildCenterExpressiveActions(
    ColorScheme colorScheme, {
    required bool isBuffering,
    required double playButtonSize,
    required double secondaryButtonExtent,
    required double actionGap,
  }) {
    return Row(
      key: const Key('m3_video_controls_center_actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _ExpressiveSecondaryCircleButton(
          tooltip: '快退 10 秒',
          icon: Icons.replay_10_rounded,
          touchExtent: secondaryButtonExtent,
          onTap: () => unawaited(seekBy(const Duration(seconds: -10))),
        ),
        SizedBox(width: actionGap),
        _buildPlayPauseMorphButton(
          colorScheme,
          isBuffering: isBuffering,
          playButtonSize: playButtonSize,
        ),
        SizedBox(width: actionGap),
        _ExpressiveSecondaryCircleButton(
          tooltip: '快进 10 秒',
          icon: Icons.forward_10_rounded,
          touchExtent: secondaryButtonExtent,
          onTap: () => unawaited(seekBy(const Duration(seconds: 10))),
        ),
      ],
    );
  }

  Widget _buildTopFloatingCluster({
    required Color accentOnDark,
    required double buttonExtent,
    required bool showSpeed,
    required bool showMute,
    required bool showMore,
    required bool includeSpeedInMore,
    required bool includeMuteInMore,
  }) {
    final isMuted = latestValue.volume <= 0;
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x88141418),
        borderRadius: BorderRadius.circular(Dimen.radiusLargeIncreased),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showSpeed)
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(Dimen.radiusL),
                  onTap: () => unawaited(_openSpeedSheet()),
                  child: Container(
                    constraints: BoxConstraints(
                      minWidth: buttonExtent,
                      minHeight: buttonExtent,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      formatPlaybackSpeed(latestValue.playbackSpeed),
                      style: textTheme.labelMedium?.copyWith(
                        color: (latestValue.playbackSpeed - 1.0).abs() > 0.01
                            ? accentOnDark
                            : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            if (showMute)
              _ExpressiveSmallIconButton(
                tooltip: isMuted ? '取消静音' : '静音',
                icon: isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                touchExtent: buttonExtent,
                onTap: () => unawaited(toggleMute()),
              ),
            if (showMore)
              _ExpressiveSmallIconButton(
                tooltip: '更多操作',
                icon: Icons.more_vert_rounded,
                touchExtent: buttonExtent,
                onTap: () => unawaited(
                  _openOptionsSheet(
                    includeSpeedOption: includeSpeedInMore,
                    includeMuteOption: includeMuteInMore,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomExpressiveBar({
    required Color accentOnDark,
    required bool isFullScreen,
    required double buttonExtent,
    required double sliderHeight,
    required bool includeInlineCluster,
    required bool showSpeedInline,
    required bool showMuteInline,
    required bool showMore,
    required bool includeSpeedInMore,
    required bool includeMuteInMore,
    required bool showCompactPositionOnly,
    required Duration displayedPosition,
    required Duration totalDuration,
    required double progressFraction,
    required double bufferedFraction,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final isMuted = latestValue.volume <= 0;
    final compactIconSize = buttonExtent < 38 ? 18.0 : 20.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MaterialExpressiveProgressSlider(
          key: const Key('m3_video_controls_progress_slider'),
          progress: progressFraction,
          buffered: bufferedFraction,
          activeColor: accentOnDark,
          inactiveColor: Colors.white.withValues(alpha: 0.24),
          bufferedColor: Colors.white.withValues(alpha: 0.44),
          thumbColor: accentOnDark,
          height: sliderHeight,
          dragging: dragging,
          enabled: chewie.draggableProgressBar && totalDuration > Duration.zero,
          onTapSeek: (f) => unawaited(onSeekTap(f)),
          onDragStart: onSeekDragStart,
          onDragUpdate: onSeekDragUpdate,
          onDragEnd: (f) => unawaited(onSeekDragEnd(f)),
        ),
        Row(
          key: const Key('m3_video_controls_meta_row'),
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  key: const Key('m3_video_controls_time_pill'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x88141418),
                    borderRadius: BorderRadius.circular(Dimen.radiusS),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                      width: 0.5,
                    ),
                  ),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: formatMediaDuration(displayedPosition),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (!showCompactPositionOnly)
                          TextSpan(
                            text: ' / ${formatMediaDuration(totalDuration)}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (includeInlineCluster && showSpeedInline)
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(Dimen.radiusL),
                  onTap: () => unawaited(_openSpeedSheet()),
                  child: Container(
                    constraints: BoxConstraints(
                      minWidth: buttonExtent,
                      minHeight: buttonExtent,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      formatPlaybackSpeed(latestValue.playbackSpeed),
                      style: textTheme.labelMedium?.copyWith(
                        color: (latestValue.playbackSpeed - 1.0).abs() > 0.01
                            ? accentOnDark
                            : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            if (includeInlineCluster && showMuteInline)
              _ExpressiveSmallIconButton(
                tooltip: isMuted ? '取消静音' : '静音',
                icon: isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                iconSize: compactIconSize,
                touchExtent: buttonExtent,
                onTap: () => unawaited(toggleMute()),
              ),
            if (includeInlineCluster && showMore)
              _ExpressiveSmallIconButton(
                tooltip: '更多操作',
                icon: Icons.more_vert_rounded,
                iconSize: compactIconSize,
                touchExtent: buttonExtent,
                onTap: () => unawaited(
                  _openOptionsSheet(
                    includeSpeedOption: includeSpeedInMore,
                    includeMuteOption: includeMuteInMore,
                  ),
                ),
              ),
            if (chewie.allowFullScreen)
              _ExpressiveSmallIconButton(
                tooltip: isFullScreen ? '退出全屏' : '全屏播放',
                icon: isFullScreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                iconSize: includeInlineCluster ? compactIconSize + 2 : 22,
                touchExtent: buttonExtent,
                onTap: () {
                  chewie.toggleFullScreen();
                  restartHideTimerIfPlaying();
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _ExpressiveSecondaryCircleButton extends StatelessWidget {
  const _ExpressiveSecondaryCircleButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.touchExtent = 48,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double touchExtent;

  @override
  Widget build(BuildContext context) {
    final visualExtent = (touchExtent - 4).clamp(32.0, 44.0);
    return Tooltip(
      message: tooltip,
      child: SizedBox.square(
        dimension: touchExtent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.pressed)) {
                return Colors.white.withValues(alpha: 0.16);
              }
              if (states.contains(WidgetState.hovered)) {
                return Colors.white.withValues(alpha: 0.08);
              }
              return null;
            }),
            onTap: onTap,
            child: Center(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0x7A141418),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: visualExtent,
                  child: Icon(icon, color: Colors.white, size: 22),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpressiveSmallIconButton extends StatelessWidget {
  const _ExpressiveSmallIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.iconSize = 20,
    this.touchExtent = 40,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double iconSize;
  final double touchExtent;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Dimen.radiusL),
          onTap: onTap,
          child: SizedBox.square(
            dimension: touchExtent,
            child: Center(
              child: Icon(icon, color: Colors.white, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}
