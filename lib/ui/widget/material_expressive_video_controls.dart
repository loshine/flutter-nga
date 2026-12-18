import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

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
    extends State<MaterialExpressiveVideoControls> {
  ChewieController? _chewieController;
  VideoPlayerController? _controller;
  VideoPlayerValue _latestValue = const VideoPlayerValue.uninitialized();

  bool _hideControls = false;
  bool _dragging = false;
  double? _dragFraction;
  bool _wasPlayingBeforeDrag = false;
  double _lastNonZeroVolume = 1.0;
  Timer? _hideTimer;

  ChewieController get _chewie => _chewieController!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextChewie = ChewieController.of(context);
    if (!identical(nextChewie, _chewieController)) {
      _detachController();
      _chewieController = nextChewie;
      _attachController(nextChewie);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _detachController();
    super.dispose();
  }

  void _attachController(ChewieController chewie) {
    final video = chewie.videoPlayerController;
    _controller = video;
    _latestValue = video.value;
    if (_latestValue.volume > 0) {
      _lastNonZeroVolume = _latestValue.volume;
    }
    video.addListener(_onVideoUpdate);
    _hideControls = !chewie.showControlsOnInitialize;
    if (!_hideControls && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  void _detachController() {
    _controller?.removeListener(_onVideoUpdate);
    _controller = null;
  }

  void _onVideoUpdate() {
    if (!mounted) return;
    final video = _controller;
    if (video == null) return;
    final next = video.value;
    if (next.volume > 0) {
      _lastNonZeroVolume = next.volume;
    }
    final wasPlaying = _latestValue.isPlaying;
    setState(() {
      _latestValue = next;
      if (!next.isPlaying && !_dragging) {
        _hideControls = false;
      }
    });
    if (!next.isPlaying) {
      _hideTimer?.cancel();
    } else if (!wasPlaying && !_hideControls && !_dragging) {
      _restartHideTimer();
    }
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_chewie.hideControlsTimer, () {
      if (!mounted || _dragging) return;
      if (!_latestValue.isPlaying) return;
      setState(() => _hideControls = true);
    });
  }

  void _toggleControlsVisibility() {
    if (_hideControls) {
      setState(() => _hideControls = false);
      if (_latestValue.isPlaying) {
        _restartHideTimer();
      }
    } else if (_latestValue.isPlaying) {
      _hideTimer?.cancel();
      setState(() => _hideControls = true);
    }
  }

  bool get _isCompleted {
    final duration = _latestValue.duration;
    if (duration <= Duration.zero) return false;
    return _latestValue.position >=
        duration - const Duration(milliseconds: 120);
  }

  Future<void> _togglePlayPause() async {
    final video = _controller;
    if (video == null) return;
    _hideTimer?.cancel();
    if (_latestValue.isPlaying) {
      await video.pause();
      if (mounted) {
        setState(() => _hideControls = false);
      }
    } else {
      if (_isCompleted) {
        await video.seekTo(Duration.zero);
      }
      await video.play();
      if (mounted) {
        setState(() => _hideControls = false);
        _restartHideTimer();
      }
    }
  }

  Future<void> _seekBy(Duration delta) async {
    final video = _controller;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    final targetMs = (_latestValue.position + delta).inMilliseconds.clamp(
      0,
      _latestValue.duration.inMilliseconds,
    );
    await video.seekTo(Duration(milliseconds: targetMs));
    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  Future<void> _toggleMute() async {
    final video = _controller;
    if (video == null) return;
    if (_latestValue.volume > 0) {
      _lastNonZeroVolume = _latestValue.volume;
      await video.setVolume(0.0);
    } else {
      await video.setVolume(_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 1.0);
    }
    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  Future<void> _openSpeedSheet() async {
    final video = _controller;
    if (video == null) return;
    _hideTimer?.cancel();
    final speeds = _chewie.playbackSpeeds;
    final current = _latestValue.playbackSpeed;
    final titleText =
        _chewie.optionsTranslation?.playbackSpeedButtonText ?? '倍速播放';

    final selected = await showModalBottomSheet<double>(
      context: context,
      useRootNavigator: _chewie.useRootNavigator,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colorScheme = theme.colorScheme;
        return SafeArea(
          top: false,
          child: Padding(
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
                        label: Text(_formatSpeed(speed)),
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
    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  Future<void> _openOptionsSheet() async {
    final extra = _chewie.additionalOptions?.call(context) ?? const [];
    if (extra.isEmpty) return;
    _hideTimer?.cancel();

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: _chewie.useRootNavigator,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in extra)
                  ListTile(
                    leading: Icon(
                      item.iconData,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    title: Text(item.title),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    onTap: () => item.onTap(sheetContext),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  void _onSeekDragStart(double fraction) {
    final video = _controller;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    _hideTimer?.cancel();
    _wasPlayingBeforeDrag = _latestValue.isPlaying;
    if (_wasPlayingBeforeDrag) {
      unawaited(video.pause());
    }
    setState(() {
      _dragging = true;
      _dragFraction = fraction.clamp(0.0, 1.0);
    });
  }

  void _onSeekDragUpdate(double fraction) {
    if (!_dragging) return;
    setState(() {
      _dragFraction = fraction.clamp(0.0, 1.0);
    });
  }

  Future<void> _onSeekDragEnd() async {
    final video = _controller;
    final fraction = _dragFraction;
    final shouldResume = _wasPlayingBeforeDrag;
    setState(() {
      _dragging = false;
      _dragFraction = null;
      _wasPlayingBeforeDrag = false;
    });
    if (video == null ||
        fraction == null ||
        _latestValue.duration <= Duration.zero) {
      return;
    }
    final targetMs = (_latestValue.duration.inMilliseconds * fraction).round();
    await video.seekTo(Duration(milliseconds: targetMs));
    if (shouldResume && mounted) {
      await video.play();
      if (mounted) _restartHideTimer();
    }
  }

  Future<void> _onSeekTap(double fraction) async {
    final video = _controller;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final targetMs = (_latestValue.duration.inMilliseconds * clamped).round();
    await video.seekTo(Duration(milliseconds: targetMs));
    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  static String _formatSpeed(double speed) {
    if (speed == speed.roundToDouble()) return '${speed.toInt()}x';
    return '${speed}x';
  }

  static String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    if (_latestValue.hasError) {
      return _chewie.errorBuilder?.call(
            context,
            _latestValue.errorDescription ?? '视频播放失败',
          ) ??
          const Center(
            child: Icon(
              Icons.error_outline_rounded,
              color: Colors.white,
              size: 36,
            ),
          );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final isFullScreen = _chewie.isFullScreen;
    final extraOptions = _chewie.additionalOptions?.call(context) ?? const [];
    final duration = _latestValue.duration;
    final displayedPosition = _dragFraction != null && duration > Duration.zero
        ? Duration(
            milliseconds: (duration.inMilliseconds * _dragFraction!).round(),
          )
        : _latestValue.position;
    final progressFraction = duration > Duration.zero
        ? (_dragFraction ??
              (displayedPosition.inMilliseconds / duration.inMilliseconds)
                  .clamp(0.0, 1.0))
        : 0.0;
    var bufferedFraction = 0.0;
    if (duration > Duration.zero && _latestValue.buffered.isNotEmpty) {
      final endMs = _latestValue.buffered.last.end.inMilliseconds;
      bufferedFraction = (endMs / duration.inMilliseconds).clamp(0.0, 1.0);
    }

    return MouseRegion(
      onHover: (_) {
        if (_hideControls) {
          setState(() => _hideControls = false);
        }
        if (_latestValue.isPlaying) {
          _restartHideTimer();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleControlsVisibility,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_latestValue.isBuffering && !_dragging)
              Center(
                child: SizedBox.square(
                  dimension: 34,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: colorScheme.primaryContainer,
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: _hideControls ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: IgnorePointer(
                ignoring: _hideControls,
                child: Stack(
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
                              colors: [Color(0x9E000000), Colors.transparent],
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
                              colors: [Color(0xC2000000), Colors.transparent],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 居中 Expressive 主操作组
                    Center(child: _buildCenterExpressiveActions(colorScheme)),
                    // 顶部右上浮岛
                    Positioned(
                      top: isFullScreen ? 12 : 8,
                      right: 10,
                      child: _buildTopFloatingCluster(
                        colorScheme: colorScheme,
                        hasMoreOptions: extraOptions.isNotEmpty,
                      ),
                    ),
                    // 底部进度条 + 时间/全屏栏
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: isFullScreen ? 14 : 6,
                      child: _buildBottomExpressiveBar(
                        colorScheme: colorScheme,
                        isFullScreen: isFullScreen,
                        displayedPosition: displayedPosition,
                        totalDuration: duration,
                        progressFraction: progressFraction,
                        bufferedFraction: bufferedFraction,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterExpressiveActions(ColorScheme colorScheme) {
    final isPlaying = _latestValue.isPlaying;
    final playIcon = isPlaying
        ? Icons.pause_rounded
        : (_isCompleted ? Icons.replay_rounded : Icons.play_arrow_rounded);

    return Row(
      key: const Key('m3_video_controls_center_actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _ExpressiveSecondaryCircleButton(
          tooltip: '快退 10 秒',
          icon: Icons.replay_10_rounded,
          onTap: () => unawaited(_seekBy(const Duration(seconds: -10))),
        ),
        const SizedBox(width: 18),
        Tooltip(
          message: isPlaying ? '暂停' : (_isCompleted ? '重播' : '播放'),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('m3_video_play_pause_button'),
              borderRadius: BorderRadius.circular(isPlaying ? 16 : 28),
              onTap: () => unawaited(_togglePlayPause()),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(isPlaying ? 16 : 28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(
                  playIcon,
                  color: colorScheme.onPrimaryContainer,
                  size: 32,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 18),
        _ExpressiveSecondaryCircleButton(
          tooltip: '快进 10 秒',
          icon: Icons.forward_10_rounded,
          onTap: () => unawaited(_seekBy(const Duration(seconds: 10))),
        ),
      ],
    );
  }

  Widget _buildTopFloatingCluster({
    required ColorScheme colorScheme,
    required bool hasMoreOptions,
  }) {
    final isMuted = _latestValue.volume <= 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x88141418),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_chewie.allowPlaybackSpeedChanging)
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => unawaited(_openSpeedSheet()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    child: Text(
                      _formatSpeed(_latestValue.playbackSpeed),
                      style: TextStyle(
                        color: (_latestValue.playbackSpeed - 1.0).abs() > 0.01
                            ? colorScheme.primaryContainer
                            : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            if (_chewie.allowMuting)
              _ExpressiveSmallIconButton(
                tooltip: isMuted ? '取消静音' : '静音',
                icon: isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                onTap: () => unawaited(_toggleMute()),
              ),
            if (hasMoreOptions)
              _ExpressiveSmallIconButton(
                tooltip: '更多操作',
                icon: Icons.more_vert_rounded,
                onTap: () => unawaited(_openOptionsSheet()),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomExpressiveBar({
    required ColorScheme colorScheme,
    required bool isFullScreen,
    required Duration displayedPosition,
    required Duration totalDuration,
    required double progressFraction,
    required double bufferedFraction,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ExpressiveProgressSlider(
          key: const Key('m3_video_controls_progress_slider'),
          progress: progressFraction,
          buffered: bufferedFraction,
          activeColor:
              Color.lerp(
                colorScheme.primary,
                colorScheme.primaryContainer,
                0.35,
              ) ??
              colorScheme.primary,
          thumbColor: colorScheme.primaryContainer,
          dragging: _dragging,
          enabled:
              _chewie.draggableProgressBar && totalDuration > Duration.zero,
          onTapSeek: (f) => unawaited(_onSeekTap(f)),
          onDragStart: _onSeekDragStart,
          onDragUpdate: _onSeekDragUpdate,
          onDragEnd: () => unawaited(_onSeekDragEnd()),
        ),
        Row(
          key: const Key('m3_video_controls_meta_row'),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0x66141418),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _formatDuration(displayedPosition),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(
                      text: ' / ${_formatDuration(totalDuration)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const Spacer(),
            if (_chewie.allowFullScreen)
              _ExpressiveSmallIconButton(
                tooltip: isFullScreen ? '退出全屏' : '全屏播放',
                icon: isFullScreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                iconSize: 22,
                onTap: () {
                  _chewie.toggleFullScreen();
                  if (mounted && _latestValue.isPlaying) {
                    _restartHideTimer();
                  }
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
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: Color(0x7A141418),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 22),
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
    this.iconSize = 19,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 32,
            child: Center(
              child: Icon(icon, color: Colors.white, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

/// M3 Expressive 标志性竖胶囊滑块进度条：
/// 轨道高对比圆润，滑块为竖向圆角胶囊，拖动时高度自然放大。
class _ExpressiveProgressSlider extends StatelessWidget {
  const _ExpressiveProgressSlider({
    super.key,
    required this.progress,
    required this.buffered,
    required this.activeColor,
    required this.thumbColor,
    required this.dragging,
    required this.enabled,
    required this.onTapSeek,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final double progress;
  final double buffered;
  final Color activeColor;
  final Color thumbColor;
  final bool dragging;
  final bool enabled;
  final ValueChanged<double> onTapSeek;
  final ValueChanged<double> onDragStart;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = constraints.maxWidth > 0
            ? constraints.maxWidth
            : 1.0;
        double fractionFor(double dx) => (dx / trackWidth).clamp(0.0, 1.0);

        final trackHeight = dragging ? 7.0 : 5.0;
        const thumbWidth = 4.0;
        const thumbGap = 4.0;
        final thumbHeight = dragging ? 22.0 : 18.0;
        final clampedProgress = progress.clamp(0.0, 1.0);
        final clampedBuffered = buffered.clamp(0.0, 1.0);
        final maxThumbLeft = (trackWidth - thumbWidth).clamp(0.0, trackWidth);
        final thumbLeft = (trackWidth * clampedProgress - thumbWidth / 2).clamp(
          0.0,
          maxThumbLeft,
        );
        final thumbRight = thumbLeft + thumbWidth;

        // 左侧已播轨道：严格止于刻度左侧间隙之前，避免与底轨叠色。
        final activeWidth = (thumbLeft - thumbGap).clamp(0.0, trackWidth);
        // 右侧未播与缓冲轨道：严格从刻度右侧间隙之后开始绘制，不穿过刻度下方。
        final inactiveLeft = (thumbRight + thumbGap).clamp(0.0, trackWidth);
        final inactiveWidth = (trackWidth - inactiveLeft).clamp(
          0.0,
          trackWidth,
        );
        final bufferedEnd = trackWidth * clampedBuffered;
        final bufferedRightWidth = (bufferedEnd - inactiveLeft).clamp(
          0.0,
          inactiveWidth,
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: enabled
              ? (details) => onTapSeek(fractionFor(details.localPosition.dx))
              : null,
          onHorizontalDragStart: enabled
              ? (details) => onDragStart(fractionFor(details.localPosition.dx))
              : null,
          onHorizontalDragUpdate: enabled
              ? (details) => onDragUpdate(fractionFor(details.localPosition.dx))
              : null,
          onHorizontalDragEnd: enabled ? (_) => onDragEnd() : null,
          onHorizontalDragCancel: enabled ? onDragEnd : null,
          child: SizedBox(
            height: 28,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                if (activeWidth > 0)
                  Positioned(
                    left: 0,
                    child: Container(
                      width: activeWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: activeColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (inactiveWidth > 0)
                  Positioned(
                    left: inactiveLeft,
                    child: Container(
                      width: inactiveWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (bufferedRightWidth > 0)
                  Positioned(
                    left: inactiveLeft,
                    child: Container(
                      width: bufferedRightWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.44),
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (inactiveWidth >= 10)
                  Positioned(
                    right: 2,
                    child: Container(
                      width: 3,
                      height: 3,
                      decoration: BoxDecoration(
                        color: thumbColor.withValues(alpha: 0.85),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                Positioned(
                  left: thumbLeft,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: thumbWidth,
                    height: thumbHeight,
                    decoration: BoxDecoration(
                      color: thumbColor,
                      borderRadius: BorderRadius.circular(thumbWidth / 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
