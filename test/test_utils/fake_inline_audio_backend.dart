import 'dart:async';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

/// 记录调用并可手动推送进度、缓冲、时长、错误和状态的播放后端替身。
class FakeInlineAudioBackend implements InlineAudioBackend {
  FakeInlineAudioBackend({this.autoPrepare = true});

  /// 为 `true` 时，[playUrl] 完成后自动经 [onStateChanged] 同步推送 `playing`；
  /// 为 `false` 时停留在 `loading`，供测试验证显式就绪与异步加载态。
  final bool autoPrepare;

  final progressController = StreamController<InlineAudioProgress>.broadcast();
  final stateController = StreamController<InlineAudioBackendState>.broadcast(
    sync: true,
  );
  final errorController = StreamController<Object>.broadcast();

  final List<String> playedUrls = [];
  final List<Duration> seekedPositions = [];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  int disposeCount = 0;
  int _sessionToken = 0;

  Future<void> Function(String url)? onPlayUrl;
  Object? playError;

  @override
  Stream<InlineAudioProgress> get onProgressChanged =>
      progressController.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => stateController.stream;

  @override
  Stream<Object> get onError => errorController.stream;

  void emitProgress({
    Duration? position,
    Duration? bufferedPosition,
    double? bufferedRatio,
    Duration? duration,
    bool? canSeek,
  }) {
    progressController.add(
      InlineAudioProgress(
        position: position,
        bufferedPosition: bufferedPosition,
        bufferedRatio: bufferedRatio,
        duration: duration,
        canSeek: canSeek,
      ),
    );
  }

  void emitCompleted() {
    stateController.add(InlineAudioBackendState.completed);
  }

  @override
  Future<void> playUrl(String url) async {
    final token = ++_sessionToken;
    playedUrls.add(url);
    if (onPlayUrl != null) {
      await onPlayUrl!(url);
    }
    if (token != _sessionToken) return;
    if (playError != null) {
      throw playError!;
    }
    if (autoPrepare) {
      stateController.add(InlineAudioBackendState.playing);
    }
  }

  @override
  Future<void> pause() async {
    pauseCount++;
    stateController.add(InlineAudioBackendState.paused);
  }

  @override
  Future<void> resume() async {
    resumeCount++;
    stateController.add(InlineAudioBackendState.playing);
  }

  @override
  Future<void> seek(Duration position) async {
    seekedPositions.add(position);
  }

  @override
  Future<void> stop() async {
    _sessionToken++;
    stopCount++;
  }

  @override
  Future<void> dispose() async {
    _sessionToken++;
    disposeCount++;
    await progressController.close();
    await stateController.close();
    await errorController.close();
  }
}
