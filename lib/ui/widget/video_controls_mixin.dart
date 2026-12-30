import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:flutter_nga/ui/widget/nga_video_controller.dart';

/// 格式化音视频时长（不足 1 小时为 `MM:SS`，满 1 小时为 `H:MM:SS`）。
String formatMediaDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:$mm:$ss';
  return '$mm:$ss';
}

/// 格式化倍速文本（整数倍速省略小数点，如 `1x`、`1.5x`）。
String formatPlaybackSpeed(double speed) {
  if (speed == speed.roundToDouble()) return '${speed.toInt()}x';
  return '${speed}x';
}

/// 安全获取最近的 [ProviderContainer]，未包裹 [ProviderScope] 时返回 null。
ProviderContainer? maybeProviderContainerOf(BuildContext context) {
  try {
    return ProviderScope.containerOf(context, listen: false);
  } on StateError {
    return null;
  }
}

/// 根据当前播放位置从离散缓冲区间列表计算当前所在（或最近前向）连续缓冲段的末尾比例。
@visibleForTesting
double computeBufferedFraction({
  required Duration position,
  required Duration duration,
  required List<DurationRange> buffered,
}) {
  if (duration <= Duration.zero || buffered.isEmpty) return 0.0;
  final durationMs = duration.inMilliseconds;
  final clampedPosMs = position.inMilliseconds.clamp(0, durationMs);

  final sorted = <({int startMs, int endMs})>[];
  for (final range in buffered) {
    final startMs = range.start.inMilliseconds;
    final endMs = range.end.inMilliseconds;
    if (startMs < 0 || endMs < startMs) continue;
    sorted.add((startMs: startMs, endMs: endMs));
  }
  if (sorted.isEmpty) return 0.0;
  sorted.sort((a, b) {
    final cmp = a.startMs.compareTo(b.startMs);
    return cmp != 0 ? cmp : a.endMs.compareTo(b.endMs);
  });

  // 合并重叠或首尾相连的连续缓冲段，再定位包含当前位置或最近前向段的末尾。
  final merged = <({int startMs, int endMs})>[sorted.first];
  for (var i = 1; i < sorted.length; i++) {
    final next = sorted[i];
    final last = merged.last;
    if (next.startMs <= last.endMs) {
      if (next.endMs > last.endMs) {
        merged[merged.length - 1] = (startMs: last.startMs, endMs: next.endMs);
      }
    } else {
      merged.add(next);
    }
  }

  for (final segment in merged) {
    if (segment.startMs <= clampedPosMs && clampedPosMs <= segment.endMs) {
      return (segment.endMs / durationMs).clamp(0.0, 1.0);
    }
    if (segment.startMs > clampedPosMs) {
      return (segment.endMs / durationMs).clamp(0.0, 1.0);
    }
  }
  return 0.0;
}

/// 视频深色遮罩上的 Material 中心操作按钮配色：
/// 亮色主题取 `primaryContainer`（tone 90），暗色主题取 `primary`（tone 80），
/// 保证在深色视频底图上均有清晰的高亮底色与深色图标对比度。
({Color background, Color foreground}) resolveMaterialVideoButtonColors(
  ColorScheme colorScheme, {
  double backgroundAlpha = 0.92,
}) {
  final isDark = colorScheme.brightness == Brightness.dark;
  return (
    background: (isDark ? colorScheme.primary : colorScheme.primaryContainer)
        .withValues(alpha: backgroundAlpha),
    foreground: isDark ? colorScheme.onPrimary : colorScheme.onPrimaryContainer,
  );
}

