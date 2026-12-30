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
  const MaterialExpressiveVideoControls({super.key, this.onEnterPip});

  final Future<void> Function()? onEnterPip;

  @override
  State<MaterialExpressiveVideoControls> createState() =>
      _MaterialExpressiveVideoControlsState();
}

class _MaterialExpressiveVideoControlsState
    extends State<MaterialExpressiveVideoControls>
    with VideoControlsStateMixin<MaterialExpressiveVideoControls> {
  final _speedWidthCache = _TextWidthCache();
  final _timeWidthCache = _TextWidthCache();

  Future<T?> _showControlsSheet<T>({
    required EdgeInsets padding,
    required Widget Function(BuildContext sheetContext, ThemeData theme)
    builder,
  }) {
    return showModalBottomSheet<T>(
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
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: padding,
            child: builder(sheetContext, theme),
          ),
        );
      },
    );
  }

  Future<void> _openSpeedSheet() async {
    final video = videoController;
    if (video == null) return;
    cancelHideTimer();
    final speeds = chewie.playbackSpeeds;
    final current = latestValue.playbackSpeed;
    final titleText =
        chewie.optionsTranslation?.playbackSpeedButtonText ?? '倍速播放';

    final selected = await _showControlsSheet<double>(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      builder: (sheetContext, theme) {
        final colorScheme = theme.colorScheme;
        return Column(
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
                  Builder(
                    builder: (_) {
                      final isSelected = (speed - current).abs() < 0.01;
                      return ChoiceChip(
                        label: Text(formatPlaybackSpeed(speed)),
                        selected: isSelected,
                        selectedColor: colorScheme.primaryContainer,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: isSelected
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.onSurface,
                        ),
                        shape: const StadiumBorder(),
                        onSelected: (_) =>
                            Navigator.of(sheetContext).pop(speed),
                      );
                    },
                  ),
              ],
            ),
          ],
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
    final showPip = widget.onEnterPip != null;
    if (extra.isEmpty && !showSpeed && !showMute && !showPip) return;
    cancelHideTimer();

    var openSpeedAfterClose = false;
    var toggleMuteAfterClose = false;
    var enterPipAfterClose = false;
    final isMuted = latestValue.volume <= 0;
    await _showControlsSheet<void>(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      builder: (sheetContext, theme) {
        final colorScheme = theme.colorScheme;
        final textTheme = theme.textTheme;
        final tileShape = RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dimen.radiusM),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showMute)
              ListTile(
                leading: Icon(
                  isMuted ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                  color: colorScheme.onSurfaceVariant,
                ),
                title: Text(isMuted ? '取消静音' : '静音'),
                shape: tileShape,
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
                shape: tileShape,
                onTap: () {
                  openSpeedAfterClose = true;
                  Navigator.of(sheetContext).pop();
                },
              ),
            if (showPip)
              ListTile(
                leading: Icon(
                  Icons.picture_in_picture_alt_rounded,
                  color: colorScheme.onSurfaceVariant,
                ),
                title: const Text('小窗播放'),
                shape: tileShape,
                onTap: () {
                  enterPipAfterClose = true;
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
                shape: tileShape,
                onTap: () => item.onTap(sheetContext),
              ),
          ],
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
    if (enterPipAfterClose && mounted) {
      await widget.onEnterPip?.call();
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

  @override
  Widget build(BuildContext context) {
    if (latestValue.hasError) {
      return buildControlsErrorFallback(
        context,
        fallbackIcon: Icons.error_outline_rounded,
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final accentOnDark = _accentOnDarkScrim(colorScheme);
    final isFullScreen = chewie.isFullScreen;
    final duration = latestValue.duration;
    final isBuffering = showBuffering;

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
                child: LoadingIndicator(
                  color: accentOnDark,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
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
                    final textScaler = MediaQuery.textScalerOf(context);
                    final textDirection = Directionality.of(context);
                    final labelSmallSize =
                        textTheme.labelSmall?.fontSize ?? 11.0;
                    final speedLabel = formatPlaybackSpeed(
                      latestValue.playbackSpeed,
                    );
                    final positionText = formatMediaDuration(displayedPosition);
                    final durationText = formatMediaDuration(duration);
                    final fullTimeText = '$positionText / $durationText';

                    final layout = _VideoControlsLayout.resolve(
                      availableWidth: constraints.maxWidth,
                      availableHeight: constraints.maxHeight,
                      isFullScreen: isFullScreen,
                      allowPlaybackSpeedChanging:
                          chewie.allowPlaybackSpeedChanging,
                      allowMuting: chewie.allowMuting,
                      allowFullScreen: chewie.allowFullScreen,
                      hasMoreOptions: hasMoreOptions,
                      labelSmallSize: labelSmallSize,
                      textScaler: textScaler,
                      fullTimeLength: fullTimeText.length,
                      measureSpeedWidth: () => _speedWidthCache.measure(
                        speedLabel,
                        style: textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        textScaler: textScaler,
                        textDirection: textDirection,
                      ),
                      measureFullTimeWidth: () => _timeWidthCache.measure(
                        fullTimeText,
                        style: textTheme.labelSmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        textScaler: textScaler,
                        textDirection: textDirection,
                      ),
                    );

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
                              if (layout.showTopCluster)
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    8,
                                    layout.topInset,
                                    8,
                                    0,
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      if (widget.onEnterPip != null)
                                        _buildTopPipCapsule(
                                          buttonExtent: layout.buttonExtent,
                                        )
                                      else
                                        const SizedBox.shrink(),
                                      _buildTopFloatingCluster(
                                        layout: layout,
                                        accentOnDark: accentOnDark,
                                        textTheme: textTheme,
                                        speedLabel: speedLabel,
                                      ),
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: layout.isMinimalHeight
                                        ? _buildMinimalExpressiveActions(
                                            colorScheme,
                                            layout: layout,
                                            isBuffering: isBuffering,
                                          )
                                        : _buildCenterExpressiveActions(
                                            colorScheme,
                                            isBuffering: isBuffering,
                                            playButtonSize:
                                                layout.playButtonSize,
                                            secondaryButtonExtent:
                                                layout.secondaryButtonExtent,
                                            actionGap: layout.isCompactHeight
                                                ? 12.0
                                                : 18.0,
                                          ),
                                  ),
                                ),
                              ),
                              if (layout.showSlider || !layout.isMinimalHeight)
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    layout.isMinimalHeight
                                        ? 12
                                        : layout.bottomHorizontalPadding,
                                    0,
                                    layout.isMinimalHeight
                                        ? 12
                                        : layout.bottomHorizontalPadding,
                                    layout.bottomInset,
                                  ),
                                  child: _buildBottomExpressiveBar(
                                    layout: layout,
                                    accentOnDark: accentOnDark,
                                    textTheme: textTheme,
                                    speedLabel: speedLabel,
                                    positionText: positionText,
                                    durationText: durationText,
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
    final colors = resolveMaterialVideoButtonColors(
      colorScheme,
      backgroundAlpha: 0.96,
    );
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
      backgroundColor: colors.background,
      foregroundColor: colors.foreground,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.28),
          blurRadius: 12,
          offset: const Offset(0, 3),
        ),
      ],
      onTap: () => unawaited(togglePlayPause()),
      child: isBuffering
          ? LoadingIndicator(
              color: colors.foreground,
              constraints: BoxConstraints.tightFor(
                width: playButtonSize >= 44 ? 28 : 22,
                height: playButtonSize >= 44 ? 28 : 22,
              ),
            )
          : Icon(playIcon, color: colors.foreground, size: playIconSize),
    );
  }

  Widget _buildSpeedButton({
    required String label,
    required Color accentOnDark,
    required TextTheme textTheme,
    required double buttonExtent,
    required double horizontalPadding,
  }) {
    return Tooltip(
      message: '倍速播放',
      child: Material(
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
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Text(
              label,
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
    );
  }

  Widget _buildMuteButton({required double touchExtent, double iconSize = 20}) {
    final isMuted = latestValue.volume <= 0;
    return _ExpressiveSmallIconButton(
      tooltip: isMuted ? '取消静音' : '静音',
      icon: isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      iconSize: iconSize,
      touchExtent: touchExtent,
      onTap: () => unawaited(toggleMute()),
    );
  }

  Widget _buildMoreButton({
    required double touchExtent,
    required bool includeSpeed,
    required bool includeMute,
    double iconSize = 20,
  }) {
    return _ExpressiveSmallIconButton(
      tooltip: '更多操作',
      icon: Icons.more_vert_rounded,
      iconSize: iconSize,
      touchExtent: touchExtent,
      onTap: () => unawaited(
        _openOptionsSheet(
          includeSpeedOption: includeSpeed,
          includeMuteOption: includeMute,
        ),
      ),
    );
  }

  Widget _buildFullScreenButton({
    required double touchExtent,
    required double iconSize,
  }) {
    final isFullScreen = chewie.isFullScreen;
    return _ExpressiveSmallIconButton(
      tooltip: isFullScreen ? '退出全屏' : '全屏播放',
      icon: isFullScreen
          ? Icons.fullscreen_exit_rounded
          : Icons.fullscreen_rounded,
      iconSize: iconSize,
      touchExtent: touchExtent,
      onTap: () {
        chewie.toggleFullScreen();
        restartHideTimerIfPlaying();
      },
    );
  }

  Widget _buildMinimalExpressiveActions(
    ColorScheme colorScheme, {
    required _VideoControlsLayout layout,
    required bool isBuffering,
  }) {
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
          if (layout.showMuteInlineInMinimal ||
              layout.showBottomMore ||
              chewie.allowFullScreen)
            const SizedBox(width: 8),
          if (layout.showMuteInlineInMinimal)
            _buildMuteButton(touchExtent: 36, iconSize: 18),
          if (layout.showBottomMore)
            _buildMoreButton(
              touchExtent: 36,
              iconSize: 18,
              includeSpeed: layout.includeSpeedInBottomMore,
              includeMute: layout.includeMuteInBottomMore,
            ),
          if (chewie.allowFullScreen)
            _buildFullScreenButton(touchExtent: 36, iconSize: 20),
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

  Widget _buildTopPipCapsule({required double buttonExtent}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x88141418),
        borderRadius: BorderRadius.circular(Dimen.radiusLargeIncreased),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: _ExpressiveSmallIconButton(
          key: const Key('m3_video_pip_button'),
          tooltip: '小窗播放',
          icon: Icons.picture_in_picture_alt_rounded,
          iconSize: 20,
          touchExtent: buttonExtent,
          onTap: () {
            cancelHideTimer();
            unawaited(widget.onEnterPip?.call());
          },
        ),
      ),
    );
  }

  Widget _buildTopFloatingCluster({
    required _VideoControlsLayout layout,
    required Color accentOnDark,
    required TextTheme textTheme,
    required String speedLabel,
  }) {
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
            if (layout.showTopSpeedInline)
              _buildSpeedButton(
                label: speedLabel,
                accentOnDark: accentOnDark,
                textTheme: textTheme,
                buttonExtent: layout.buttonExtent,
                horizontalPadding: 8,
              ),
            if (layout.showTopMuteInline)
              _buildMuteButton(touchExtent: layout.buttonExtent),
            if (layout.showTopMore)
              _buildMoreButton(
                touchExtent: layout.buttonExtent,
                includeSpeed: layout.includeSpeedInTopMore,
                includeMute: layout.includeMuteInTopMore,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomExpressiveBar({
    required _VideoControlsLayout layout,
    required Color accentOnDark,
    required TextTheme textTheme,
    required String speedLabel,
    required String positionText,
    required String durationText,
  }) {
    final compactIconSize = layout.buttonExtent < 38 ? 18.0 : 20.0;
    final includeInlineCluster = !layout.showTopCluster;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (layout.showSlider)
          MaterialExpressiveProgressSlider(
            key: const Key('m3_video_controls_progress_slider'),
            progress: progressFraction,
            buffered: bufferedFraction,
            activeColor: accentOnDark,
            inactiveColor: Colors.white.withValues(alpha: 0.24),
            bufferedColor: Colors.white.withValues(alpha: 0.44),
            thumbColor: accentOnDark,
            height: layout.isMinimalHeight ? 18.0 : layout.sliderHeight,
            dragging: dragging,
            enabled:
                chewie.draggableProgressBar &&
                latestValue.duration > Duration.zero,
            onTapSeek: (f) => unawaited(onSeekTap(f)),
            onDragStart: onSeekDragStart,
            onDragUpdate: onSeekDragUpdate,
            onDragEnd: (f) => unawaited(onSeekDragEnd(f)),
          ),
        if (!layout.isMinimalHeight)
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
                            text: positionText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!layout.showCompactPositionOnly)
                            TextSpan(
                              text: ' / $durationText',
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
              if (layout.showSpeedInline)
                _buildSpeedButton(
                  label: speedLabel,
                  accentOnDark: accentOnDark,
                  textTheme: textTheme,
                  buttonExtent: layout.buttonExtent,
                  horizontalPadding: 6,
                ),
              if (layout.showMuteInlineInCompact)
                _buildMuteButton(
                  touchExtent: layout.buttonExtent,
                  iconSize: compactIconSize,
                ),
              if (includeInlineCluster && layout.showBottomMore)
                _buildMoreButton(
                  touchExtent: layout.buttonExtent,
                  iconSize: compactIconSize,
                  includeSpeed: layout.includeSpeedInBottomMore,
                  includeMute: layout.includeMuteInBottomMore,
                ),
              if (chewie.allowFullScreen)
                _buildFullScreenButton(
                  touchExtent: layout.buttonExtent,
                  iconSize: includeInlineCluster ? compactIconSize + 2 : 22,
                ),
            ],
          ),
      ],
    );
  }
}

