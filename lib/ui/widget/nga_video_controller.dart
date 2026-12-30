import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import 'package:flutter_nga/utils/native_video_player_platform.dart';

typedef AndroidVideoReloadHandler = Future<void> Function({
  Duration? initialPosition,
  required bool autoPlay,
});

/// 让内联画面和两种全屏控制栏共用播放意图。暂停可取消尚未完成的重播或拖动恢复。
class NgaVideoController extends VideoPlayerController {
  NgaVideoController({
    required Uri videoUri,
    required bool muted,
    bool? mixWithOthers,
    this.onAndroidReload,
  }) : super.networkUrl(
         videoUri,
         // 禁用 video_player 内置的无条件退后台暂停观察者，统一由 NgaVideoPlayer 与
         // PiP 状态机按是否处于画中画 / 自动进入候选精细控制前后台播放生命周期。
         // 仅永久静音循环视频传 mixWithOthers: true；可开声视频传 false，
         // 由双端原生在 volume > 0 时动态申请音频焦点与拔耳机暂停保护。
         videoPlayerOptions: VideoPlayerOptions(
           mixWithOthers: mixWithOthers ?? muted,
           allowBackgroundPlayback: true,
         ),
       );

  AndroidVideoReloadHandler? onAndroidReload;
  int _pauseEpoch = 0;
  int get pauseEpoch => _pauseEpoch;
  bool _wantsPlay = false;
  bool get wantsPlay => _wantsPlay;
  bool _disposed = false;
  bool get isDisposed => _disposed;
  int? _nativePlayerId;

  /// 当前已分配的原生播放器 ID（未初始化或非受管后端返回 `-1`）。
  int get nativePlayerId => _nativePlayerId ?? -1;

  @override
  Future<void> initialize() {
    return runZoned(
      super.initialize,
      zoneValues: <Object, Object>{
        ngaVideoControllerPlayerIdSinkKey: (int id) {
          _nativePlayerId = id;
        },
      },
    );
  }

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Android 部分硬解（如 Exynos C2 H.264）在 EOS 后调用 MediaCodec.flush() 会卡死数十秒，
  /// 已播完时需重建播放器而不是复用旧实例 seekTo。
  bool get _needsFreshPlayerAfterEnd =>
      _isAndroid && onAndroidReload != null && isVideoPositionAtEnd(value);

  @override
  set value(VideoPlayerValue newValue) {
    if (newValue.hasError || (newValue.isCompleted && !newValue.isLooping)) {
      _wantsPlay = false;
    }
    super.value = newValue;
  }

  /// 在已暂停状态下撤销尚未完成的重播或拖动恢复意图，避免多余的原生 pause IPC。
  void cancelPendingPlay() {
    _wantsPlay = false;
    _pauseEpoch++;
  }

  @override
  Future<void> pause() {
    _wantsPlay = false;
    _pauseEpoch++;
    return super.pause();
  }

  @override
  Future<void> play() async {
    if (_disposed || !value.isInitialized) return;
    final epoch = _pauseEpoch;
    _wantsPlay = true;
    try {
      if (isVideoPositionAtEnd(value)) {
        if (_needsFreshPlayerAfterEnd) {
          await onAndroidReload!(autoPlay: true);
          return;
        }
        await seekTo(Duration.zero);
        if (_disposed || epoch != _pauseEpoch || !value.isInitialized) return;
      }
      if (_disposed || epoch != _pauseEpoch || !value.isInitialized) return;
      await super.play();
    } catch (_) {
      _wantsPlay = false;
      rethrow;
    }
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (_disposed || !value.isInitialized) return;
    // video_player 2.14.1 在 completed 后异步 pause().then(seekTo(duration))。
    // Android 已停在最后一帧，再跳到媒体边界会让部分短片长时间缓冲。
    // 仅同步进度；若用户已重播或另行定位，忽略这个迟到的片尾回调。
    if (_isAndroid && position == value.duration && position > Duration.zero) {
      if (value.isCompleted && !value.isPlaying) {
        value = value.copyWith(position: position, isBuffering: false);
      }
      return;
    }
    if (_needsFreshPlayerAfterEnd &&
        (position < value.duration || value.duration <= Duration.zero)) {
      await onAndroidReload!(
        initialPosition: position > Duration.zero ? position : null,
        autoPlay: false,
      );
      return;
    }
    await super.seekTo(position);
  }

