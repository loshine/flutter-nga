import 'dart:async';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

/// 记录调用并可手动推送进度、时长和状态的播放后端替身。
class FakeInlineAudioBackend implements InlineAudioBackend {
  final positionController = StreamController<Duration>.broadcast();
  final durationController = StreamController<Duration>.broadcast();
  final completeController = StreamController<void>.broadcast();
  final stateController = StreamController<InlineAudioBackendState>.broadcast();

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
  Stream<Duration> get onDurationChanged => durationController.stream;

  @override
  Stream<void> get onPlayerComplete => completeController.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => stateController.stream;

  @override
  Future<void> playUrl(String url) async {
    playedUrls.add(url);
    if (onPlayUrl != null) {
      await onPlayUrl!(url);
    }
    if (playError != null) {
      throw playError!;
    }
    stateController.add(InlineAudioBackendState.playing);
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
    await durationController.close();
    await completeController.close();
    await stateController.close();
  }
}