class _TextWidthCache {
  String? _text;
  TextStyle? _style;
  TextScaler? _textScaler;
  TextDirection? _textDirection;
  double? _width;

  double measure(
    String text, {
    required TextStyle? style,
    required TextScaler textScaler,
    required TextDirection textDirection,
  }) {
    if (_width != null &&
        _text == text &&
        _style == style &&
        _textScaler == textScaler &&
        _textDirection == textDirection) {
      return _width!;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    _text = text;
    _style = style;
    _textScaler = textScaler;
    _textDirection = textDirection;
    _width = width;
    return width;
  }
}

class _VideoControlsLayout {
  const _VideoControlsLayout({
    required this.isCompactHeight,
    required this.isMinimalHeight,
    required this.showTopCluster,
    required this.showSlider,
    required this.topInset,
    required this.bottomInset,
    required this.bottomHorizontalPadding,
    required this.buttonExtent,
    required this.sliderHeight,
    required this.playButtonSize,
    required this.secondaryButtonExtent,
    required this.showTopSpeedInline,
    required this.showTopMuteInline,
    required this.showTopMore,
    required this.includeSpeedInTopMore,
    required this.includeMuteInTopMore,
    required this.showSpeedInline,
    required this.showMuteInlineInCompact,
    required this.showMuteInlineInMinimal,
    required this.showBottomMore,
    required this.includeSpeedInBottomMore,
    required this.includeMuteInBottomMore,
    required this.showCompactPositionOnly,
  });