  /// 用户主动定位到结尾时保留最后一帧，等待显式重播。
  Future<void> seekFromControls(Duration target) async {
    final duration = value.duration;
    if (target < duration || duration <= Duration.zero) {
      return seekTo(target);
    }
    if (value.isPlaying) await pause();
    if (_disposed) return;
    final end = _isAndroid
        ? duration - const Duration(milliseconds: 1)
        : duration;
    await super.seekTo(end);
    if (!_disposed && !value.isPlaying && value.isInitialized) {
      value = value.copyWith(position: duration, isCompleted: true);
    }
  }

  @override
  Future<void> dispose() {
    _wantsPlay = false;
    _disposed = true;
    _pauseEpoch++;
    return super.dispose();
  }
}

bool isVideoPositionAtEnd(VideoPlayerValue value) =>
    value.isCompleted ||
    (value.duration > Duration.zero && value.position >= value.duration);

/// 根据已解码视频帧尺寸解析展示宽高比，尺寸无效时回退至 [fallback]。
double resolveVideoAspectRatio(
  VideoPlayerValue value, {
  double fallback = 16 / 9,
}) {
  if (value.size.width > 0 && value.size.height > 0) {
    return value.aspectRatio;
  }
  return fallback.isFinite && fallback > 0 ? fallback : (16 / 9);
}

/// 解析原生画中画参数所需的整数像素宽高，尺寸尚未就绪时按宽高比合成规范值。
(int width, int height) resolveVideoPixelDimensions(
  VideoPlayerValue value, {
  double fallbackAspectRatio = 16 / 9,
}) {
  if (value.size.width > 0 && value.size.height > 0) {
    return (value.size.width.round(), value.size.height.round());
  }
  final safeRatio = resolveVideoAspectRatio(
    value,
    fallback: fallbackAspectRatio,
  );
  return ((safeRatio * 1000).round().clamp(100, 10000), 1000);
}

/// 将循环、音量、倍速与起始位置批量应用到刚完成初始化的控制器。
Future<void> applyNgaVideoControllerSettings(
  NgaVideoController controller, {
  bool looping = false,
  double volume = 1.0,
  double playbackSpeed = 1.0,
  Duration? initialPosition,
}) async {
  final setupCalls = <Future<void>>[
    if (looping) controller.setLooping(true),
    if ((volume - 1.0).abs() > 0.001) controller.setVolume(volume),
    if ((playbackSpeed - 1.0).abs() > 0.01)
      controller.setPlaybackSpeed(playbackSpeed),
    if (initialPosition != null && initialPosition > Duration.zero)
      controller.seekTo(initialPosition),
  ];
  if (setupCalls.isNotEmpty) {
    await Future.wait(setupCalls);
  }
}

/// 为脱离态浮窗或独立全屏续播页创建并初始化 Android Exynos 播完重建后的替代控制器。
///
/// 在初始化和配置恢复两段异步等待后都会检查 [isStillValid]；若中途被取消、
/// 销毁或初始化失败，会自动释放新建实例并返回 `null`。
Future<NgaVideoController?> createReloadedAndroidVideoController({
  required Uri videoUri,
  required NgaVideoController source,
  Duration? initialPosition,
  required AndroidVideoReloadHandler Function(NgaVideoController fresh)
  bindReload,
  required bool Function() isStillValid,
}) async {
  final volume = source.value.volume;
  final speed = source.value.playbackSpeed;
  final looping = source.value.isLooping;

  late final NgaVideoController fresh;
  fresh = NgaVideoController(
    videoUri: videoUri,
    muted: volume <= 0,
    mixWithOthers: looping,
    onAndroidReload: ({initialPosition, required autoPlay}) =>
        bindReload(fresh)(initialPosition: initialPosition, autoPlay: autoPlay),
  );
  try {
    await fresh.initialize().timeout(const Duration(seconds: 20));
    if (!isStillValid()) {
      unawaited(fresh.dispose());
      return null;
    }
    await applyNgaVideoControllerSettings(
      fresh,
      looping: looping,
      volume: volume,
      playbackSpeed: speed,
      initialPosition: initialPosition,
    );
    if (!isStillValid()) {
      unawaited(fresh.dispose());
      return null;
    }
    return fresh;
  } catch (_) {
    unawaited(fresh.dispose());
    return null;
  }
}
