import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// 让内联画面和两种全屏控制栏共用播放意图。暂停可取消尚未完成的重播或拖动恢复。
class NgaVideoController extends VideoPlayerController {
  NgaVideoController({required Uri videoUri, required bool muted})
    : super.networkUrl(
        videoUri,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: muted),
      );

  int _pauseEpoch = 0;
  int get pauseEpoch => _pauseEpoch;
  bool _disposed = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> pause() {
    _pauseEpoch++;
    return super.pause();
  }

  @override
  Future<void> play() async {
    if (_disposed || !value.isInitialized) return;
    if (isVideoPositionAtEnd(value)) {
      final epoch = _pauseEpoch;
      await seekTo(Duration.zero);
      if (_disposed || epoch != _pauseEpoch || !value.isInitialized) return;
    }
    await super.play();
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
    _disposed = true;
    _pauseEpoch++;
    return super.dispose();
  }
}

bool isVideoPositionAtEnd(VideoPlayerValue value) =>
    value.isCompleted ||
    (value.duration > Duration.zero && value.position >= value.duration);
