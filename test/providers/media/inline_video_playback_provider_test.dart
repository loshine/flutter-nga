import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';

class _FakeAudioBackend implements InlineAudioBackend {
  final _posController = StreamController<Duration>.broadcast();
  final _durController = StreamController<Duration>.broadcast();
  final _completeController = StreamController<void>.broadcast();
  final _stateController =
      StreamController<InlineAudioBackendState>.broadcast();
  int stopCount = 0;

  @override
  Stream<Duration> get onPositionChanged => _posController.stream;

  @override
  Stream<Duration> get onDurationChanged => _durController.stream;

  @override
  Stream<void> get onPlayerComplete => _completeController.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => _stateController.stream;

  @override
  Future<void> playUrl(String url) async {
    _stateController.add(InlineAudioBackendState.playing);
  }

  @override
  Future<void> pause() async {
    _stateController.add(InlineAudioBackendState.paused);
  }

  @override
  Future<void> resume() async {
    _stateController.add(InlineAudioBackendState.playing);
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop() async {
    stopCount++;
    _stateController.add(InlineAudioBackendState.stopped);
  }

  @override
  Future<void> dispose() async {
    await _posController.close();
    await _durController.close();
    await _completeController.close();
    await _stateController.close();
  }
}

void main() {
  group('isInlineVideoSupportedPlatform', () {
    test('returns false on native Linux and true on all other platforms', () {
      expect(
        isInlineVideoSupportedPlatform(
          isWeb: false,
          platform: TargetPlatform.linux,
        ),
        isFalse,
      );
      expect(
        isInlineVideoSupportedPlatform(
          isWeb: true,
          platform: TargetPlatform.linux,
        ),
        isTrue,
      );
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      ]) {
        expect(
          isInlineVideoSupportedPlatform(isWeb: false, platform: platform),
          isTrue,
        );
      }
    });
  });

  group('inlineVideoPlaybackProvider', () {
    test('activates audible video, stops active inline audio, and increments pauseAllEpoch', () async {
      final fakeAudio = _FakeAudioBackend();
      final container = ProviderContainer(
        overrides: [
          inlineAudioBackendFactoryProvider.overrideWithValue(() => fakeAudio),
        ],
      );
      addTearDown(container.dispose);

      final videoNotifier = container.read(
        inlineVideoPlaybackProvider.notifier,
      );
      final audioNotifier = container.read(inlineAudioPlayerProvider.notifier);

      // 先启动音频播放
      await audioNotifier.togglePlayPause('https://img.nga.cn/bgm.mp3');
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(inlineAudioPlayerProvider).status,
        InlineAudioPlaybackStatus.playing,
      );

      // 音频开始播放应触发视频 pauseAllEpoch 递增
      final epochAfterAudio = container
          .read(inlineVideoPlaybackProvider)
          .pauseAllEpoch;
      expect(epochAfterAudio, greaterThanOrEqualTo(1));

      // 激活有声视频，应设置 activeAudibleToken 并停止音频
      videoNotifier.activateAudibleVideo('video_1');
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(inlineVideoPlaybackProvider).activeAudibleToken,
        'video_1',
      );
      expect(fakeAudio.stopCount, greaterThanOrEqualTo(1));

      // 切换为另一个有声视频
      videoNotifier.activateAudibleVideo('video_2');
      expect(
        container.read(inlineVideoPlaybackProvider).activeAudibleToken,
        'video_2',
      );

      // 释放旧 token 不影响当前活跃 token
      videoNotifier.releaseAudibleVideo('video_1');
      expect(
        container.read(inlineVideoPlaybackProvider).activeAudibleToken,
        'video_2',
      );

      // schedulePauseAll 在微任务后广播暂停并清空活跃 token
      videoNotifier.schedulePauseAll();
      await Future<void>.delayed(Duration.zero);
      final finalState = container.read(inlineVideoPlaybackProvider);
      expect(finalState.activeAudibleToken, isNull);
      expect(finalState.pauseAllEpoch, epochAfterAudio + 1);
    });
  });
}
