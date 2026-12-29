import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/player_cache_provider.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

import '../test_utils/fake_player_cache_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('formatPlayerCacheBytes', () {
    test('formats bytes across B / KB / MB / GB', () {
      expect(formatPlayerCacheBytes(0), '0 B');
      expect(formatPlayerCacheBytes(512), '512 B');
      expect(formatPlayerCacheBytes(1536), '1.5 KB');
      expect(formatPlayerCacheBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatPlayerCacheBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });
  });

  group('PlayerCacheStatsNotifier', () {
    test('refreshes size and clears cache via PlayerCacheManager', () async {
      final manager = FakePlayerCacheManager(sizeBytes: 1536 * 1024);
      final container = ProviderContainer(
        overrides: [playerCacheManagerProvider.overrideWithValue(manager)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(playerCacheStatsProvider.notifier);
      await notifier.refresh();
      expect(container.read(playerCacheStatsProvider).sizeBytes, 1536 * 1024);

      final cleared = await notifier.clear();
      expect(cleared, isTrue);
      expect(manager.clearCalls, 1);
      expect(container.read(playerCacheStatsProvider).sizeBytes, 0);
    });
  });

  group('NativePlayerBackend channel protocol', () {
    const methodChannel = MethodChannel(
      'io.github.loshine.flutternga/player_test',
    );
    const eventChannel = EventChannel(
      'io.github.loshine.flutternga/player_test/events',
    );
    const codec = StandardMethodCodec();

    final recordedCalls = <MethodCall>[];

    Future<void> emitNativeEvent(Map<String, dynamic> event) async {
      final encoded = codec.encodeSuccessEnvelope(event);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(eventChannel.name, encoded, (_) {});
    }

    setUp(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            recordedCalls.add(call);
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(eventChannel.name), (
            call,
          ) async {
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(eventChannel.name), null);
    });

    test(
      'sends play payload, filters stale sessionId events, and maps errors',
      () async {
        final backend = NativePlayerBackend(
          methodChannel: methodChannel,
          eventChannel: eventChannel,
          requestResolver: (url) async => buildPlayerRequest(
            rawUrl: url,
            userUid: '7',
            loginCookie: 'uid=7',
          ),
          isPlatformSupported: () => true,
        );
        addTearDown(backend.dispose);

        final states = <InlineAudioBackendState>[];
        final progressEvents = <InlineAudioProgress>[];
        final errors = <Object>[];

        backend.onStateChanged.listen(states.add);
        backend.onProgressChanged.listen(progressEvents.add);
        backend.onError.listen(errors.add);

        await backend.playUrl(
          'https://img.nga.cn/attachments/mon_202612/a.mp3',
        );
        expect(recordedCalls.single.method, 'play');
        final args = recordedCalls.single.arguments as Map;
        final session1 = args['sessionId'] as int;
        expect(args['url'], 'https://img.nga.cn/attachments/mon_202612/a.mp3');
        expect(args['cacheKey'], isA<String>());
        expect((args['headers'] as Map)['Cookie'], 'uid=7');
        expect(args['allowedCredentialDomains'], contains('nga.cn'));

        await emitNativeEvent({
          'type': 'progress',
          'sessionId': session1,
          'positionMs': 15000,
          'bufferedMs': 45000,
          'durationMs': 90000,
          'bufferedRatio': 0.5,
          'canSeek': true,
        });
        await emitNativeEvent({
          'type': 'state',
          'sessionId': session1,
          'state': 'playing',
        });
        await emitNativeEvent({
          'type': 'state',
          'sessionId': session1,
          'state': 'completed',
        });
        await Future<void>.delayed(Duration.zero);

        expect(progressEvents, hasLength(1));
        expect(progressEvents.single.position, const Duration(seconds: 15));
        expect(
          progressEvents.single.bufferedPosition,
          const Duration(seconds: 45),
        );
        expect(progressEvents.single.duration, const Duration(seconds: 90));
        expect(progressEvents.single.bufferedRatio, 0.5);
        expect(progressEvents.single.canSeek, isTrue);
        expect(states, [
          InlineAudioBackendState.playing,
          InlineAudioBackendState.completed,
        ]);

        await backend.playUrl(
          'https://img.nga.cn/attachments/mon_202612/b.mp3',
        );
        final session2 =
            (recordedCalls.last.arguments as Map)['sessionId'] as int;
        expect(session2, greaterThan(session1));

        await emitNativeEvent({
          'type': 'error',
          'sessionId': session1,
          'code': 'forbidden',
          'httpStatus': 403,
        });
        await Future<void>.delayed(Duration.zero);
        expect(errors, isEmpty);

        await emitNativeEvent({
          'type': 'error',
          'sessionId': session2,
          'code': 'forbidden',
          'httpStatus': 403,
        });
        await Future<void>.delayed(Duration.zero);
        expect(errors, hasLength(1));
        expect(
          errors.single,
          isA<PlayerException>()
              .having((e) => e.httpStatus, 'httpStatus', 403)
              .having((e) => e.message, 'message', '播放被拦截，可尝试外部打开'),
        );
      },
    );

    test('throws unsupportedPlatform on unsupported platforms', () async {
      final backend = NativePlayerBackend(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
        isPlatformSupported: () => false,
      );
      addTearDown(backend.dispose);

      await expectLater(
        backend.playUrl('https://img.nga.cn/attachments/mon_202612/a.mp3'),
        throwsA(same(PlayerException.unsupportedPlatform)),
      );
    });

    test('stop during pending track-switch resolver stops currently dispatched native session', () async {
      final resolveB = Completer<PlayerRequest>();
      final backend = NativePlayerBackend(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
        requestResolver: (url) {
          if (url.endsWith('b.mp3')) {
            return resolveB.future;
          }
          return Future<PlayerRequest>.value(
            buildPlayerRequest(rawUrl: url, userUid: '7', loginCookie: 'uid=7'),
          );
        },
        isPlatformSupported: () => true,
      );
      addTearDown(backend.dispose);

      await backend.playUrl('https://img.nga.cn/attachments/mon_202612/a.mp3');
      final sessionA =
          (recordedCalls.single.arguments as Map)['sessionId'] as int;

      // 发起切歌 B，但 B 仍在异步解析账号上下文，尚未下发到原生
      final playBFuture = backend.playUrl(
        'https://img.nga.cn/attachments/mon_202612/b.mp3',
      );
      await backend.stop();

      // stop 必须携带原生正在播的 sessionA，而非尚未下发的 B
      expect(recordedCalls.last.method, 'stop');
      expect((recordedCalls.last.arguments as Map)['sessionId'], sessionA);

      // 随后 B 解析完成，也不得再向原生下发 play
      resolveB.complete(
        buildPlayerRequest(
          rawUrl: 'https://img.nga.cn/attachments/mon_202612/b.mp3',
        ),
      );
      await playBFuture;
      expect(recordedCalls.where((c) => c.method == 'play'), hasLength(1));
    });
  });
}
