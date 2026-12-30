import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

import '../../test_utils/fake_inline_audio_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
      final fakeAudio = FakeInlineAudioBackend();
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

    test(
      'enforces max 3 visible autoplay slots and wakes waiting entry FIFO',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(inlineVideoPlaybackProvider.notifier);
        var v4Notified = false;
        var v5Notified = false;

        expect(notifier.tryAcquireVisibleAutoplay('v1'), isTrue);
        expect(notifier.tryAcquireVisibleAutoplay('v2'), isTrue);
        expect(notifier.tryAcquireVisibleAutoplay('v3'), isTrue);
        expect(
          notifier.tryAcquireVisibleAutoplay(
            'v4',
            onSlotAvailable: () {
              v4Notified = true;
              notifier.tryAcquireVisibleAutoplay('v4');
            },
          ),
          isFalse,
        );
        expect(
          notifier.tryAcquireVisibleAutoplay(
            'v5',
            onSlotAvailable: () {
              v5Notified = true;
              notifier.tryAcquireVisibleAutoplay('v5');
            },
          ),
          isFalse,
        );
        expect(notifier.activeVisibleAutoplayCount, 3);

        notifier.releaseVisibleAutoplay('v1');
        await Future<void>.delayed(Duration.zero);
        expect(v4Notified, isTrue);
        expect(v5Notified, isFalse);
        expect(notifier.activeVisibleAutoplayCount, 3);

        notifier.releaseVisibleAutoplay('v2');
        await Future<void>.delayed(Duration.zero);
        expect(v5Notified, isTrue);
        expect(notifier.activeVisibleAutoplayCount, 3);
      },
    );

    test('evicts excess offscreen paused entries LRU while respecting canEvict guard', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(inlineVideoPlaybackProvider.notifier);
      final evicted = <String>[];

      notifier.markOffscreenPaused('v1', onEvict: () => evicted.add('v1'));
      notifier.markOffscreenPaused('v2', onEvict: () => evicted.add('v2'));
      expect(notifier.offscreenPausedTokens, ['v1', 'v2']);
      expect(evicted, isEmpty);

      // 再次触达 v1 使其成为 MRU，添加 v3 应淘汰最久未用的 v2
      notifier.markOffscreenPaused('v1', onEvict: () => evicted.add('v1'));
      notifier.markOffscreenPaused('v3', onEvict: () => evicted.add('v3'));
      expect(evicted, ['v2']);
      expect(notifier.offscreenPausedTokens, ['v1', 'v3']);

      // 受保护（如全屏或初始化中）的实例不能被误淘汰
      notifier.markOffscreenPaused(
        'v_protected',
        canEvict: () => false,
        onEvict: () => evicted.add('v_protected'),
      );
      expect(evicted, ['v2']);
      expect(notifier.offscreenPausedTokens, ['v1', 'v3']);
    });

    test(
      'invalidates active videos and native platform session on account switch',
      () async {
        final originalPlatform = VideoPlayerPlatform.instance;
        addTearDown(() => VideoPlayerPlatform.instance = originalPlatform);

        const channel = MethodChannel('test.fnga/video_account_switch');
        final methodCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              methodCalls.add(call);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        final nativePlatform = NgaNativeVideoPlayerPlatform(
          methodChannel: channel,
          isPlatformSupported: () => true,
        );
        addTearDown(nativePlatform.debugDispose);
        VideoPlayerPlatform.instance = nativePlatform;

        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(inlineVideoPlaybackProvider.notifier);
        var video1Invalidated = false;
        var video2Invalidated = false;
        notifier.registerActiveVideo(
          'v1',
          onAccountInvalidated: () => video1Invalidated = true,
        );
        notifier.registerActiveVideo(
          'v2',
          onAccountInvalidated: () => video2Invalidated = true,
        );
        notifier.activateAudibleVideo('v1');
        notifier.tryAcquireVisibleAutoplay('v2');

        container.read(accountSessionVersionProvider.notifier).bump();
        await Future<void>.delayed(Duration.zero);

        expect(notifier.accountEpoch, 1);
        expect(video1Invalidated, isTrue);
        expect(video2Invalidated, isTrue);
        expect(notifier.activeVisibleAutoplayCount, 0);
        expect(
          container.read(inlineVideoPlaybackProvider).activeAudibleToken,
          isNull,
        );
        expect(
          methodCalls
              .where((c) => c.method == 'invalidateAccount')
              .single
              .arguments,
          {'accountEpoch': 1},
        );
      },
    );
  });
}
