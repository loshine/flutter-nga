import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoActivityIndicator,
        CupertinoIcons,
        showCupertinoModalPopup;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/apple_capsule_progress_slider.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';

const _appleBarBg = Color.fromRGBO(28, 28, 32, 0.78);
const _appleBarBorder = Color.fromRGBO(255, 255, 255, 0.14);

/// Apple (iOS / AVPlayer) 风格的双行视频控制栏：
/// - 顶部：全屏、静音与更多选项胶囊；
/// - 底部双行磨砂胶囊：
///   - 第一行：操作栏（快退 10 秒 / 播放暂停重播 / 快进 10 秒 / 倍速）；
///   - 第二行：独立进度条与当前时间 / 总时长，避免窄屏或竖屏视频挤压进度条。
class AppleVideoControls extends StatefulWidget {
  const AppleVideoControls({super.key, this.onEnterPip});

  final Future<void> Function()? onEnterPip;

  @override
  State<AppleVideoControls> createState() => _AppleVideoControlsState();
}

class _AppleVideoControlsState extends State<AppleVideoControls>
    with VideoControlsStateMixin<AppleVideoControls> {
  Future<void> _openSpeedSheet() async {
    final video = videoController;
    if (video == null) return;
    cancelHideTimer();
    final speeds = chewie.playbackSpeeds;
    final current = latestValue.playbackSpeed;
    final cancelText = chewie.optionsTranslation?.cancelButtonText ?? '取消';
    final titleText =
        chewie.optionsTranslation?.playbackSpeedButtonText ?? '倍速播放';

    final selected = await showCupertinoModalPopup<double>(
      context: context,
      useRootNavigator: chewie.useRootNavigator,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(titleText),
        actions: [
          for (final speed in speeds)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheetContext).pop(speed),
              child: Text(
                '${formatPlaybackSpeed(speed)}${(speed - current).abs() < 0.01 ? ' ✓' : ''}',
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: Text(cancelText),
        ),
      ),
    );
    if (selected != null && mounted) {
      await video.setPlaybackSpeed(selected);
    }
    restartHideTimerIfPlaying();
  }

  Future<void> _openOptionsSheet() async {
    final extra = chewie.additionalOptions?.call(context) ?? const [];
    if (extra.isEmpty) return;
    cancelHideTimer();
    final cancelText = chewie.optionsTranslation?.cancelButtonText ?? '取消';

    await showCupertinoModalPopup<void>(
      context: context,
      useRootNavigator: chewie.useRootNavigator,
      builder: (sheetContext) => CupertinoActionSheet(
        actions: [
          for (final item in extra)
            CupertinoActionSheetAction(
              onPressed: () => item.onTap(sheetContext),
              child: Text(item.title),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: Text(cancelText),
        ),
      ),
    );
    restartHideTimerIfPlaying();
  }

  @override
  Widget build(BuildContext context) {
    if (latestValue.hasError) {
      return buildControlsErrorFallback(
        context,
        fallbackIcon: CupertinoIcons.exclamationmark_triangle,
      );
    }

    final isFullScreen = chewie.isFullScreen;
    final duration = latestValue.duration;

    return MouseRegion(
      onHover: (_) => onControlsHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: toggleControlsVisibility,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (showBuffering)
              const Center(
                child: CupertinoActivityIndicator(
                  radius: 14,
                  color: Colors.white,
                ),
              ),
            AnimatedOpacity(
              opacity: hideControls ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: hideControls,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // 超宽短片和窄栏放不下双行控制条时，在一行内保留播放、静音和全屏。
                    if (constraints.maxHeight < (isFullScreen ? 144 : 130) ||
                        constraints.maxWidth < 220 ||
                        MediaQuery.textScalerOf(context).scale(12) > 17) {
                      return _buildCompactBar();
                    }
                    return Padding(
                      padding: EdgeInsets.fromLTRB(
                        10,
                        isFullScreen ? 12 : 8,
                        10,
                        isFullScreen ? 18 : 8,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _buildTopBar(),
                          _buildBottomDualRowBar(
                            displayedPosition: displayedPosition,
                            totalDuration: duration,
                            progressFraction: progressFraction,
                            bufferedFraction: bufferedFraction,
                          ),
                        ],
                      ),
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

  Widget _buildPlayButton() {
    final playIcon = latestValue.isPlaying
        ? CupertinoIcons.pause_fill
        : (isCompleted
              ? CupertinoIcons.arrow_counterclockwise
              : CupertinoIcons.play_fill);

    return _AppleIconButton(
      key: const Key('apple_video_play_pause_button'),
      tooltip: latestValue.isPlaying ? '暂停' : (isCompleted ? '重播' : '播放'),
      icon: playIcon,
      size: 20,
      onTap: () => unawaited(togglePlayPause()),
    );
  }

  Widget _buildMuteButton() {
    final isMuted = latestValue.volume <= 0;
    return _AppleIconButton(
      tooltip: isMuted ? '取消静音' : '静音',
      icon: isMuted ? CupertinoIcons.volume_off : CupertinoIcons.volume_up,
      size: 17,
      onTap: () => unawaited(toggleMute()),
    );
  }

  Widget _buildFullScreenButton() {
    final isFullScreen = chewie.isFullScreen;
    return _AppleIconButton(
      tooltip: isFullScreen ? '退出全屏' : '全屏播放',
      icon: isFullScreen
          ? CupertinoIcons.arrow_down_right_arrow_up_left
          : CupertinoIcons.arrow_up_left_arrow_down_right,
      size: 16,
      onTap: () {
        chewie.toggleFullScreen();
        restartHideTimerIfPlaying();
      },
    );
  }

  Widget _buildPipButton() => _AppleIconButton(
    key: const Key('apple_video_pip_button'),
    tooltip: '小窗播放',
    icon: CupertinoIcons.rectangle_on_rectangle,
    size: 16,
    onTap: () {
      cancelHideTimer();
      unawaited(widget.onEnterPip?.call());
    },
  );

  Widget _buildMoreButton() => _AppleIconButton(
    tooltip: '更多操作',
    icon: CupertinoIcons.ellipsis,
    size: 17,
    onTap: () => unawaited(_openOptionsSheet()),
  );

  Widget _buildCompactBar() {
    return Center(
      child: _AppleCapsule(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPlayButton(),
            if (chewie.allowMuting) _buildMuteButton(),
            if (widget.onEnterPip != null) _buildPipButton(),
            if (chewie.allowFullScreen) _buildFullScreenButton(),
            if (hasMoreOptions) _buildMoreButton(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final hasLeading = chewie.allowFullScreen || widget.onEnterPip != null;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (hasLeading)
          _AppleCapsule(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chewie.allowFullScreen) _buildFullScreenButton(),
                if (widget.onEnterPip != null) _buildPipButton(),
              ],
            ),
          )
        else
          const SizedBox.shrink(),
        _AppleCapsule(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chewie.allowMuting) _buildMuteButton(),
              if (hasMoreOptions) _buildMoreButton(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBottomDualRowBar({
    required Duration displayedPosition,
    required Duration totalDuration,
    required double progressFraction,
    required double bufferedFraction,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _appleBarBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _appleBarBorder, width: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 第一行：操作栏（快退 / 播放暂停 / 快进 / 倍速）
            Row(
              key: const Key('apple_video_controls_action_row'),
              children: [
                _AppleIconButton(
                  tooltip: '快退 10 秒',
                  icon: CupertinoIcons.gobackward_10,
                  size: 18,
                  onTap: () => unawaited(seekBy(const Duration(seconds: -10))),
                ),
                const SizedBox(width: 2),
                _buildPlayButton(),
                const SizedBox(width: 2),
                _AppleIconButton(
                  tooltip: '快进 10 秒',
                  icon: CupertinoIcons.goforward_10,
                  size: 18,
                  onTap: () => unawaited(seekBy(const Duration(seconds: 10))),
                ),
                const Spacer(),
                if (chewie.allowPlaybackSpeedChanging)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(_openSpeedSheet()),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        formatPlaybackSpeed(latestValue.playbackSpeed),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            // 第二行：独立的当前时间 + 进度条 + 总时长
            Row(
              key: const Key('apple_video_controls_progress_row'),
              children: [
                Text(
                  formatMediaDuration(displayedPosition),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppleCapsuleProgressSlider(
                    key: const Key('apple_video_controls_progress_slider'),
                    progress: progressFraction,
                    buffered: bufferedFraction,
                    dragging: dragging,
                    activeColor: Colors.white.withValues(alpha: 0.84),
                    draggingActiveColor: Colors.white,
                    trackColor: Colors.white.withValues(alpha: 0.22),
                    bufferedColor: Colors.white.withValues(alpha: 0.40),
                    enabled:
                        chewie.draggableProgressBar &&
                        totalDuration > Duration.zero,
                    onTapSeek: (f) => unawaited(onSeekTap(f)),
                    onDragStart: onSeekDragStart,
                    onDragUpdate: onSeekDragUpdate,
                    onDragEnd: (f) => unawaited(onSeekDragEnd(f)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatMediaDuration(totalDuration),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppleCapsule extends StatelessWidget {
  const _AppleCapsule({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _appleBarBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _appleBarBorder, width: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: child,
      ),
    );
  }
}

class _AppleIconButton extends StatelessWidget {
  const _AppleIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.size,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 30,
          child: Center(
            child: Icon(icon, color: Colors.white, size: size),
          ),
        ),
      ),
    );
  }
}
