import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoActivityIndicator,
        CupertinoIcons,
        showCupertinoModalPopup;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

const _appleBarBg = Color.fromRGBO(28, 28, 32, 0.78);
const _appleBarBorder = Color.fromRGBO(255, 255, 255, 0.14);

/// Apple (iOS / AVPlayer) 风格的双行视频控制栏：
/// - 顶部：全屏、静音与更多选项胶囊；
/// - 底部双行磨砂胶囊：
///   - 第一行：操作栏（快退 10 秒 / 播放暂停重播 / 快进 10 秒 / 倍速）；
///   - 第二行：独立进度条与当前时间 / 总时长，避免窄屏或竖屏视频挤压进度条。
class AppleVideoControls extends StatefulWidget {
  const AppleVideoControls({super.key});

  @override
  State<AppleVideoControls> createState() => _AppleVideoControlsState();
}

class _AppleVideoControlsState extends State<AppleVideoControls> {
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
    final duration = _chewie.hideControlsTimer;
    _hideTimer = Timer(duration, () {
      if (!mounted || _dragging) return;
      if (!_latestValue.isPlaying) return;
      setState(() {
        _hideControls = true;
      });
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
    final cancelText = _chewie.optionsTranslation?.cancelButtonText ?? '取消';
    final titleText =
        _chewie.optionsTranslation?.playbackSpeedButtonText ?? '倍速播放';

    final selected = await showCupertinoModalPopup<double>(
      context: context,
      useRootNavigator: _chewie.useRootNavigator,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(titleText),
        actions: [
          for (final speed in speeds)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheetContext).pop(speed),
              child: Text(
                '${_formatSpeed(speed)}${(speed - current).abs() < 0.01 ? ' ✓' : ''}',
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
    if (mounted && _latestValue.isPlaying) {
      _restartHideTimer();
    }
  }

  Future<void> _openOptionsSheet() async {
    final extra = _chewie.additionalOptions?.call(context) ?? const [];
    if (extra.isEmpty) return;
    _hideTimer?.cancel();
    final cancelText = _chewie.optionsTranslation?.cancelButtonText ?? '取消';

    await showCupertinoModalPopup<void>(
      context: context,
      useRootNavigator: _chewie.useRootNavigator,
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
              CupertinoIcons.exclamationmark_triangle,
              color: Colors.white,
              size: 36,
            ),
          );
    }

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
              const Center(
                child: CupertinoActivityIndicator(
                  radius: 14,
                  color: Colors.white,
                ),
              ),
            AnimatedOpacity(
              opacity: _hideControls ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: _hideControls,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    10,
                    isFullScreen ? 12 : 8,
                    10,
                    isFullScreen ? 18 : 8,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildTopBar(
                        isFullScreen: isFullScreen,
                        hasMoreOptions: extraOptions.isNotEmpty,
                      ),
                      _buildBottomDualRowBar(
                        displayedPosition: displayedPosition,
                        totalDuration: duration,
                        progressFraction: progressFraction,
                        bufferedFraction: bufferedFraction,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar({
    required bool isFullScreen,
    required bool hasMoreOptions,
  }) {
    final isMuted = _latestValue.volume <= 0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (_chewie.allowFullScreen)
          _AppleCapsule(
            child: _AppleIconButton(
              tooltip: isFullScreen ? '退出全屏' : '全屏播放',
              icon: isFullScreen
                  ? CupertinoIcons.arrow_down_right_arrow_up_left
                  : CupertinoIcons.arrow_up_left_arrow_down_right,
              size: 16,
              onTap: () {
                _chewie.toggleFullScreen();
                if (mounted && _latestValue.isPlaying) {
                  _restartHideTimer();
                }
              },
            ),
          )
        else
          const SizedBox.shrink(),
        _AppleCapsule(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_chewie.allowMuting)
                _AppleIconButton(
                  tooltip: isMuted ? '取消静音' : '静音',
                  icon: isMuted
                      ? CupertinoIcons.volume_off
                      : CupertinoIcons.volume_up,
                  size: 17,
                  onTap: () => unawaited(_toggleMute()),
                ),
              if (hasMoreOptions)
                _AppleIconButton(
                  tooltip: '更多操作',
                  icon: CupertinoIcons.ellipsis,
                  size: 17,
                  onTap: () => unawaited(_openOptionsSheet()),
                ),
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
    final playIcon = _latestValue.isPlaying
        ? CupertinoIcons.pause_fill
        : (_isCompleted
              ? CupertinoIcons.arrow_counterclockwise
              : CupertinoIcons.play_fill);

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
                  onTap: () => unawaited(_seekBy(const Duration(seconds: -10))),
                ),
                const SizedBox(width: 2),
                _AppleIconButton(
                  key: const Key('apple_video_play_pause_button'),
                  tooltip: _latestValue.isPlaying ? '暂停' : '播放',
                  icon: playIcon,
                  size: 20,
                  onTap: () => unawaited(_togglePlayPause()),
                ),
                const SizedBox(width: 2),
                _AppleIconButton(
                  tooltip: '快进 10 秒',
                  icon: CupertinoIcons.goforward_10,
                  size: 18,
                  onTap: () => unawaited(_seekBy(const Duration(seconds: 10))),
                ),
                const Spacer(),
                if (_chewie.allowPlaybackSpeedChanging)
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
                        _formatSpeed(_latestValue.playbackSpeed),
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
                  _formatDuration(displayedPosition),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _AppleProgressScrubber(
                    progress: progressFraction,
                    buffered: bufferedFraction,
                    dragging: _dragging,
                    enabled:
                        _chewie.draggableProgressBar &&
                        totalDuration > Duration.zero,
                    onTapSeek: (f) => unawaited(_onSeekTap(f)),
                    onDragStart: _onSeekDragStart,
                    onDragUpdate: _onSeekDragUpdate,
                    onDragEnd: () => unawaited(_onSeekDragEnd()),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatDuration(totalDuration),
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

class _AppleProgressScrubber extends StatelessWidget {
  const _AppleProgressScrubber({
    required this.progress,
    required this.buffered,
    required this.dragging,
    required this.enabled,
    required this.onTapSeek,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final double progress;
  final double buffered;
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

        final barHeight = dragging ? 6.0 : 4.0;
        final thumbRadius = dragging ? 6.5 : 5.0;
        final clampedProgress = progress.clamp(0.0, 1.0);
        final clampedBuffered = buffered.clamp(0.0, 1.0);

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
            height: 24,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: trackWidth,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(barHeight / 2),
                  ),
                ),
                Container(
                  width: trackWidth * clampedBuffered,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.44),
                    borderRadius: BorderRadius.circular(barHeight / 2),
                  ),
                ),
                Container(
                  width: trackWidth * clampedProgress,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(barHeight / 2),
                  ),
                ),
                Positioned(
                  left: (trackWidth * clampedProgress - thumbRadius).clamp(
                    0.0,
                    (trackWidth - thumbRadius * 2).clamp(0.0, trackWidth),
                  ),
                  child: Container(
                    width: thumbRadius * 2,
                    height: thumbRadius * 2,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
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
