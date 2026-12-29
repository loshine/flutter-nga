import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

import '../../test_utils/fake_inline_audio_backend.dart';

void main() {
  late FakeInlineAudioBackend backend;
  late ProviderContainer container;

  setUp(() {
    backend = FakeInlineAudioBackend();
    container = ProviderContainer(
      overrides: [
        inlineAudioBackendFactoryProvider.overrideWithValue(() => backend),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  test('plays, pauses, resumes, seeks, and completes an audio url', () async {
    const url = 'https://img.nga.cn/attachments/mon_202611/17/bgm.mp3';
    final notifier = container.read(inlineAudioPlayerProvider.notifier);

    await notifier.togglePlayPause(url);
    expect(backend.playedUrls, [url]);
    expect(
      container.read(inlineAudioPlayerProvider),
      const InlineAudioPlayerState(
        activeUrl: url,
        status: InlineAudioPlaybackStatus.playing,
      ),
    );

    backend.durationController.add(const Duration(seconds: 120));
    backend.positionController.add(const Duration(seconds: 30));
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(inlineAudioPlayerProvider).duration,
      const Duration(seconds: 120),
    );
    expect(
      container.read(inlineAudioPlayerProvider).position,
      const Duration(seconds: 30),
    );

    await notifier.togglePlayPause(url);
    expect(backend.pauseCount, 1);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.paused,
    );

    await notifier.seek(url, const Duration(seconds: 75));
    expect(backend.seekedPositions, [const Duration(seconds: 75)]);
    expect(
      container.read(inlineAudioPlayerProvider).position,
      const Duration(seconds: 75),
    );

    await notifier.togglePlayPause(url);
    expect(backend.resumeCount, 1);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.playing,
    );

    backend.completeController.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.completed,
    );
    expect(
      container.read(inlineAudioPlayerProvider).position,
      const Duration(seconds: 120),
    );
    expect(
      container.read(inlineAudioPlayerProvider).effectiveBufferedProgress,
      1.0,
    );

    // 播放完毕后再次点击重新播放
    await notifier.togglePlayPause(url);
    expect(backend.playedUrls, [url, url]);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.playing,
    );
  });

  test('switching to another audio stops previous track exclusively', () async {
    const urlA = 'https://img.nga.cn/attachments/mon_202611/17/a.mp3';
    const urlB = 'https://img.nga.cn/attachments/mon_202611/17/b.mp3';
    final notifier = container.read(inlineAudioPlayerProvider.notifier);

    await notifier.play(urlA);
    backend.durationController.add(const Duration(seconds: 90));
    backend.positionController.add(const Duration(seconds: 40));
    await Future<void>.delayed(Duration.zero);

    await notifier.play(urlB);
    expect(backend.stopCount, 1);
    expect(backend.playedUrls, [urlA, urlB]);
    final state = container.read(inlineAudioPlayerProvider);
    expect(state.activeUrl, urlB);
    expect(state.status, InlineAudioPlaybackStatus.playing);
    expect(state.position, Duration.zero);
    expect(state.duration, Duration.zero);
  });

  test('ignores stale play completion after stop or switching track', () async {
    const urlA = 'https://img.nga.cn/attachments/mon_202611/17/slow.mp3';
    const urlB = 'https://img.nga.cn/attachments/mon_202611/17/fast.mp3';
    final slowCompleter = Completer<void>();

    backend.onPlayUrl = (url) async {
      if (url == urlA) {
        await slowCompleter.future;
      }
    };

    final notifier = container.read(inlineAudioPlayerProvider.notifier);
    final playAFuture = notifier.play(urlA);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.loading,
    );

    await notifier.play(urlB);
    slowCompleter.complete();
    await playAFuture;

    final state = container.read(inlineAudioPlayerProvider);
    expect(state.activeUrl, urlB);
    expect(state.status, InlineAudioPlaybackStatus.playing);
  });

  test('reports error on invalid url or backend failure', () async {
    final notifier = container.read(inlineAudioPlayerProvider.notifier);

    await notifier.play('not-a-valid-url');
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.error,
    );
    expect(container.read(inlineAudioPlayerProvider).errorMessage, '音频链接无效');
    expect(backend.playedUrls, isEmpty);

    backend.playError = Exception('HTTP 403 Forbidden');
    await notifier.play('https://example.com/blocked.mp3');
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.error,
    );
    expect(
      container.read(inlineAudioPlayerProvider).errorMessage,
      contains('外部打开'),
    );
  });

  test('scheduleStop stops active audio unless new play started', () async {
    const urlA = 'https://img.nga.cn/attachments/mon_202611/17/a.mp3';
    const urlB = 'https://img.nga.cn/attachments/mon_202611/17/b.mp3';
    final notifier = container.read(inlineAudioPlayerProvider.notifier);

    await notifier.play(urlA);
    notifier.scheduleStop();
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(inlineAudioPlayerProvider),
      const InlineAudioPlayerState.idle(),
    );

    // 若微任务前已开始新播放，则不误杀新音频
    await notifier.play(urlA);
    notifier.scheduleStop();
    await notifier.play(urlB);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(inlineAudioPlayerProvider).activeUrl, urlB);
    expect(
      container.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.playing,
    );
  });

  test('disposes backend on container dispose', () async {
    final notifier = container.read(inlineAudioPlayerProvider.notifier);
    await notifier.play('https://img.nga.cn/attachments/mon_202611/17/a.mp3');

    container.dispose();
    expect(backend.disposeCount, 1);
  });

  test('tracks buffered progress, explicit loading state, errors, and account switch', () async {
    final preparedBackend = FakeInlineAudioBackend(emitsPreparedState: true);
    final preparedContainer = ProviderContainer(
      overrides: [
        inlineAudioBackendFactoryProvider.overrideWithValue(
          () => preparedBackend,
        ),
      ],
    );
    addTearDown(preparedContainer.dispose);

    const url = 'https://img.nga.cn/attachments/mon_202612/stream.mp3';
    final notifier = preparedContainer.read(inlineAudioPlayerProvider.notifier);

    await notifier.play(url);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.loading,
    );

    // 尚未解析出总时长时，使用原生字节缓冲比例
    preparedBackend.bufferedRatioController.add(0.35);
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer
          .read(inlineAudioPlayerProvider)
          .effectiveBufferedProgress,
      closeTo(0.35, 0.001),
    );

    // 解析出时长、缓冲位置和可寻址能力，并真正进入播放态
    preparedBackend.durationController.add(const Duration(seconds: 200));
    preparedBackend.bufferedPositionController.add(
      const Duration(seconds: 120),
    );
    preparedBackend.seekCapabilityController.add(false);
    preparedBackend.stateController.add(InlineAudioBackendState.playing);
    await Future<void>.delayed(Duration.zero);

    final playingState = preparedContainer.read(inlineAudioPlayerProvider);
    expect(playingState.status, InlineAudioPlaybackStatus.playing);
    expect(playingState.effectiveBufferedProgress, closeTo(0.60, 0.001));
    expect(playingState.effectiveCanSeek, isFalse);

    // 播完后在系统播控中心点重播，收到原生 playing 事件应切回 playing；点停止应复位为 idle
    preparedBackend.completeController.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.completed,
    );
    preparedBackend.stateController.add(InlineAudioBackendState.playing);
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.playing,
    );
    preparedBackend.stateController.add(InlineAudioBackendState.stopped);
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider),
      const InlineAudioPlayerState.idle(),
    );

    // 重新起播后，切换账号自动停止当前音频会话
    await notifier.play(url);
    preparedBackend.stateController.add(InlineAudioBackendState.playing);
    await Future<void>.delayed(Duration.zero);
    preparedContainer.read(accountSessionVersionProvider.notifier).bump();
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider),
      const InlineAudioPlayerState.idle(),
    );

    // 异步结构化错误正确映射
    await notifier.play(url);
    preparedBackend.errorController.add(
      const PlayerException(
        code: 'not_found',
        httpStatus: 404,
        message: '媒体文件不存在',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      preparedContainer.read(inlineAudioPlayerProvider).status,
      InlineAudioPlaybackStatus.error,
    );
    expect(
      preparedContainer.read(inlineAudioPlayerProvider).errorMessage,
      '媒体文件不存在',
    );
  });
}
