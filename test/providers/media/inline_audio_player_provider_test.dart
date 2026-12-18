import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

class _FakeAudioBackend implements InlineAudioBackend {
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

void main() {
  late _FakeAudioBackend backend;
  late ProviderContainer container;

  setUp(() {
    backend = _FakeAudioBackend();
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

  test(
    'scheduleStopIfUnchanged stops active audio unless new play started',
    () async {
      const urlA = 'https://img.nga.cn/attachments/mon_202611/17/a.mp3';
      const urlB = 'https://img.nga.cn/attachments/mon_202611/17/b.mp3';
      final notifier = container.read(inlineAudioPlayerProvider.notifier);

      await notifier.play(urlA);
      final seqA = notifier.currentSeq;
      notifier.scheduleStopIfUnchanged(seqA);
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(inlineAudioPlayerProvider),
        const InlineAudioPlayerState.idle(),
      );

      // 若微任务前已开始新播放，则不误杀新音频
      await notifier.play(urlA);
      final oldSeq = notifier.currentSeq;
      notifier.scheduleStopIfUnchanged(oldSeq);
      await notifier.play(urlB);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(inlineAudioPlayerProvider).activeUrl, urlB);
      expect(
        container.read(inlineAudioPlayerProvider).status,
        InlineAudioPlaybackStatus.playing,
      );
    },
  );

  test('disposes backend on container dispose', () async {
    final notifier = container.read(inlineAudioPlayerProvider.notifier);
    await notifier.play('https://img.nga.cn/attachments/mon_202611/17/a.mp3');

    container.dispose();
    expect(backend.disposeCount, 1);
  });
}
