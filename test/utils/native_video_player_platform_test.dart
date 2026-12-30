import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const codec = StandardMethodCodec();
  const methodChannel = MethodChannel(
    'io.github.loshine.flutternga/video_player_test',
  );
  const eventChannel = EventChannel(
    'io.github.loshine.flutternga/video_player_test/events',
  );

  late List<MethodCall> recordedCalls;
  late int eventListenCount;
  late Future<dynamic> Function(MethodCall call) methodHandler;

  Future<void> emitNativeEvent(Map<String, dynamic> event) async {
    final encoded = codec.encodeSuccessEnvelope(event);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(eventChannel.name, encoded, (_) {});
  }

  NgaNativeVideoPlayerPlatform createPlatform({
    Future<PlayerRequest> Function(String url)? requestResolver,
    bool Function()? isPlatformSupported,
  }) {
    final platform = NgaNativeVideoPlayerPlatform(
      methodChannel: methodChannel,
      eventChannel: eventChannel,
      requestResolver:
          requestResolver ??
          (url) async => buildPlayerRequest(
            rawUrl: url,
            baseUrl: 'https://bbs.nga.cn',
            userAgent: 'NgaTestUA/1.0',
            userUid: '42',
            loginCookie: 'ngaPassportUid=42; ngaPassportCid=secret',
          ),
      isPlatformSupported: isPlatformSupported ?? () => true,
    );
    addTearDown(platform.debugDispose);
    return platform;
  }

  setUp(() {
    recordedCalls = <MethodCall>[];
    eventListenCount = 0;
    var nextId = 1;
    methodHandler = (call) async {
      if (call.method == 'create') {
        final id = nextId++;
        return <String, dynamic>{
          'playerId': id,
          'textureId': id * 100 + 7,
          'generation': 1,
        };
      }
      if (call.method == 'getPosition') {
        return 1234;
      }
      return null;
    };

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (call) async {
          recordedCalls.add(call);
          return methodHandler(call);
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(eventChannel.name), (
          call,
        ) async {
          if (call.method == 'listen') {
            eventListenCount++;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(eventChannel.name), null);
  });

  group('Platform guard', () {
    test('enables only Android, iOS, macOS when !kIsWeb', () {
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: true,
          platform: TargetPlatform.iOS,
        ),
        isFalse,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: true,
          platform: TargetPlatform.macOS,
        ),
        isFalse,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isTrue,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: false,
          platform: TargetPlatform.iOS,
        ),
        isTrue,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: false,
          platform: TargetPlatform.macOS,
        ),
        isTrue,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: false,
          platform: TargetPlatform.windows,
        ),
        isFalse,
      );
      expect(
        NgaNativeVideoPlayerPlatform.isSupportedForPlatform(
          isWeb: false,
          platform: TargetPlatform.linux,
        ),
        isFalse,
      );
    });
  });

  group('Lifecycle serialization & two-phase handshake', () {
    test('serializes init() and concurrent createWithOptions()', () async {
      final initCompleter = Completer<void>();
      final callOrder = <String>[];
      methodHandler = (call) async {
        callOrder.add(call.method);
        if (call.method == 'init') {
          await initCompleter.future;
          return null;
        }
        if (call.method == 'create') {
          return <String, dynamic>{
            'playerId': 1,
            'textureId': 101,
            'generation': 1,
          };
        }
        return null;
      };

      final platform = createPlatform();
      final initFuture = platform.init();
      final createFuture = platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/a.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(callOrder, ['init']);

      initCompleter.complete();
      await initFuture;
      final playerId = await createFuture;

      expect(playerId, 1);
      expect(callOrder, ['init', 'create']);
      expect(platform.platformEpoch, 1);

      final events = <VideoEvent>[];
      final sub = platform.videoEventsFor(playerId!).listen(events.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);
      expect(callOrder, ['init', 'create', 'prepare']);
    });

    test(
      'buffers early initialized and error events arriving before onListen',
      () async {
        final platform = createPlatform();
        final playerId = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/early.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        expect(playerId, 1);
        expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);

        // Emit initialized before videoEventsFor().listen()
        await emitNativeEvent({
          'type': 'initialized',
          'playerId': 1,
          'generation': 1,
          'durationMs': 12000,
          'width': 1920,
          'height': 1080,
          'rotationCorrection': 90,
        });
        await emitNativeEvent({
          'type': 'error',
          'playerId': 1,
          'generation': 1,
          'code': 'not_found',
          'httpStatus': 404,
        });

        final events = <VideoEvent>[];
        final errors = <Object>[];
        final sub = platform
            .videoEventsFor(playerId!)
            .listen(events.add, onError: errors.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        expect(events, hasLength(1));
        expect(events.single.eventType, VideoEventType.initialized);
        expect(events.single.duration, const Duration(seconds: 12));
        expect(events.single.size, const Size(1920, 1080));
        expect(events.single.rotationCorrection, 90);

        expect(errors, hasLength(1));
        expect(
          errors.single,
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'not_found')
              .having((e) => e.message, 'message', '媒体文件不存在'),
        );
      },
    );

    test(
      'deduplicates repeated initialized events per (playerId, generation)',
      () async {
        final platform = createPlatform();
        final playerId = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/dedup.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );

        final events = <VideoEvent>[];
        final sub = platform.videoEventsFor(playerId!).listen(events.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        await emitNativeEvent({
          'type': 'initialized',
          'playerId': playerId,
          'generation': 1,
          'durationMs': 5000,
          'width': 640,
          'height': 360,
          'rotationCorrection': 45, // invalid rotation should sanitize to 0
        });
        await emitNativeEvent({
          'type': 'initialized',
          'playerId': playerId,
          'generation': 1,
          'durationMs': 5000,
          'width': 640,
          'height': 360,
          'rotationCorrection': 0,
        });
        await Future<void>.delayed(Duration.zero);

        expect(events, hasLength(1));
        expect(events.single.rotationCorrection, 0);
      },
    );

    test(
      'onListen guard does not send prepare after dispose or init()',
      () async {
        final platform = createPlatform();

        // Case 1: disposed before listen
        final id1 = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/v1.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        final stream1 = platform.videoEventsFor(id1!);
        await platform.dispose(id1);
        final sub1 = stream1.listen((_) {});
        addTearDown(sub1.cancel);
        await Future<void>.delayed(Duration.zero);
        expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);

        // Case 2: init() bumped epoch before listen
        final id2 = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/v2.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        final stream2 = platform.videoEventsFor(id2!);
        await platform.init();
        final sub2 = stream2.listen((_) {});
        addTearDown(sub2.cancel);
        await Future<void>.delayed(Duration.zero);
        expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);
      },
    );

    test('subscribes to EventChannel broadcast stream only once', () async {
      final platform = createPlatform();
      final id1 = await platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/a.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );
      final id2 = await platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/b.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );
      final sub1 = platform.videoEventsFor(id1!).listen((_) {});
      final sub2 = platform.videoEventsFor(id2!).listen((_) {});
      addTearDown(sub1.cancel);
      addTearDown(sub2.cancel);
      await platform.init();
      final id3 = await platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/c.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );
      final sub3 = platform.videoEventsFor(id3!).listen((_) {});
      addTearDown(sub3.cancel);

      expect(eventListenCount, 1);
    });
  });

  group('Create failure & TOCTOU fallback', () {
    test('returns synthetic playerId on invalid URL and skips native create/dispose', () async {
      final platform = createPlatform();
      final playerId = await platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'ftp://example.com/video.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );

      expect(playerId, isNotNull);
      expect(playerId!, lessThan(-1));
      expect(recordedCalls.where((c) => c.method == 'create'), isEmpty);

      final errors = <Object>[];
      final sub = platform
          .videoEventsFor(playerId)
          .listen((_) {}, onError: errors.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);
      expect(errors, hasLength(1));
      expect(
        errors.single,
        isA<PlatformException>().having(
          (e) => e.message,
          'message',
          isNotEmpty,
        ),
      );

      await platform.dispose(playerId);
      expect(recordedCalls.where((c) => c.method == 'dispose'), isEmpty);
    });

    test(
      'returns synthetic playerId on TOCTOU account switch during resolve',
      () async {
        final resolveCompleter = Completer<PlayerRequest>();
        final platform = createPlatform(
          requestResolver: (_) => resolveCompleter.future,
        );

        final createFuture = platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/toctou.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Account switches while requestResolver is still in flight
        await platform.invalidateAccountSession();
        resolveCompleter.complete(
          buildPlayerRequest(
            rawUrl: 'https://img.nga.cn/attachments/mon_202612/toctou.mp4',
            userUid: '42',
            loginCookie: 'uid=42',
          ),
        );

        final playerId = await createFuture;
        expect(playerId, isNotNull);
        expect(playerId!, lessThan(-1));
        expect(recordedCalls.where((c) => c.method == 'create'), isEmpty);

        final errors = <Object>[];
        final sub = platform
            .videoEventsFor(playerId)
            .listen((_) {}, onError: errors.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        expect(errors, hasLength(1));
        expect(
          errors.single,
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'account_changed')
              .having((e) => e.message, 'message', '账号已切换，请重新加载'),
        );
      },
    );

    test('native create PlatformException does not hang VideoPlayerController.dispose()', () async {
      methodHandler = (call) async {
        if (call.method == 'create') {
          throw PlatformException(code: 'network', message: '');
        }
        return null;
      };
      final platform = createPlatform();
      final previousPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

      final controller = VideoPlayerController.networkUrl(
        Uri.parse('https://img.nga.cn/attachments/mon_202612/fail.mp4'),
      );

      await expectLater(
        controller.initialize(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'network')
              .having((e) => e.message, 'message', '网络异常，加载失败'),
        ),
      );
      expect(controller.value.hasError, isTrue);
      expect(controller.value.errorDescription, '网络异常，加载失败');

      await controller.dispose().timeout(const Duration(seconds: 1));
      expect(recordedCalls.where((c) => c.method == 'dispose'), isEmpty);
    });
  });

  group('DataSource types, header filtering & error isolation', () {
    test(
      'filters forbidden custom headers case-insensitively on network source',
      () async {
        final platform = createPlatform();
        await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/hdr.mp4',
              formatHint: VideoFormat.other,
              httpHeaders: <String, String>{
                'cookie': 'hijack=1',
                'RANGE': 'bytes=0-10',
                'Accept-Encoding': 'gzip',
                'authorization': 'Bearer hijack',
                'Proxy-Authorization': 'Basic hijack',
                'Referer': 'https://evil.example/',
                'x-user-agent': 'EvilUA',
                'IF-RANGE': 'etag',
                'Host': 'evil.example',
                'X-Custom-Play': 'safe-value',
                'user-agent': 'OverrideSafeUA',
              },
            ),
            viewType: VideoViewType.textureView,
            videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
          ),
        );

        final createCall = recordedCalls.singleWhere(
          (c) => c.method == 'create',
        );
        final args = createCall.arguments as Map;
        expect(args['sourceType'], 'network');
        expect(args['mixWithOthers'], isTrue);
        expect(args['formatHint'], 'other');
        expect(args['allowedCredentialDomains'], contains('nga.cn'));

        final headers = Map<String, String>.from(args['headers'] as Map);
        expect(headers['Cookie'], 'ngaPassportUid=42; ngaPassportCid=secret');
        expect(headers['Accept-Encoding'], 'identity');
        expect(headers['Referer'], 'https://bbs.nga.cn/');
        expect(headers['X-User-Agent'], 'NgaTestUA/1.0');
        expect(headers['X-Custom-Play'], 'safe-value');
        expect(headers['user-agent'], 'OverrideSafeUA');
        expect(headers.containsKey('User-Agent'), isFalse);
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('range')),
        );
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('proxy-authorization')),
        );
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('if-range')),
        );
        expect(
          headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('host')),
        );
      },
    );

    test(
      'file, asset, and contentUri bypass resolvePlayerRequestFromData',
      () async {
        var resolverCalls = 0;
        final platform = createPlatform(
          requestResolver: (url) async {
            resolverCalls++;
            return buildPlayerRequest(rawUrl: url);
          },
        );

        await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.file,
              uri: 'file:///tmp/demo.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.asset,
              asset: 'assets/demo.mp4',
              package: 'demo_pkg',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.contentUri,
              uri: 'content://media/external/video/media/99',
            ),
            viewType: VideoViewType.textureView,
          ),
        );

        expect(resolverCalls, 0);
        final creates = recordedCalls
            .where((c) => c.method == 'create')
            .map((c) => Map<String, dynamic>.from(c.arguments as Map))
            .toList();
        expect(creates, hasLength(3));
        expect(creates[0]['sourceType'], 'file');
        expect(creates[0]['uri'], 'file:///tmp/demo.mp4');
        expect(creates[0]['cacheKey'], isNull);

        expect(creates[1]['sourceType'], 'asset');
        expect(creates[1]['asset'], 'assets/demo.mp4');
        expect(creates[1]['package'], 'demo_pkg');

        expect(creates[2]['sourceType'], 'contentUri');
        expect(creates[2]['uri'], 'content://media/external/video/media/99');
      },
    );

    test(
      'isolates error events to matching (playerId, generation) only',
      () async {
        final platform = createPlatform();
        final id1 = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/p1.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        final id2 = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/p2.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );

        final events1 = <VideoEvent>[];
        final errors1 = <Object>[];
        final events2 = <VideoEvent>[];
        final errors2 = <Object>[];

        final sub1 = platform
            .videoEventsFor(id1!)
            .listen(events1.add, onError: errors1.add);
        final sub2 = platform
            .videoEventsFor(id2!)
            .listen(events2.add, onError: errors2.add);
        addTearDown(sub1.cancel);
        addTearDown(sub2.cancel);
        await Future<void>.delayed(Duration.zero);

        // Stale generation ignored
        await emitNativeEvent({
          'type': 'error',
          'playerId': id2,
          'generation': 999,
          'code': 'forbidden',
          'httpStatus': 403,
        });

        // Error only for id1
        await emitNativeEvent({
          'type': 'error',
          'playerId': id1,
          'generation': 1,
          'code': 'forbidden',
          'httpStatus': 403,
        });

        // Normal events for id2
        await emitNativeEvent({
          'type': 'initialized',
          'playerId': id2,
          'generation': 1,
          'durationMs': 10000,
          'width': 1280,
          'height': 720,
          'rotationCorrection': 0,
        });
        await emitNativeEvent({
          'type': 'bufferingUpdate',
          'playerId': id2,
          'generation': 1,
          'ranges': [
            [0, 3000],
            [-50, 100],
            [8000, 6000],
            [7000, 9500],
          ],
        });
        await emitNativeEvent({
          'type': 'isPlayingStateUpdate',
          'playerId': id2,
          'generation': 1,
          'isPlaying': true,
        });
        await emitNativeEvent({
          'type': 'bufferingStart',
          'playerId': id2,
          'generation': 1,
        });
        await emitNativeEvent({
          'type': 'bufferingEnd',
          'playerId': id2,
          'generation': 1,
        });
        await emitNativeEvent({
          'type': 'completed',
          'playerId': id2,
          'generation': 1,
        });
        await Future<void>.delayed(Duration.zero);

        expect(events1, isEmpty);
        expect(errors1, hasLength(1));
        expect(
          errors1.single,
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'forbidden')
              .having((e) => e.message, 'message', '播放被拦截，可尝试外部打开')
              .having(
                (e) => (e.details as Map)['httpStatus'],
                'httpStatus',
                403,
              ),
        );

        expect(errors2, isEmpty);
        expect(events2.map((e) => e.eventType), [
          VideoEventType.initialized,
          VideoEventType.bufferingUpdate,
          VideoEventType.isPlayingStateUpdate,
          VideoEventType.bufferingStart,
          VideoEventType.bufferingEnd,
          VideoEventType.completed,
        ]);
        expect(events2[1].buffered, [
          DurationRange(Duration.zero, const Duration(seconds: 3)),
          DurationRange(
            const Duration(seconds: 7),
            const Duration(milliseconds: 9500),
          ),
        ]);
        expect(events2[2].isPlaying, isTrue);
      },
    );
  });

  group('Controls, texture mapping, account invalidation & VideoPlayerController', () {
    test(
      'separates playerId from textureId and handles controls safely',
      () async {
        final platform = createPlatform();
        final playerId = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/ctrl.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        expect(playerId, 1);

        final view = platform.buildViewWithOptions(
          VideoViewOptions(playerId: playerId!),
        );
        expect(
          view,
          isA<Texture>().having((t) => t.textureId, 'textureId', 107),
        );

        await platform.setMixWithOthers(true);
        expect(
          recordedCalls.where((c) => c.method == 'setMixWithOthers'),
          isEmpty,
        );

        await platform.setPreventsDisplaySleepDuringVideoPlayback(
          playerId,
          false,
        );
        await platform.play(playerId);
        await platform.pause(playerId);
        await platform.seekTo(playerId, const Duration(milliseconds: -50));
        expect(
          await platform.getPosition(playerId),
          const Duration(milliseconds: 1234),
        );
        await platform.setVolume(playerId, 1.8);
        await platform.setVolume(playerId, double.nan);
        await platform.setLooping(playerId, true);
        await platform.setPlaybackSpeed(playerId, 1.5);
        await platform.setPlaybackSpeed(playerId, 0);
        await platform.setPlaybackSpeed(playerId, double.infinity);

        final methods = recordedCalls.map((c) => c.method).toList();
        expect(methods, [
          'create',
          'setPreventsDisplaySleepDuringVideoPlayback',
          'play',
          'pause',
          'seekTo',
          'getPosition',
          'setVolume',
          'setVolume',
          'setLooping',
          'setPlaybackSpeed',
        ]);

        final seekArgs = recordedCalls[4].arguments as Map;
        expect(seekArgs['positionMs'], 0);
        expect(seekArgs['generation'], 1);

        expect((recordedCalls[6].arguments as Map)['volume'], 1.0);
        expect((recordedCalls[7].arguments as Map)['volume'], 0.0);
        expect((recordedCalls[9].arguments as Map)['speed'], 1.5);

        await platform.dispose(playerId);
        await platform.dispose(playerId); // idempotent
        expect(recordedCalls.where((c) => c.method == 'dispose'), hasLength(1));
        expect(
          platform.buildViewWithOptions(VideoViewOptions(playerId: playerId)),
          isA<SizedBox>(),
        );
      },
    );

    test(
      'invalidateAccountSession stops and errors old-account players',
      () async {
        final platform = createPlatform();
        final playerId = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/acct.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );
        final errors = <Object>[];
        final sub = platform
            .videoEventsFor(playerId!)
            .listen((_) {}, onError: errors.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        await platform.invalidateAccountSession();
        await Future<void>.delayed(Duration.zero);

        expect(platform.accountEpoch, 1);
        expect(recordedCalls.last.method, 'invalidateAccount');
        expect((recordedCalls.last.arguments as Map)['accountEpoch'], 1);
        expect(errors, hasLength(1));
        expect(
          errors.single,
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'account_changed')
              .having((e) => e.message, 'message', '账号已切换，请重新加载'),
        );
      },
    );

    testWidgets(
      'integrates end-to-end with VideoPlayerController and VideoPlayer widget',
      timeout: const Timeout(Duration(seconds: 15)),
      (tester) async {
        final platform = createPlatform();
        final previousPlatform = VideoPlayerPlatform.instance;
        VideoPlayerPlatform.instance = platform;
        addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

        final controller = VideoPlayerController.networkUrl(
          Uri.parse('https://img.nga.cn/attachments/mon_202612/e2e.mp4'),
        );

        await tester.runAsync(() async {
          final initFuture = controller.initialize();
          await Future<void>.delayed(Duration.zero);
          await Future<void>.delayed(Duration.zero);

          await emitNativeEvent({
            'type': 'initialized',
            'playerId': 1,
            'generation': 1,
            'durationMs': 8000,
            'width': 1920,
            'height': 1080,
            'rotationCorrection': 0,
          });
          await initFuture;

          expect(controller.value.isInitialized, isTrue);
          expect(controller.value.duration, const Duration(seconds: 8));
          expect(controller.value.size, const Size(1920, 1080));

          // Duplicate initialized is dropped before reaching VideoPlayerController
          await emitNativeEvent({
            'type': 'initialized',
            'playerId': 1,
            'generation': 1,
            'durationMs': 8000,
            'width': 1920,
            'height': 1080,
            'rotationCorrection': 0,
          });
          await Future<void>.delayed(Duration.zero);
        });

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VideoPlayer(controller),
          ),
        );

        final textureFinder = find.byType(Texture);
        expect(textureFinder, findsOneWidget);
        final texture = tester.widget<Texture>(textureFinder);
        expect(texture.textureId, 107);

        await tester.runAsync(() async {
          await controller.dispose();
        });
      },
    );
  });

  group('Gate 2 regressions', () {
    test('Bug 1: init() during in-flight requestResolver fails VideoPlayerController.initialize() instead of hanging', () async {
      final resolveGate = Completer<PlayerRequest>();
      final resolverStarted = Completer<void>();
      final platform = createPlatform(
        requestResolver: (url) {
          if (!resolverStarted.isCompleted) {
            resolverStarted.complete();
          }
          return resolveGate.future;
        },
      );
      final previousPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

      // Prime _lastVideoPlayerPlatform so controller.initialize() does not call init() itself.
      await platform.init();
      recordedCalls.clear();

      final controller = VideoPlayerController.networkUrl(
        Uri.parse('https://img.nga.cn/attachments/mon_202612/bug1a.mp4'),
      );

      final initFuture = controller.initialize();
      await resolverStarted.future;

      // Call init() while createWithOptions() is awaiting _requestResolver
      final resetInitFuture = platform.init();
      resolveGate.complete(
        buildPlayerRequest(
          rawUrl: 'https://img.nga.cn/attachments/mon_202612/bug1a.mp4',
        ),
      );

      await expectLater(
        initFuture.timeout(const Duration(seconds: 2)),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            '播放器已重置，请重新加载',
          ),
        ),
      );
      await resetInitFuture;
      await controller.dispose().timeout(const Duration(seconds: 1));
      expect(recordedCalls.where((c) => c.method == 'create'), isEmpty);
      expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);
    });

    test('Bug 1: init() during in-flight native create rolls back native player and fails initialize() without hanging', () async {
      final nativeCreateStarted = Completer<void>();
      final nativeCreateGate = Completer<Map<String, dynamic>>();
      methodHandler = (call) async {
        if (call.method == 'create') {
          if (!nativeCreateStarted.isCompleted) {
            nativeCreateStarted.complete();
          }
          return nativeCreateGate.future;
        }
        return null;
      };

      final platform = createPlatform();
      final previousPlatform = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = platform;
      addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);

      await platform.init();
      recordedCalls.clear();

      final controller = VideoPlayerController.networkUrl(
        Uri.parse('https://img.nga.cn/attachments/mon_202612/bug1b.mp4'),
      );

      final initFuture = controller.initialize();
      await nativeCreateStarted.future;

      final resetInitFuture = platform.init();
      nativeCreateGate.complete(<String, dynamic>{
        'playerId': 55,
        'textureId': 550,
        'generation': 1,
      });

      await expectLater(
        initFuture.timeout(const Duration(seconds: 2)),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            '播放器已重置，请重新加载',
          ),
        ),
      );
      await resetInitFuture;
      await controller.dispose().timeout(const Duration(seconds: 1));

      final disposeCalls = recordedCalls
          .where((c) => c.method == 'dispose')
          .toList();
      expect(disposeCalls, hasLength(1));
      expect((disposeCalls.single.arguments as Map)['playerId'], 55);
      expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);
    });

    test('Bug 3: queued createWithOptions() detects invalidateAccountSession() that occurred while queued', () async {
      final firstResolveGate = Completer<PlayerRequest>();
      final firstResolveStarted = Completer<void>();
      final resolverCalls = <String>[];

      final platform = createPlatform(
        requestResolver: (url) async {
          resolverCalls.add(url);
          if (url.endsWith('first.mp4')) {
            if (!firstResolveStarted.isCompleted) {
              firstResolveStarted.complete();
            }
            return firstResolveGate.future;
          }
          return buildPlayerRequest(rawUrl: url);
        },
      );

      final firstFuture = platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/first.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );
      await firstResolveStarted.future;

      // Queue second createWithOptions() behind first while accountEpoch is still 0
      final secondFuture = platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/second.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );

      // Switch account while second call is waiting in _lifecycleChain
      await platform.invalidateAccountSession();

      firstResolveGate.complete(
        buildPlayerRequest(
          rawUrl: 'https://img.nga.cn/attachments/mon_202612/first.mp4',
        ),
      );

      final firstId = await firstFuture;
      final secondId = await secondFuture;

      expect(firstId, isNotNull);
      expect(secondId, isNotNull);
      expect(firstId!, lessThan(-1));
      expect(secondId!, lessThan(-1));
      expect(resolverCalls, [
        'https://img.nga.cn/attachments/mon_202612/first.mp4',
      ]);
      expect(recordedCalls.where((c) => c.method == 'create'), isEmpty);

      final secondErrors = <Object>[];
      final sub = platform
          .videoEventsFor(secondId)
          .listen((_) {}, onError: secondErrors.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);

      expect(secondErrors, hasLength(1));
      expect(
        secondErrors.single,
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'account_changed')
            .having((e) => e.message, 'message', '账号已切换，请重新加载'),
      );
    });

    test(
      'Bug 6: buffered early error before onListen suppresses spurious prepare',
      () async {
        final platform = createPlatform();
        final playerId = await platform.createWithOptions(
          VideoCreationOptions(
            dataSource: DataSource(
              sourceType: DataSourceType.network,
              uri: 'https://img.nga.cn/attachments/mon_202612/early_err.mp4',
            ),
            viewType: VideoViewType.textureView,
          ),
        );

        await emitNativeEvent({
          'type': 'error',
          'playerId': playerId,
          'generation': 1,
          'code': 'forbidden',
          'httpStatus': 403,
        });

        final errors = <Object>[];
        final sub = platform
            .videoEventsFor(playerId!)
            .listen((_) {}, onError: errors.add);
        addTearDown(sub.cancel);
        await Future<void>.delayed(Duration.zero);

        expect(errors, hasLength(1));
        expect(
          errors.single,
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'forbidden')
              .having((e) => e.message, 'message', '播放被拦截，可尝试外部打开'),
        );
        expect(recordedCalls.where((c) => c.method == 'prepare'), isEmpty);
      },
    );

    test('Bug 7: non-finite numeric fields in native events never throw UnsupportedError', () async {
      final platform = createPlatform();
      final playerId = await platform.createWithOptions(
        VideoCreationOptions(
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: 'https://img.nga.cn/attachments/mon_202612/nan.mp4',
          ),
          viewType: VideoViewType.textureView,
        ),
      );

      final events = <VideoEvent>[];
      final errors = <Object>[];
      final sub = platform
          .videoEventsFor(playerId!)
          .listen(events.add, onError: errors.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);

      // Non-finite playerId / generation ignored safely
      await emitNativeEvent({
        'type': 'initialized',
        'playerId': double.nan,
        'generation': double.infinity,
        'durationMs': 1000,
      });

      // Non-finite payload fields sanitized to safe defaults
      await emitNativeEvent({
        'type': 'initialized',
        'playerId': playerId,
        'generation': 1,
        'durationMs': double.nan,
        'width': double.infinity,
        'height': double.negativeInfinity,
        'rotationCorrection': double.infinity,
      });
      await emitNativeEvent({
        'type': 'bufferingUpdate',
        'playerId': playerId,
        'generation': 1,
        'ranges': [
          [double.nan, 100],
          [0, double.infinity],
          [100.0, 500.0],
        ],
      });
      await emitNativeEvent({
        'type': 'error',
        'playerId': playerId,
        'generation': 1,
        'code': 'network',
        'httpStatus': double.nan,
      });
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(2));
      expect(events[0].eventType, VideoEventType.initialized);
      expect(events[0].duration, Duration.zero);
      expect(events[0].size, Size.zero);
      expect(events[0].rotationCorrection, 0);

      expect(events[1].eventType, VideoEventType.bufferingUpdate);
      expect(events[1].buffered, [
        DurationRange(
          const Duration(milliseconds: 100),
          const Duration(milliseconds: 500),
        ),
      ]);

      expect(errors, hasLength(1));
      expect(
        errors.single,
        isA<PlatformException>()
            .having((e) => e.code, 'code', 'network')
            .having((e) => e.message, 'message', '网络异常，加载失败'),
      );
    });
  });
}
