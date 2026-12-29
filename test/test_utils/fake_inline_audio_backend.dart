import 'dart:async';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

/// 记录调用并可手动推送进度、缓冲、时长、错误和状态的播放后端替身。
class FakeInlineAudioBackend implements InlineAudioBackend {
  FakeInlineAudioBackend({this.emitsPreparedState = false});

  @override
  final bool emitsPreparedState;

  final positionController = StreamController<Duration>.broadcast();
  final bufferedPositionController = StreamController<Duration>.broadcast();
  final bufferedRatioController = StreamController<double?>.broadcast();
  final durationController = StreamController<Duration>.broadcast();
  final seekCapabilityController = StreamController<bool>.broadcast();
  final completeController = StreamController<void>.broadcast();
  final stateController = StreamController<InlineAudioBackendState>.broadcast();
  final errorController = StreamController<Object>.broadcast();

  final List<String> playedUrls = [];
  final List<Duration> seekedPositions = [];
  int pauseCount = 0;
  int resumeCount = 0;
  int stopCount = 0;
  int disposeCount = 0;

  Future<void> Function(String url)? onPlayUrl;
  Object? playError;

  @override
  Stream<Duration> get onPositionChanged => positionController.stream;

  @override
  Stream<Duration> get onBufferedPositionChanged =>
      bufferedPositionController.stream;

  @override
  Stream<double?> get onBufferedRatioChanged => bufferedRatioController.stream;

  @override
  Stream<Duration> get onDurationChanged => durationController.stream;

  @override
  Stream<bool> get onSeekCapabilityChanged => seekCapabilityController.stream;

  @override
  Stream<void> get onPlayerComplete => completeController.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => stateController.stream;

  @override
  Stream<Object> get onError => errorController.stream;

  @override
  Future<void> playUrl(String url) async {
    playedUrls.add(url);
    if (onPlayUrl != null) {
      await onPlayUrl!(url);
    }
    if (playError != null) {
      throw playError!;
    }
    if (!emitsPreparedState) {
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
    stopCount++;
    stateController.add(InlineAudioBackendState.stopped);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    await positionController.close();
    await bufferedPositionController.close();
    await bufferedRatioController.close();
    await durationController.close();
    await seekCapabilityController.close();
    await completeController.close();
    await stateController.close();
    await errorController.close();
  }
}