  final bool isCompactHeight;
  final bool isMinimalHeight;
  final bool showTopCluster;
  final bool showSlider;
  final double topInset;
  final double bottomInset;
  final double bottomHorizontalPadding;
  final double buttonExtent;
  final double sliderHeight;
  final double playButtonSize;
  final double secondaryButtonExtent;
  final bool showTopSpeedInline;
  final bool showTopMuteInline;
  final bool showTopMore;
  final bool includeSpeedInTopMore;
  final bool includeMuteInTopMore;
  final bool showSpeedInline;
  final bool showMuteInlineInCompact;
  final bool showMuteInlineInMinimal;
  final bool showBottomMore;
  final bool includeSpeedInBottomMore;
  final bool includeMuteInBottomMore;
  final bool showCompactPositionOnly;

  static _VideoControlsLayout resolve({
    required double availableWidth,
    required double availableHeight,
    required bool isFullScreen,
    required bool allowPlaybackSpeedChanging,
    required bool allowMuting,
    required bool allowFullScreen,
    required bool hasMoreOptions,
    required double labelSmallSize,
    required TextScaler textScaler,
    required int fullTimeLength,
    required double Function() measureSpeedWidth,
    required double Function() measureFullTimeWidth,
  }) {
    // 仅按当前控件的实际布局高度判定紧凑模式：全屏路由过渡期间共享控制器的
    // isFullScreen 会先翻转为 true，而原内联播放器仍按小尺寸重建。
    final isCompactHeight = availableHeight.isFinite && availableHeight < 192;
    final isUltraCompactHeight = isCompactHeight && availableHeight < 130;
    final useFullScreenMetrics = isFullScreen && !isCompactHeight;
    final topInset = useFullScreenMetrics ? 12.0 : 6.0;
    final bottomInset = useFullScreenMetrics
        ? 12.0
        : (isCompactHeight ? 2.0 : 4.0);
    final buttonExtent = useFullScreenMetrics
        ? 44.0
        : (isUltraCompactHeight ? 32.0 : (isCompactHeight ? 36.0 : 40.0));
    final sliderHeight = isUltraCompactHeight
        ? 22.0
        : (isCompactHeight ? 24.0 : 40.0);
    final playButtonSize = isUltraCompactHeight
        ? 44.0
        : (isCompactHeight ? 48.0 : 56.0);
    final secondaryButtonExtent = isUltraCompactHeight
        ? 40.0
        : (isCompactHeight ? 44.0 : 48.0);
    final scaledTimeHeight = textScaler.scale(labelSmallSize) * 1.45 + 10.0;
    final estimatedMetaRowHeight = math.max(buttonExtent, scaledTimeHeight);
    const minPlayableCenterHeight = 40.0;
    // 超矮视频（如窄容器内 3:1 视频或叠加 2x 大字号）若继续渲染两行底栏会挤占
    // 中央播放钮至不可操作甚至溢出，切换为精简单行控制区以保住 >=40dp 主按钮热区。
    final isMinimalHeight =
        isCompactHeight &&
        (availableHeight -
                (sliderHeight + estimatedMetaRowHeight + bottomInset)) <
            minPlayableCenterHeight;
    final showSlider = !isMinimalHeight || availableHeight >= 64.0;
    final showTopCluster = !isCompactHeight;

    final muteWidth = allowMuting ? buttonExtent : 0.0;
    final baseMoreWidth = hasMoreOptions ? buttonExtent : 0.0;
    final fullScreenWidth = allowFullScreen ? buttonExtent : 0.0;
    final bottomHorizontalPadding = (isCompactHeight && availableWidth < 220)
        ? 8.0
        : 12.0;
    final metaRowWidth = math.max(
      0.0,
      availableWidth - bottomHorizontalPadding * 2,
    );

    final needSpeedWidth =
        allowPlaybackSpeedChanging &&
        (showTopCluster || (!isMinimalHeight && availableWidth >= 280));
    final measuredSpeedWidth = needSpeedWidth ? measureSpeedWidth() : 0.0;

    var showTopSpeedInline = false;
    var includeSpeedInTopMore = false;
    var showTopMuteInline = false;
    var includeMuteInTopMore = false;
    var showTopMore = false;
    if (showTopCluster) {
      final topSpeedButtonWidth =
          math.max(buttonExtent, measuredSpeedWidth + 16.0) + 2.0;
      final topInnerBudget = math.max(0.0, availableWidth - 24.0);
      showTopSpeedInline =
          allowPlaybackSpeedChanging &&
          (topSpeedButtonWidth + muteWidth + baseMoreWidth <= topInnerBudget);
      includeSpeedInTopMore = allowPlaybackSpeedChanging && !showTopSpeedInline;
      final topNeedsMore = hasMoreOptions || includeSpeedInTopMore;
      showTopMuteInline =
          allowMuting &&
          ((showTopSpeedInline ? topSpeedButtonWidth : 0.0) +
                  muteWidth +
                  (topNeedsMore ? buttonExtent : 0.0) <=
              topInnerBudget);
      includeMuteInTopMore = allowMuting && !showTopMuteInline;
      showTopMore = topNeedsMore || includeMuteInTopMore;
    }

    var targetTimeTextWidth = 0.0;
    if (!isMinimalHeight) {
      final measuredFullTimeWidth = measureFullTimeWidth();
      final proportionalFullTimeWidth =
          textScaler.scale(labelSmallSize) * fullTimeLength * 0.54;
      targetTimeTextWidth = math.min(
        measuredFullTimeWidth,
        proportionalFullTimeWidth,
      );
    }
    final targetTimePillWidth = targetTimeTextWidth + 18.0;

    final compactSpeedButtonWidth =
        math.max(buttonExtent, measuredSpeedWidth + 12.0) + 2.0;
    final showSpeedInline =
        !showTopCluster &&
        !isMinimalHeight &&
        availableWidth >= 280 &&
        allowPlaybackSpeedChanging &&
        (targetTimePillWidth +
                4.0 +
                compactSpeedButtonWidth +
                muteWidth +
                baseMoreWidth +
                fullScreenWidth <=
            metaRowWidth);
    final includeSpeedInBottomMore =
        !showTopCluster && !showSpeedInline && allowPlaybackSpeedChanging;
    final compactNeedsMoreBeforeMute =
        hasMoreOptions || includeSpeedInBottomMore;
    final showMuteInlineInCompact =
        !showTopCluster &&
        !isMinimalHeight &&
        allowMuting &&
        (targetTimePillWidth +
                4.0 +
                (showSpeedInline ? compactSpeedButtonWidth : 0.0) +
                muteWidth +
                (compactNeedsMoreBeforeMute ? buttonExtent : 0.0) +
                fullScreenWidth <=
            metaRowWidth);
    final showMuteInlineInMinimal =
        isMinimalHeight && availableWidth >= 200 && allowMuting;
    final showBottomMuteInline = isMinimalHeight
        ? showMuteInlineInMinimal
        : showMuteInlineInCompact;
    final includeMuteInBottomMore =
        !showTopCluster && allowMuting && !showBottomMuteInline;
    final showBottomMore =
        compactNeedsMoreBeforeMute || includeMuteInBottomMore;

    final usedMetaActionWidth =
        (showSpeedInline ? compactSpeedButtonWidth : 0.0) +
        (showMuteInlineInCompact ? buttonExtent : 0.0) +
        (!showTopCluster && showBottomMore ? buttonExtent : 0.0) +
        fullScreenWidth +
        4.0;
    final availableTimeTextWidth = metaRowWidth - usedMetaActionWidth - 18.0;
    final showCompactPositionOnly =
        !isMinimalHeight && availableTimeTextWidth < targetTimeTextWidth;

    return _VideoControlsLayout(
      isCompactHeight: isCompactHeight,
      isMinimalHeight: isMinimalHeight,
      showTopCluster: showTopCluster,
      showSlider: showSlider,
      topInset: topInset,
      bottomInset: bottomInset,
      bottomHorizontalPadding: bottomHorizontalPadding,
      buttonExtent: buttonExtent,
      sliderHeight: sliderHeight,
      playButtonSize: playButtonSize,
      secondaryButtonExtent: secondaryButtonExtent,
      showTopSpeedInline: showTopSpeedInline,
      showTopMuteInline: showTopMuteInline,
      showTopMore: showTopMore,
      includeSpeedInTopMore: includeSpeedInTopMore,
      includeMuteInTopMore: includeMuteInTopMore,
      showSpeedInline: showSpeedInline,
      showMuteInlineInCompact: showMuteInlineInCompact,
      showMuteInlineInMinimal: showMuteInlineInMinimal,
      showBottomMore: showBottomMore,
      includeSpeedInBottomMore: includeSpeedInBottomMore,
      includeMuteInBottomMore: includeMuteInBottomMore,
      showCompactPositionOnly: showCompactPositionOnly,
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
    super.key,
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