/// Apple / Material 双风格自定义 Chewie 控制栏共用的状态机 Mixin：
/// 统一托管控制器绑定、自动隐藏计时、播放/暂停/快进退/静音/拖拽寻址、
/// 隐藏态跳过无效重建以及桌面端 hover 计时节流。
mixin VideoControlsStateMixin<T extends StatefulWidget> on State<T> {
  static const _hoverThrottleDuration = Duration(milliseconds: 250);

  ChewieController? _chewieController;
  NgaVideoController? _videoController;
  VideoPlayerValue _latestValue = const VideoPlayerValue.uninitialized();

  bool _hideControls = false;
  bool _dragging = false;
  double? _dragFraction;
  int? _resumeAfterDragEpoch;
  double _lastNonZeroVolume = 1.0;
  bool _hasMoreOptions = false;
  Timer? _hideTimer;
  DateTime? _lastHoverTimerRestartAt;

  ChewieController get chewie => _chewieController!;
  VideoPlayerController? get videoController => _videoController;
  VideoPlayerValue get latestValue => _latestValue;
  bool get hideControls => _hideControls;
  bool get dragging => _dragging;
  bool get hasMoreOptions => _hasMoreOptions;
  bool get isCompleted => isVideoPositionAtEnd(_latestValue);

  bool get showBuffering =>
      _latestValue.isBuffering && !_dragging && !isCompleted;

  Duration get displayedPosition {
    final duration = _latestValue.duration;
    if (_dragFraction != null && duration > Duration.zero) {
      return Duration(
        milliseconds: (duration.inMilliseconds * _dragFraction!).round(),
      );
    }
    return _latestValue.position;
  }

  double get progressFraction {
    final duration = _latestValue.duration;
    if (duration <= Duration.zero) return 0.0;
    return _dragFraction ??
        (displayedPosition.inMilliseconds / duration.inMilliseconds).clamp(
          0.0,
          1.0,
        );
  }

  double get bufferedFraction => computeBufferedFraction(
    position: displayedPosition,
    duration: _latestValue.duration,
    buffered: _latestValue.buffered,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextChewie = ChewieController.of(context);
    if (!identical(nextChewie, _chewieController)) {
      _detachController();
      _chewieController = nextChewie;
      _attachController(nextChewie);
    }
    _hasMoreOptions =
        (nextChewie.additionalOptions?.call(context) ?? const []).isNotEmpty;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _detachController();
    super.dispose();
  }

  void _attachController(ChewieController controller) {
    final video = controller.videoPlayerController as NgaVideoController;
    _videoController = video;
    _latestValue = video.value;
    if (_latestValue.volume > 0) {
      _lastNonZeroVolume = _latestValue.volume;
    }
    video.addListener(_onVideoUpdate);
    _hideControls = !controller.showControlsOnInitialize;
    if (!_hideControls && _latestValue.isPlaying) {
      restartHideTimer();
    }
  }

  void _detachController() {
    _videoController?.removeListener(_onVideoUpdate);
    _videoController = null;
  }

  void _onVideoUpdate() {
    if (!mounted) return;
    final video = _videoController;
    if (video == null) return;
    final prev = _latestValue;
    final next = video.value;
    if (next.volume > 0) {
      _lastNonZeroVolume = next.volume;
    }
    _latestValue = next;

    final statusChanged =
        prev.hasError != next.hasError ||
        prev.isBuffering != next.isBuffering ||
        prev.isPlaying != next.isPlaying ||
        prev.isCompleted != next.isCompleted;

    if (!next.isPlaying) {
      _hideTimer?.cancel();
    } else if (!prev.isPlaying && !_hideControls && !_dragging) {
      restartHideTimer();
    }

    // 控制栏隐藏且状态未发生关键切换时，跳过无谓整树重建。
    if (_hideControls && !_dragging && !statusChanged) {
      return;
    }

    setState(() {
      if (prev.isPlaying && !next.isPlaying && !_dragging) {
        _hideControls = false;
      }
    });
  }

  void cancelHideTimer() {
    _hideTimer?.cancel();
  }

  void restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(chewie.hideControlsTimer, () {
      if (!mounted || _dragging || !_latestValue.isPlaying) return;
      setState(() => _hideControls = true);
    });
  }

  void restartHideTimerIfPlaying() {
    if (mounted && _latestValue.isPlaying) {
      restartHideTimer();
    }
  }

  void onControlsHover() {
    if (_hideControls) {
      _lastHoverTimerRestartAt = DateTime.now();
      setState(() => _hideControls = false);
      if (_latestValue.isPlaying) {
        restartHideTimer();
      }
      return;
    }
    if (!_latestValue.isPlaying) return;
    final now = DateTime.now();
    if (_lastHoverTimerRestartAt != null &&
        now.difference(_lastHoverTimerRestartAt!) < _hoverThrottleDuration) {
      return;
    }
    _lastHoverTimerRestartAt = now;
    restartHideTimer();
  }

  void toggleControlsVisibility() {
    if (_hideControls) {
      setState(() => _hideControls = false);
      if (_latestValue.isPlaying) {
        restartHideTimer();
      }
    } else {
      _hideTimer?.cancel();
      setState(() => _hideControls = true);
    }
  }

  Future<void> togglePlayPause() async {
    final video = _videoController;
    if (video == null) return;
    _hideTimer?.cancel();
    if (_latestValue.isPlaying) {
      await video.pause();
      if (mounted) {
        setState(() => _hideControls = false);
      }
    } else {
      await video.play();
      if (mounted) {
        setState(() => _hideControls = false);
        restartHideTimer();
      }
    }
  }

  Future<void> seekBy(Duration delta) async {
    final video = _videoController;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    final targetMs = (_latestValue.position + delta).inMilliseconds.clamp(
      0,
      _latestValue.duration.inMilliseconds,
    );
    await video.seekFromControls(Duration(milliseconds: targetMs));
    restartHideTimerIfPlaying();
  }

  Future<void> toggleMute() async {
    final video = _videoController;
    if (video == null) return;
    if (_latestValue.volume > 0) {
      _lastNonZeroVolume = _latestValue.volume;
      await video.setVolume(0.0);
    } else {
      await video.setVolume(_lastNonZeroVolume > 0 ? _lastNonZeroVolume : 1.0);
    }
    restartHideTimerIfPlaying();
  }

  void onSeekDragStart(double fraction) {
    final video = _videoController;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    _hideTimer?.cancel();
    _resumeAfterDragEpoch = null;
    if (_latestValue.isPlaying) {
      unawaited(video.pause());
      _resumeAfterDragEpoch = video.pauseEpoch;
    }
    setState(() {
      _dragging = true;
      _dragFraction = fraction.clamp(0.0, 1.0);
    });
  }

  void onSeekDragUpdate(double fraction) {
    if (!_dragging) return;
    setState(() {
      _dragFraction = fraction.clamp(0.0, 1.0);
    });
  }

  Future<void> onSeekDragEnd([double? _]) async {
    final video = _videoController;
    final fraction = _dragFraction;
    final resumeEpoch = _resumeAfterDragEpoch;
    if (mounted) {
      setState(() {
        _dragging = false;
        _dragFraction = null;
        _resumeAfterDragEpoch = null;
      });
    } else {
      _dragging = false;
      _dragFraction = null;
      _resumeAfterDragEpoch = null;
    }
    if (video == null ||
        fraction == null ||
        _latestValue.duration <= Duration.zero) {
      return;
    }
    final targetMs = (_latestValue.duration.inMilliseconds * fraction).round();
    await video.seekFromControls(Duration(milliseconds: targetMs));
    if (mounted &&
        video == _videoController &&
        resumeEpoch == video.pauseEpoch &&
        !isVideoPositionAtEnd(video.value)) {
      await video.play();
      if (mounted) restartHideTimer();
    }
  }

  Future<void> onSeekTap(double fraction) async {
    final video = _videoController;
    if (video == null || _latestValue.duration <= Duration.zero) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final targetMs = (_latestValue.duration.inMilliseconds * clamped).round();
    await video.seekFromControls(Duration(milliseconds: targetMs));
    restartHideTimerIfPlaying();
  }

  Widget buildControlsErrorFallback(
    BuildContext context, {
    required IconData fallbackIcon,
  }) {
    return chewie.errorBuilder?.call(
          context,
          _latestValue.errorDescription ?? '视频播放失败',
        ) ??
        Center(child: Icon(fallbackIcon, color: Colors.white, size: 36));
  }
}
