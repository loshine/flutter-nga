import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show PlatformException, StandardMessageCodec;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/data/entity/bilibili_play_source.dart';
import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/apple_video_controls.dart';
import 'package:flutter_nga/ui/widget/bilibili_embed_player.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';
import 'package:flutter_nga/ui/widget/material_expressive_video_controls.dart';
import 'package:flutter_nga/ui/widget/nga_bilibili_button.dart';
import 'package:flutter_nga/ui/widget/nga_bilibili_video.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/route_observer.dart';

class _FakePlayerRecord {
  _FakePlayerRecord({
    required this.id,
    required this.uri,
    required this.controller,
  });

  final int id;
  final String uri;
  final StreamController<VideoEvent> controller;
  bool looping = false;
  double volume = 1.0;
  bool isPlaying = false;
  int playCalls = 0;
  int pauseCalls = 0;
  bool disposed = false;
  Duration position = Duration.zero;
  double playbackSpeed = 1.0;
}

class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  int _nextId = 1;
  bool shouldFailCreate = false;
  Object? createError;
  Object? playError;
  Completer<void>? initGate;
  Completer<void>? pauseGate;
  Completer<void>? seekGate;
  bool mixWithOthers = false;
  final seeks = <Duration>[];

  @override
  Future<void> setMixWithOthers(bool mix) async {
    mixWithOthers = mix;
  }

  Size videoSize = const Size(640, 360);
  Duration videoDuration = const Duration(seconds: 10);
  final Map<int, _FakePlayerRecord> players = {};

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) async {
    if (shouldFailCreate) {
      throw createError ?? Exception('mock create failure');
    }
    final id = _nextId++;
    final gate = initGate;
    late final StreamController<VideoEvent> streamController;
    streamController = StreamController<VideoEvent>.broadcast(
      onListen: () {
        Future<void> emitInit() async {
          if (gate != null) {
            await gate.future;
          }
          if (!streamController.isClosed) {
            streamController.add(
              VideoEvent(
                eventType: VideoEventType.initialized,
                duration: videoDuration,
                size: videoSize,
              ),
            );
          }
        }

        unawaited(Future<void>.microtask(emitInit));
      },
    );
    final record = _FakePlayerRecord(
      id: id,
      uri: dataSource.uri ?? '',
      controller: streamController,
    );
    players[id] = record;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    return players[playerId]!.controller.stream;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    players[playerId]?.looping = looping;
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    players[playerId]?.volume = volume;
  }

  @override
  Future<void> play(int playerId) async {
    if (playError != null) {
      throw playError!;
    }
    final record = players[playerId];
    if (record == null) return;
    record.isPlaying = true;
    record.playCalls++;
  }

  @override
  Future<void> pause(int playerId) async {
    final record = players[playerId];
    if (record == null) return;
    record.isPlaying = false;
    record.pauseCalls++;
    await pauseGate?.future;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    await seekGate?.future;
    players[playerId]?.position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    return players[playerId]?.position ?? Duration.zero;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    players[playerId]?.playbackSpeed = speed;
  }

  @override
  Future<void> dispose(int playerId) async {
    final record = players[playerId];
    if (record == null) return;
    record.disposed = true;
    record.isPlaying = false;
    await record.controller.close();
  }

  @override
  Widget buildView(int playerId) {
    return SizedBox.expand(key: Key('fake_video_view_$playerId'));
  }

  Future<void> disposeAll() async {
    for (final record in players.values) {
      if (!record.controller.isClosed) {
        await record.controller.close();
      }
    }
  }
}

class _FakeBilibiliRepository implements BilibiliRepository {
  Object? error;
  Completer<void>? gate;
  String title = '视频标题';
  final refreshes = <bool>[];

  @override
  Future<BilibiliVideoRef> resolveRef(BilibiliVideoRef ref) async => ref;

  @override
  Future<BilibiliPlaySource> resolvePlaySource(
    BilibiliVideoRef ref, {
    bool refresh = false,
  }) async {
    refreshes.add(refresh);
    await gate?.future;
    if (error != null) throw error!;
    return BilibiliPlaySource(
      bvid: 'BV1GJ411x7h7',
      cid: 1,
      title: title,
      ownerName: 'UP 主',
      coverUrl: '',
      quality: 64,
      url: 'https://cdn.bilivideo.com/${refreshes.length}.mp4',
      expiresAt: DateTime(2030),
    );
  }
}

Widget _wrapApp(Widget child) {
  return ProviderScope(
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  late VideoPlayerPlatform originalPlatform;
  late _FakeVideoPlayerPlatform fakePlatform;

  setUp(() {
    originalPlatform = VideoPlayerPlatform.instance;
    fakePlatform = _FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = fakePlatform;
  });

  tearDown(() async {
    await fakePlatform.disposeAll();
    VideoPlayerPlatform.instance = originalPlatform;
  });

  group('resolveNgaVideoBoxSize', () {
    test('respects landscape ratio and clamps tall portrait videos', () {
      final landscape = resolveNgaVideoBoxSize(
        maxWidth: 400,
        aspectRatio: 16 / 9,
      );
      expect(landscape.width, 400);
      expect(landscape.height, closeTo(225, 0.5));

      final portrait = resolveNgaVideoBoxSize(
        maxWidth: 400,
        aspectRatio: 9 / 16,
        maxHeight: 420,
      );
      expect(portrait.height, 420);
      expect(portrait.width, closeTo(236.25, 0.5));
    });
  });

  group('playback lifecycle', () {
    Future<void> pump(WidgetTester t) async {
      for (int i = 0; i < 4; i++) {
        await t.pump();
      }
    }

    Future<void> flushDispose(WidgetTester t) async {
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await pump(t);
    }

    Future<_FakePlayerRecord> start(
      WidgetTester t, {
      bool standard = false,
      bool apple = false,
      NgaVideoPlayMode? mode,
      double width = 360,
    }) async {
      final resolvedMode =
          mode ??
          (standard
              ? NgaVideoPlayMode.standardPlayer
              : NgaVideoPlayMode.autoplayOnce);
      await t.pumpWidget(
        ProviderScope(
          child: AppDesignStyleScope(
            style: apple ? AppDesignStyle.apple : AppDesignStyle.material,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: width,
                    child: NgaVideoPlayer(
                      url: 'https://example.com/file.mp.mp4',
                      mode: resolvedMode,
                      platformSupportedOverride: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await pump(t);
      if (resolvedMode == NgaVideoPlayMode.standardPlayer) {
        await t.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(t);
      }
      return fakePlatform.players.values.single;
    }

    Future<void> stop(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await pump(t);
    }

    final replay = find.byKey(const Key('nga_video_replay_button'));
    final play = find.byKey(const Key('m3_video_play_pause_button'));
    final end = VideoEvent(eventType: VideoEventType.completed);

    testWidgets('Android replay rebuilds player without native end seek', (
      t,
    ) async {
      var current = await start(t);
      // autoplayOnce 允许用户展开后解除静音，因此不设置永久 mixWithOthers，
      // 静音起播靠原生按 volume > 0 动态门控音频焦点。
      expect(fakePlatform.mixWithOthers, isFalse);
      for (final button in [replay, play]) {
        current.controller.add(end);
        await pump(t);
        expect(current.isPlaying, isFalse);
        expect(fakePlatform.seeks, isNot(contains(fakePlatform.videoDuration)));
        expect(find.byTooltip('重播'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(LoadingIndicator), findsNothing);
        await t.tap(button);
        await pump(t);
        await flushDispose(t);
        expect(current.disposed, isTrue);
        current = fakePlatform.players.values.last;
        expect(current.isPlaying, isTrue);
        expect(current.position, Duration.zero);
        expect(current.volume, 0.0);
      }
      expect(fakePlatform.players.length, 3);
      expect(fakePlatform.seeks, isEmpty);
      await stop(t);
    });

    testWidgets('Android replay preserves volume and playback speed', (
      t,
    ) async {
      final first = await start(t, standard: true);
      final chewie = t.widget<Chewie>(find.byType(Chewie));
      await chewie.controller.videoPlayerController.setPlaybackSpeed(1.5);
      await pump(t);
      first.controller.add(end);
      await pump(t);
      await t.tap(play);
      await pump(t);
      await flushDispose(t);
      expect(first.disposed, isTrue);
      final replayed = fakePlatform.players.values.last;
      expect(replayed.isPlaying, isTrue);
      expect(replayed.volume, 1.0);
      expect(replayed.playbackSpeed, 1.5);
      await stop(t);
    });

    testWidgets(
      'Android seek backward after completion rebuilds player paused at target',
      (t) async {
        final first = await start(t, standard: true);
        first.controller.add(end);
        await pump(t);
        final slider = find.byKey(
          const Key('m3_video_controls_progress_slider'),
        );
        await t.tapAt(t.getRect(slider).center);
        await pump(t);
        await flushDispose(t);
        expect(first.disposed, isTrue);
        final reloaded = fakePlatform.players.values.last;
        expect(reloaded.isPlaying, isFalse);
        expect(reloaded.position.inSeconds, inInclusiveRange(4, 6));
        await stop(t);
      },
    );

    testWidgets('Android fullscreen replay exits fullscreen and rebuilds', (
      t,
    ) async {
      final first = await start(t, standard: true);
      await t.tap(find.byTooltip('全屏播放'));
      await t.pumpAndSettle();
      first.controller.add(end);
      await pump(t);
      await t.tap(play.last);
      await t.pumpAndSettle();
      await flushDispose(t);
      expect(t.takeException(), isNull);
      expect(fakePlatform.players.length, 2);
      expect(fakePlatform.players.values.last.isPlaying, isTrue);
      expect(first.disposed, isTrue);
      expect(find.byType(Chewie), findsOneWidget);
      await stop(t);
    });

    testWidgets(
      'completed video shows replay even with a pending buffer event',
      (t) async {
        final p = await start(t, standard: true);
        expect(fakePlatform.mixWithOthers, isFalse);
        p.controller.add(end);
        p.controller.add(VideoEvent(eventType: VideoEventType.bufferingStart));
        await pump(t);
        expect(find.byIcon(Icons.replay_rounded), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(LoadingIndicator), findsNothing);
        await stop(t);
      },
    );

    testWidgets('late pause after replay', (t) async {
      final p = await start(t);
      p.position = const Duration(milliseconds: 9950);
      await t.pump(const Duration(milliseconds: 110));
      await pump(t);
      fakePlatform.pauseGate = Completer<void>();
      p.controller.add(end);
      await pump(t);
      await t.tap(replay);
      await pump(t);
      final current = fakePlatform.players.values.last;
      expect(current.position, Duration.zero);
      fakePlatform.pauseGate!.complete();
      await pump(t);
      expect(current.position, Duration.zero);
      expect(current.isPlaying, isTrue);
      await stop(t);
    });
    testWidgets('push route while playing', (t) async {
      final p = await start(t, standard: true);
      final nav = Navigator.of(t.element(find.byType(Chewie)));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('other page')),
        ),
      );
      await t.pumpAndSettle();
      expect(p.isPlaying, isFalse);
      nav.pop();
      await t.pumpAndSettle();
      await stop(t);
    });
    testWidgets('opening speed bottom sheet does not pause inline playback', (
      t,
    ) async {
      final p = await start(t, standard: true);
      expect(p.isPlaying, isTrue);

      await t.tap(find.text('1x'));
      await t.pumpAndSettle();
      expect(p.isPlaying, isTrue);

      await t.tap(find.text('1.5x'));
      await t.pumpAndSettle();
      expect(p.playbackSpeed, 1.5);
      expect(p.isPlaying, isTrue);
      await stop(t);
    });
    testWidgets('autoplayLoop resumes after returning from pushed page', (
      t,
    ) async {
      final p = await start(t, mode: NgaVideoPlayMode.autoplayLoop);
      expect(p.isPlaying, isTrue);

      final nav = Navigator.of(t.element(find.byType(NgaVideoPlayer)));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('other page')),
        ),
      );
      await t.pumpAndSettle();
      expect(p.isPlaying, isFalse);

      nav.pop();
      await t.pumpAndSettle();
      expect(p.isPlaying, isTrue);
      await stop(t);
    });
    testWidgets('apple compact', (t) async {
      fakePlatform.videoSize = const Size(300, 100);
      final p = await start(t, apple: true, width: 320);
      p.controller.add(end);
      await pump(t);
      await t.tap(replay);
      await pump(t);
      expect(t.takeException(), isNull);
      expect(
        find.byKey(const Key('apple_video_play_pause_button')),
        findsOneWidget,
      );
      await stop(t);
    });
    testWidgets('pauseAll during Android replay init', (t) async {
      final p = await start(t);
      p.controller.add(end);
      await pump(t);
      fakePlatform.initGate = Completer<void>();
      await t.tap(replay);
      await pump(t);
      final scope = ProviderScope.containerOf(
        t.element(find.byType(NgaVideoPlayer)),
        listen: false,
      );
      scope.read(inlineVideoPlaybackProvider.notifier).pauseAll();
      await pump(t);
      fakePlatform.initGate!.complete();
      await pump(t);
      expect(fakePlatform.players.values.last.isPlaying, isFalse);
      await stop(t);
    });
    testWidgets('pauseAll during non-Android replay seek', (t) async {
      final p = await start(t);
      p.controller.add(end);
      await pump(t);
      fakePlatform.seekGate = Completer<void>();
      await t.tap(replay);
      await pump(t);
      final scope = ProviderScope.containerOf(
        t.element(find.byType(Chewie)),
        listen: false,
      );
      scope.read(inlineVideoPlaybackProvider.notifier).pauseAll();
      await pump(t);
      fakePlatform.seekGate!.complete();
      await pump(t);
      expect(p.isPlaying, isFalse);
      await stop(t);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    testWidgets('standard scroll', (t) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            controller: c,
            child: const Column(
              children: [
                SizedBox(
                  width: 320,
                  child: NgaVideoPlayer(
                    url: 'https://example.com/a.mp4',
                    platformSupportedOverride: true,
                  ),
                ),
                SizedBox(height: 1500),
              ],
            ),
          ),
        ),
      );
      await pump(t);
      await t.tap(find.byKey(const Key('nga_video_poster_surface')));
      await pump(t);
      final p = fakePlatform.players.values.single;
      c.jumpTo(800);
      await pump(t);
      expect(p.isPlaying, isFalse);
      c.jumpTo(0);
      await pump(t);
      expect(p.isPlaying, isTrue);
      await stop(t);
    });
    testWidgets('seek to end while playing', (t) async {
      final p = await start(t, standard: true);
      final slider = find.byKey(const Key('m3_video_controls_progress_slider'));
      final r = t.getRect(slider);
      final gesture = await t.startGesture(r.center);
      await gesture.moveBy(Offset(50, 0));
      await pump(t);
      await gesture.moveBy(Offset(300, 0));
      await pump(t);
      await gesture.up();
      await pump(t);
      expect(p.isPlaying, isFalse);
      expect(p.playCalls, 1);
      expect(find.byTooltip('重播'), findsOneWidget);
      await stop(t);
    });
    testWidgets('ordinary video dispose during scrolling ListView', (t) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        _wrapApp(
          ListView(
            controller: c,
            children: const [
              NgaVideoPlayer(
                url: 'https://example.com/a.mp4',
                platformSupportedOverride: true,
              ),
              SizedBox(height: 2200),
            ],
          ),
        ),
      );
      await pump(t);
      await t.tap(find.byKey(const Key('nga_video_poster_surface')));
      await pump(t);
      final p = fakePlatform.players.values.single;
      c.jumpTo(1600);
      await pump(t);
      await flushDispose(t);
      expect(t.takeException(), isNull);
      expect(p.disposed, isTrue);
      await stop(t);
    });
    testWidgets(
      'tapping blank area toggles controls visibility when paused or completed',
      (t) async {
        final p = await start(t, standard: true);
        final chewieRect = t.getRect(find.byType(Chewie));
        final blankPoint = chewieRect.centerLeft + const Offset(20, 0);

        double controlsOpacity() =>
            t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;

        // 暂停态点击空白处隐藏，期间缓冲事件不应意外重新唤出，再点恢复显示。
        await t.tap(play);
        await pump(t);
        expect(p.isPlaying, isFalse);
        expect(controlsOpacity(), 1.0);

        await t.tapAt(blankPoint);
        await pump(t);
        expect(controlsOpacity(), 0.0);

        p.controller.add(VideoEvent(eventType: VideoEventType.bufferingStart));
        p.controller.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
        await pump(t);
        expect(controlsOpacity(), 0.0);

        await t.tapAt(blankPoint);
        await pump(t);
        expect(controlsOpacity(), 1.0);

        // 播放至结束时控制栏自动显示，随后点击空白处同样可隐藏与再显示。
        await t.tap(play);
        await pump(t);
        await t.tapAt(blankPoint);
        await pump(t);
        expect(controlsOpacity(), 0.0);

        p.controller.add(end);
        await pump(t);
        expect(controlsOpacity(), 1.0);

        await t.tapAt(blankPoint);
        await pump(t);
        expect(controlsOpacity(), 0.0);

        await t.tapAt(blankPoint);
        await pump(t);
        expect(controlsOpacity(), 1.0);

        await stop(t);
      },
    );

    testWidgets('fullscreen error retry', (t) async {
      final p = await start(t, standard: true);
      await t.tap(find.byTooltip('全屏播放'));
      await t.pumpAndSettle();
      expect(p.isPlaying, isTrue);
      p.controller.addError(
        PlatformException(code: 'err', message: 'fake error'),
      );
      await pump(t);
      await t.tap(find.text('重试').last);
      await pump(t);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('重试'), findsNothing);
      expect(find.byType(Chewie), findsOneWidget);
      expect(fakePlatform.players.length, 2);
      expect(fakePlatform.players.values.last.isPlaying, isTrue);
      await stop(t);
    });
  });

  group('NgaBilibiliVideo', () {
    final video = BilibiliVideoRef.tryParse(
      'https://www.bilibili.com/video/BV1GJ411x7h7',
    )!;
    final poster = find.byKey(const Key('nga_video_poster_surface'));
    late _FakeBilibiliRepository repository;
    late List<Uri> opened;

    setUp(() {
      repository = _FakeBilibiliRepository();
      opened = [];
    });

    Future<void> pump(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump();
      }
    }

    Future<void> build(WidgetTester t) async {
      await t.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            child: NgaBilibiliVideo(
              video: video,
              repository: repository,
              embedBuilder: (onRetry) =>
                  TextButton(onPressed: onRetry, child: const Text('外链播放器')),
              onOpenExternal: (uri) async {
                opened.add(uri);
                return true;
              },
            ),
          ),
        ),
      );
      await pump(t);
    }

    Future<void> stop(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await pump(t);
    }

    testWidgets('点击前不请求，点击后用内置播放器播放并显示标题和 UP 主', (t) async {
      await build(t);
      expect(repository.refreshes, isEmpty);
      expect(find.textContaining('www.bilibili.com/video/'), findsOneWidget);

      await t.tap(poster);
      await pump(t);
      expect(repository.refreshes, [false]);
      final player = fakePlatform.players.values.single;
      expect(player.uri, 'https://cdn.bilivideo.com/1.mp4');
      expect(player.isPlaying, isTrue);
      expect(find.text('UP 主 · 视频标题'), findsOneWidget);
      expect(find.text('外链播放器'), findsNothing);
      await stop(t);
    });

    testWidgets('取不到地址时换成外链播放器，重试回到内置播放器', (t) async {
      repository.error = const BilibiliUnavailableException('不可用');
      await build(t);
      await t.tap(poster);
      await pump(t);
      expect(find.text('外链播放器'), findsOneWidget);
      expect(poster, findsNothing);
      expect(fakePlatform.players, isEmpty);

      repository.error = null;
      await t.tap(find.text('外链播放器'));
      await pump(t);
      await t.tap(poster);
      await pump(t);
      expect(fakePlatform.players.values.single.isPlaying, isTrue);
      await stop(t);
    });

    testWidgets('取地址期间改看其他视频，失败后停在封面，不抢回播放', (t) async {
      final gate = repository.gate = Completer<void>();
      repository.error = const BilibiliUnavailableException('不可用');
      await build(t);
      await t.tap(poster);
      await pump(t);
      final container = ProviderScope.containerOf(
        t.element(find.byType(NgaBilibiliVideo)),
      );
      container
          .read(inlineVideoPlaybackProvider.notifier)
          .activateAudibleVideo('other_video');
      gate.complete();
      await pump(t);
      expect(find.text('外链播放器'), findsNothing);
      expect(poster, findsOneWidget);

      await t.tap(poster);
      await pump(t);
      expect(find.text('外链播放器'), findsOneWidget);
      await stop(t);
    });

    testWidgets('地址失效后重试会换新地址，并从原进度继续', (t) async {
      await build(t);
      await t.tap(poster);
      await pump(t);
      final first = fakePlatform.players.values.single;
      first.position = const Duration(seconds: 4);
      await t.pump(const Duration(milliseconds: 600));
      await pump(t);
      first.controller.addError(
        PlatformException(code: 'forbidden', message: '地址已失效'),
      );
      await pump(t);
      await t.tap(find.text('重试').last);
      await pump(t);
      expect(repository.refreshes, [false, true]);
      expect(
        fakePlatform.players.values.last.uri,
        'https://cdn.bilivideo.com/2.mp4',
      );
      expect(fakePlatform.seeks, contains(const Duration(seconds: 4)));
      await stop(t);
    });

    testWidgets('不提供下载，跳转打开视频页', (t) async {
      await build(t);
      await t.tap(find.byTooltip('更多操作'));
      await t.pumpAndSettle();
      expect(find.text('下载'), findsNothing);
      await t.tap(find.text('使用外部浏览器打开'));
      await t.pumpAndSettle();
      await t.tap(find.text('在 B 站打开'));
      await t.pumpAndSettle();
      expect(opened, [Uri.parse(video.pageUrl), Uri.parse(video.pageUrl)]);
      await stop(t);
    });

    testWidgets('长标题换行后完整显示，按内容测量时不会撑宽', (t) async {
      repository.title = '很长的视频标题' * 12;
      final player = NgaBilibiliVideo(video: video, repository: repository);
      Future<void> check(Widget child, double maxWidth) async {
        await t.pumpWidget(_wrapApp(SingleChildScrollView(child: child)));
        await pump(t);
        await t.tap(poster);
        await pump(t);
        final title = find.text('UP 主 · ${repository.title}');
        final paragraph = t.renderObject<RenderParagraph>(
          find.descendant(of: title, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(paragraph.size.height, greaterThan(40));
        expect(
          t.getSize(find.byType(NgaBilibiliVideo)).width,
          lessThanOrEqualTo(maxWidth),
        );
        expect(t.takeException(), isNull);
        await stop(t);
      }

      await check(SizedBox(width: 360, child: player), 360);
      await check(IntrinsicWidth(child: player), 320);
      await check(UnconstrainedBox(child: player), 320);
    });

    testWidgets('放在表格里不会排版异常', (t) async {
      await t.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: NgaHtml(
              "<table><tr><td><nga_bilibili "
              "src='https://www.bilibili.com/video/BV1GJ411x7h7'>"
              '</nga_bilibili></td><td>右侧文字</td></tr></table>',
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(NgaBilibiliVideo), findsOneWidget);
      await stop(t);
    });

    testWidgets('链接旁的按钮打开弹窗并直接播放，关闭后停止', (t) async {
      await t.pumpWidget(
        _wrapApp(NgaBilibiliButton(video: video, repository: repository)),
      );
      await pump(t);
      expect(repository.refreshes, isEmpty);

      await t.tap(find.bySemanticsLabel('播放视频'));
      await pump(t);
      await t.pump(const Duration(milliseconds: 500));
      await pump(t);
      expect(repository.refreshes, [false]);
      expect(fakePlatform.players.values.single.isPlaying, isTrue);
      expect(find.text('UP 主 · 视频标题'), findsOneWidget);

      Navigator.of(t.element(find.byType(NgaBilibiliVideo))).pop();
      await pump(t);
      await t.pump(const Duration(milliseconds: 500));
      await pump(t);
      expect(find.byType(NgaBilibiliVideo), findsNothing);
      // 释放播放器要等真实的事件循环。
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await pump(t);
      expect(fakePlatform.players.values.single.disposed, isTrue);
      await stop(t);
    });

    testWidgets('正文里的 B 站链接后面显示播放按钮', (t) async {
      await t.pumpWidget(
        _wrapApp(
          NgaHtml(
            NgaContentParser.parse(
              '[url=https://www.bilibili.com/video/BV1GJ411x7h7]视频[/url]',
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.widget<NgaBilibiliButton>(find.byType(NgaBilibiliButton)).video,
        video,
      );
    });

    test('外链播放器只允许停留在官方播放页', () {
      for (final url in [
        'https://player.bilibili.com/player.html?bvid=BV1GJ411x7h7',
        'https://www.bilibili.com/blackboard/webplayer/mbplayer.html?p=1',
      ]) {
        expect(isBilibiliEmbedUrl(url), isTrue, reason: url);
      }
      for (final url in [
        'https://www.bilibili.com/video/BV1GJ411x7h7',
        'http://player.bilibili.com/player.html',
        'https://player.bilibili.com.evil.com/player.html',
        'bilibili://video/1',
        'about:blank',
      ]) {
        expect(isBilibiliEmbedUrl(url), isFalse, reason: url);
      }
    });
  });

  group('NgaVideoPlayer', () {
    testWidgets(
      'mode 1 (autoplayLoop): auto-plays muted & looping in viewport and pauses when scrolled out',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              controller: scrollController,
              child: const Column(
                children: [
                  SizedBox(height: 1200),
                  NgaVideoPlayer(
                    url: 'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4',
                    mode: NgaVideoPlayMode.autoplayLoop,
                    platformSupportedOverride: true,
                  ),
                  SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // 初始在视口之外：不应创建解码器
        expect(fakePlatform.players, isEmpty);

        // 滚动使视频进入视口
        scrollController.jumpTo(1100);
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(fakePlatform.players.length, 1);
        final player = fakePlatform.players.values.single;
        expect(player.volume, 0.0);
        expect(player.looping, isTrue);
        expect(player.isPlaying, isTrue);
        expect(find.byType(VideoPlayer), findsOneWidget);
        expect(find.byType(Chewie), findsNothing);

        // 滚出视口后自动暂停
        scrollController.jumpTo(0);
        await tester.pump();
        await tester.pump();
        expect(player.isPlaying, isFalse);
        expect(player.pauseCalls, greaterThanOrEqualTo(1));

        // 再次滚入视口自动恢复播放
        scrollController.jumpTo(1100);
        await tester.pump();
        await tester.pump();
        expect(player.isPlaying, isTrue);

        // 点击无控制条循环动图：不弹出 Chewie 控制条，但呼出轻量暂停按钮（2.5s 自动收起）
        expect(
          find.byKey(const Key('nga_video_loop_toggle_button')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('nga_video_chromeless_surface')));
        await tester.pump();
        expect(find.byType(Chewie), findsNothing);
        expect(
          find.byKey(const Key('nga_video_loop_toggle_button')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
        expect(player.isPlaying, isTrue);

        // 点击暂停按钮：暂停循环播放，按钮变为播放提示，且滚出再滚回尊重用户暂停
        await tester.tap(find.byKey(const Key('nga_video_loop_toggle_button')));
        await tester.pump();
        expect(player.isPlaying, isFalse);
        expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

        scrollController.jumpTo(0);
        await tester.pump();
        await tester.pump();
        scrollController.jumpTo(1100);
        await tester.pump();
        await tester.pump();
        expect(player.isPlaying, isFalse);

        // 暂停态再次点击按钮或画面：恢复循环播放并收起按钮
        await tester.tap(find.byKey(const Key('nga_video_loop_toggle_button')));
        await tester.pump();
        expect(find.byType(Chewie), findsNothing);
        expect(player.isPlaying, isTrue);
        expect(
          find.byKey(const Key('nga_video_loop_toggle_button')),
          findsNothing,
        );

        // 呼出暂停按钮后不操作，2.5 秒自动收起
        await tester.tap(find.byKey(const Key('nga_video_chromeless_surface')));
        await tester.pump();
        expect(
          find.byKey(const Key('nga_video_loop_toggle_button')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 2600));
        await tester.pump();
        expect(
          find.byKey(const Key('nga_video_loop_toggle_button')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'mode 1 (autoplayOnce): plays muted once in viewport, tap upgrades to persistent Chewie controls for pause/resume/seek',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(
              child: NgaVideoPlayer(
                url: 'https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4',
                mode: NgaVideoPlayMode.autoplayOnce,
                platformSupportedOverride: true,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(fakePlatform.players.length, 1);
        final player = fakePlatform.players.values.single;
        expect(player.volume, 0.0);
        expect(player.looping, isFalse);
        expect(player.isPlaying, isTrue);
        expect(find.byType(Chewie), findsNothing);

        // 点击无控制条视频，升级为常驻 Chewie 控制条
        await tester.tap(find.byKey(const Key('nga_video_chromeless_surface')));
        await tester.pump();
        expect(find.byType(Chewie), findsOneWidget);

        // 暂停后控制条保持存在，支持自由调整进度与继续播放
        final chewieWidget = tester.widget<Chewie>(find.byType(Chewie));
        final vpc = chewieWidget.controller.videoPlayerController;
        await vpc.pause();
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(find.byType(Chewie), findsOneWidget);
        expect(player.isPlaying, isFalse);

        await vpc.seekTo(const Duration(seconds: 4));
        expect(player.position, const Duration(seconds: 4));

        await vpc.play();
        await tester.pump();
        expect(player.isPlaying, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'switches Chewie controls between Material and Cupertino with AppDesignStyleScope',
      (tester) async {
        final styleNotifier = ValueNotifier<AppDesignStyle>(
          AppDesignStyle.material,
        );
        addTearDown(styleNotifier.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: ValueListenableBuilder<AppDesignStyle>(
              valueListenable: styleNotifier,
              builder: (context, style, _) {
                return AppDesignStyleScope(
                  style: style,
                  nativeLiquidGlassSupported: false,
                  macTitlebarInset: 0,
                  child: const MaterialApp(
                    home: Scaffold(
                      body: SingleChildScrollView(
                        child: NgaVideoPlayer(
                          url: 'https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4',
                          mode: NgaVideoPlayMode.standardPlayer,
                          platformSupportedOverride: true,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final materialChewie = tester.widget<Chewie>(find.byType(Chewie));
        expect(
          materialChewie.controller.customControls,
          isA<MaterialExpressiveVideoControls>(),
        );
        expect(
          find.byKey(const Key('m3_video_controls_center_actions')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('m3_video_controls_progress_slider')),
          findsOneWidget,
        );

        // 播放中主按钮为圆角方形 (16)，点击暂停后外层 ClipRRect 变形为圆形 (28)，
        // 且内层 InkWell 位于 ClipRRect 内且未固化静态 borderRadius，避免水波纹停留在旧形状
        final videoPlaySurface = find.byKey(
          const Key('m3_video_play_pause_button_surface'),
        );
        expect(
          tester.widget<ClipRRect>(videoPlaySurface).borderRadius,
          BorderRadius.circular(16),
        );
        final videoInkWell = tester.widget<InkWell>(
          find.descendant(of: videoPlaySurface, matching: find.byType(InkWell)),
        );
        expect(videoInkWell.borderRadius, isNull);
        expect(videoInkWell.customBorder, isNull);

        await tester.tap(find.byKey(const Key('m3_video_play_pause_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          tester.widget<ClipRRect>(videoPlaySurface).borderRadius,
          BorderRadius.circular(28),
        );

        // 运行时切为 Apple 风格：保留同一视频播放器，控制栏切为双行 AppleVideoControls
        styleNotifier.value = AppDesignStyle.apple;
        await tester.pump();
        await tester.pump();

        expect(fakePlatform.players.length, 1);
        final appleChewie = tester.widget<Chewie>(find.byType(Chewie));
        expect(
          appleChewie.controller.customControls,
          isA<AppleVideoControls>(),
        );
        expect(
          find.byKey(const Key('apple_video_controls_action_row')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('apple_video_controls_progress_row')),
          findsOneWidget,
        );
        // 第二行位于第一行下方
        final actionRowRect = tester.getRect(
          find.byKey(const Key('apple_video_controls_action_row')),
        );
        final progressRowRect = tester.getRect(
          find.byKey(const Key('apple_video_controls_progress_row')),
        );
        expect(progressRowRect.top, greaterThanOrEqualTo(actionRowRect.bottom));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'mode 2 (standardPlayer): stays idle with poster until tapped, then opens Chewie with sound',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(
              child: NgaVideoPlayer(
                url: 'https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4',
                mode: NgaVideoPlayMode.standardPlayer,
                platformSupportedOverride: true,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // 标准播放器模式不会自动初始化播放
        expect(fakePlatform.players, isEmpty);
        expect(
          find.byKey(const Key('nga_video_poster_surface')),
          findsOneWidget,
        );
        expect(find.byType(Chewie), findsNothing);

        // 点击封面播放
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(fakePlatform.players.length, 1);
        final player = fakePlatform.players.values.single;
        expect(player.volume, 1.0);
        expect(player.looping, isFalse);
        expect(player.isPlaying, isTrue);
        expect(find.byType(Chewie), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'Linux fallback: does not initialize video player and opens externally on tap',
      (tester) async {
        Uri? openedUri;
        await tester.pumpWidget(
          _wrapApp(
            NgaVideoPlayer(
              url: 'https://example.com/demo.mp4',
              mode: NgaVideoPlayMode.standardPlayer,
              isExternal: true,
              platformSupportedOverride: false,
              onOpenExternal: (uri) async {
                openedUri = uri;
                return true;
              },
            ),
          ),
        );
        await tester.pump();

        expect(fakePlatform.players, isEmpty);
        expect(
          find.byKey(const Key('nga_video_linux_fallback_card')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('nga_video_linux_fallback_card')),
        );
        await tester.pump();

        expect(openedUri, Uri.parse('https://example.com/demo.mp4'));
        expect(fakePlatform.players, isEmpty);
      },
    );

    testWidgets(
      'Linux fallback renders Apple style card without InkWell ripple when Apple design is active',
      (tester) async {
        Uri? openedUri;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData(useMaterial3: true),
              home: AppDesignStyleScope(
                style: AppDesignStyle.apple,
                nativeLiquidGlassSupported: false,
                macTitlebarInset: 0,
                child: Scaffold(
                  body: NgaVideoPlayer(
                    url: 'https://example.com/apple_demo.mp4',
                    mode: NgaVideoPlayMode.standardPlayer,
                    isExternal: true,
                    platformSupportedOverride: false,
                    onOpenExternal: (uri) async {
                      openedUri = uri;
                      return true;
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final cardFinder = find.byKey(
          const Key('nga_video_linux_fallback_card'),
        );
        expect(cardFinder, findsOneWidget);
        expect(tester.widget(cardFinder), isNot(isA<InkWell>()));
        expect(find.byIcon(CupertinoIcons.play_rectangle_fill), findsOneWidget);

        await tester.tap(cardFinder);
        await tester.pump();
        expect(openedUri, Uri.parse('https://example.com/apple_demo.mp4'));
      },
    );

    testWidgets(
      'shows error fallback with retry and external open when initialization fails',
      (tester) async {
        fakePlatform.shouldFailCreate = true;
        Uri? openedUri;

        await tester.pumpWidget(
          _wrapApp(
            NgaVideoPlayer(
              url: 'https://example.com/broken.mp4',
              mode: NgaVideoPlayMode.standardPlayer,
              isExternal: true,
              platformSupportedOverride: true,
              onOpenExternal: (uri) async {
                openedUri = uri;
                return true;
              },
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump();

        expect(find.text('重试'), findsOneWidget);
        expect(find.text('外部打开'), findsOneWidget);

        await tester.tap(find.text('外部打开'));
        await tester.pump();
        expect(openedUri, Uri.parse('https://example.com/broken.mp4'));
      },
    );

    testWidgets('NgaHtml renders nga_video block tag into NgaVideoPlayer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(
            child: NgaHtml(
              "<nga_video src='https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4' "
              "external='0' mode='controls' "
              "poster='https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4.medium.jpg' "
              "width='320' height='229'></nga_video>",
            ),
          ),
        ),
      );
      await tester.pump();

      final playerFinder = find.byType(NgaVideoPlayer);
      expect(playerFinder, findsOneWidget);
      final playerWidget = tester.widget<NgaVideoPlayer>(playerFinder);
      expect(playerWidget.mode, NgaVideoPlayMode.standardPlayer);
      expect(playerWidget.initialWidth, 320);
      expect(playerWidget.initialHeight, 229);
      expect(playerWidget.isExternal, isFalse);
    });

    testWidgets(
      'preserves pauseAll received during initialization and does not auto-start playback',
      (tester) async {
        final gate = Completer<void>();
        fakePlatform.initGate = gate;
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData(useMaterial3: true),
              home: const Scaffold(
                body: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4',
                  mode: NgaVideoPlayMode.standardPlayer,
                  platformSupportedOverride: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 点击封面开始初始化，此时 initGate 尚未完成
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump();
        expect(fakePlatform.players.length, 1);

        // 初始化期间触发全局暂停（例如离开页面、音频开播或切后台）
        container.read(inlineVideoPlaybackProvider.notifier).pauseAll();
        await tester.pump();

        // 初始化完成后应保持暂停，不自动起播，也不重新抢占活跃有声令牌
        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump();

        final player = fakePlatform.players.values.single;
        expect(player.playCalls, 0);
        expect(player.isPlaying, isFalse);
        expect(
          container.read(inlineVideoPlaybackProvider).activeAudibleToken,
          isNull,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'resets viewport membership and auto-plays replacement video when url changes',
      (tester) async {
        final urlNotifier = ValueNotifier<String>(
          'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4',
        );
        addTearDown(urlNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: ValueListenableBuilder<String>(
                valueListenable: urlNotifier,
                builder: (context, url, _) {
                  return NgaVideoPlayer(
                    url: url,
                    mode: NgaVideoPlayMode.autoplayLoop,
                    platformSupportedOverride: true,
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(fakePlatform.players.length, 1);
        final firstPlayer = fakePlatform.players.values.first;
        expect(firstPlayer.isPlaying, isTrue);

        // 在仍处于视口内的情况下直接替换视频 URL：应释放旧播放器并自动重新进入视口起播新视频
        urlNotifier.value =
            'https://img.nga.cn/attachments/mon_202511/10/other.gif.mp4';
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(firstPlayer.disposed, isTrue);
        expect(fakePlatform.players.length, 2);
        final secondPlayer = fakePlatform.players.values.last;
        expect(secondPlayer.uri, urlNotifier.value);
        expect(secondPlayer.isPlaying, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    Future<void> pumpMaterialVideoPlayer(
      WidgetTester tester, {
      String url = 'https://img.nga.cn/attachments/demo.mp4',
      double? width,
      double? height,
      int? initialWidth,
      int? initialHeight,
      double? textScale,
      ColorScheme? colorScheme,
      Widget? body,
    }) async {
      final player =
          body ??
          SizedBox(
            width: width,
            height: height,
            child: NgaVideoPlayer(
              url: url,
              mode: NgaVideoPlayMode.standardPlayer,
              initialWidth: initialWidth,
              initialHeight: initialHeight,
              platformSupportedOverride: true,
            ),
          );
      final home = textScale == null
          ? Scaffold(body: player)
          : Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: Scaffold(body: player),
              ),
            );
      await tester.pumpWidget(
        ProviderScope(
          child: AppDesignStyleScope(
            style: AppDesignStyle.material,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeData(
                colorScheme:
                    colorScheme ??
                    ColorScheme.fromSeed(seedColor: Colors.brown),
                useMaterial3: true,
              ),
              home: home,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    Future<void> tearDownPlayer(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    testWidgets(
      'MaterialExpressiveVideoControls enforces touch targets and dark-scrim contrast colors',
      (tester) async {
        for (final brightness in Brightness.values) {
          final scheme = ColorScheme.fromSeed(
            seedColor: Colors.brown,
            brightness: brightness,
          );

          await pumpMaterialVideoPlayer(
            tester,
            width: 400,
            height: 240,
            colorScheme: scheme,
          );

          final rewindSize = tester.getSize(find.byTooltip('快退 10 秒'));
          expect(rewindSize.width, greaterThanOrEqualTo(48));
          expect(rewindSize.height, greaterThanOrEqualTo(48));

          final muteSize = tester.getSize(find.byTooltip('静音'));
          expect(muteSize.width, greaterThanOrEqualTo(40));
          expect(muteSize.height, greaterThanOrEqualTo(40));

          final slider = tester.widget<MaterialExpressiveProgressSlider>(
            find.byKey(const Key('m3_video_controls_progress_slider')),
          );
          final expectedAccent = brightness == Brightness.dark
              ? scheme.primary
              : scheme.inversePrimary;
          expect(slider.activeColor, expectedAccent);
          expect(slider.thumbColor, expectedAccent);
          expect(slider.height, 40);

          final centerButton = tester.widget<MaterialExpressiveMorphButton>(
            find.byKey(const Key('m3_video_play_pause_button')),
          );
          final expectedCenterBg =
              (brightness == Brightness.dark
                      ? scheme.primary
                      : scheme.primaryContainer)
                  .withValues(alpha: 0.96);
          expect(centerButton.backgroundColor, expectedCenterBg);
          expect(
            centerButton.foregroundColor,
            brightness == Brightness.dark
                ? scheme.onPrimary
                : scheme.onPrimaryContainer,
          );

          await tearDownPlayer(tester);
        }
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls keeps all interactive targets non-overlapping on compact and ultra-compact inline players',
      (tester) async {
        // 快进 10 秒后仍在片中，才能继续验证点击暂停/播放的热区。
        fakePlatform.videoDuration = const Duration(seconds: 30);
        for (final boxSize in const [Size(240, 135), Size(220, 115)]) {
          await pumpMaterialVideoPlayer(
            tester,
            url: 'https://img.nga.cn/attachments/compact.mp4',
            width: boxSize.width,
            height: boxSize.height,
          );

          final rewindFinder = find.byTooltip('快退 10 秒');
          final playButtonFinder = find.byKey(
            const Key('m3_video_play_pause_button'),
          );
          final forwardFinder = find.byTooltip('快进 10 秒');
          final sliderFinder = find.byKey(
            const Key('m3_video_controls_progress_slider'),
          );
          final muteFinder = find.byTooltip('静音');
          final fullScreenFinder = find.byTooltip('全屏播放');

          final centerRects = [
            tester.getRect(rewindFinder),
            tester.getRect(playButtonFinder),
            tester.getRect(forwardFinder),
          ];
          final bottomRects = [
            tester.getRect(sliderFinder),
            tester.getRect(muteFinder),
            tester.getRect(fullScreenFinder),
          ];

          // 中央播放组与底部进度条、静音、全屏热区严格零重叠
          for (final centerRect in centerRects) {
            for (final bottomRect in bottomRects) {
              expect(centerRect.overlaps(bottomRect), isFalse);
              expect(centerRect.bottom, lessThanOrEqualTo(bottomRect.top));
            }
          }

          final player = fakePlatform.players.values.last;
          expect(player.isPlaying, isTrue);
          expect(player.volume, 1.0);

          // 点击快进 10 秒不会误触静音
          await tester.tap(forwardFinder);
          await tester.pump();
          expect(player.volume, 1.0);

          // 点击静音按钮正常静音
          await tester.tap(muteFinder);
          await tester.pump();
          expect(player.volume, 0.0);

          // 点击播放/暂停按钮正常切换播放状态
          await tester.tap(playButtonFinder);
          await tester.pump();
          expect(player.isPlaying, isFalse);

          await tester.tap(playButtonFinder);
          await tester.pump();
          expect(player.isPlaying, isTrue);

          expect(tester.takeException(), isNull);

          await tearDownPlayer(tester);
        }
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls keeps targets clear under 2x text scale, avoids time-pill truncation, and exposes playback speed via more menu on narrow compact players',
      (tester) async {
        // 1) 220x115 + 2.0x 大字号：进度条与播放按钮仍严格零重叠，点击进度条不会误触暂停
        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/large_font.mp4',
          width: 220,
          height: 115,
          textScale: 2.0,
        );

        final playRect = tester.getRect(
          find.byKey(const Key('m3_video_play_pause_button')),
        );
        final sliderFinder = find.byKey(
          const Key('m3_video_controls_progress_slider'),
        );
        final sliderRect = tester.getRect(sliderFinder);
        expect(playRect.overlaps(sliderRect), isFalse);
        expect(playRect.bottom, lessThanOrEqualTo(sliderRect.top));

        final largeFontPlayer = fakePlatform.players.values.last;
        expect(largeFontPlayer.isPlaying, isTrue);
        // 点击进度条上半中点触发 seek，不误触发播放暂停
        await tester.tapAt(Offset(sliderRect.center.dx, sliderRect.top + 4));
        await tester.pump();
        expect(largeFontPlayer.isPlaying, isTrue);
        expect(largeFontPlayer.position, greaterThan(Duration.zero));
        expect(tester.takeException(), isNull);

        await tearDownPlayer(tester);

        // 2) 320x180 紧凑高度：时间胶囊拿到充足剩余空间，不被 Spacer 砍半
        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/time_pill.mp4',
          width: 320,
          height: 180,
        );

        final timePillRect = tester.getRect(
          find.byKey(const Key('m3_video_controls_time_pill')),
        );
        expect(timePillRect.width, greaterThan(72));

        await tearDownPlayer(tester);

        // 3) 240x135 窄矮屏：隐藏内联倍速按钮后可通过「更多操作 -> 播放速度」切换倍速
        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/narrow_speed.mp4',
          width: 240,
          height: 135,
        );

        final narrowPlayer = fakePlatform.players.values.last;
        expect(find.text('1x'), findsNothing);
        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();

        expect(find.text('播放速度'), findsOneWidget);
        await tester.tap(find.text('播放速度'));
        await tester.pumpAndSettle();

        expect(find.text('1.5x'), findsOneWidget);
        await tester.tap(find.text('1.5x'));
        await tester.pumpAndSettle();
        expect(narrowPlayer.playbackSpeed, 1.5);

        await tearDownPlayer(tester);
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls stays overflow-free during compact fullscreen transition and in landscape options sheet',
      (tester) async {
        tester.view.physicalSize = const Size(700, 360);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/fullscreen_edge.mp4',
          width: 240,
          height: 135,
        );

        // 1) 在 700×360 矮横屏打开 240×135 窄屏视频的「更多操作」面板（含 3 项）：可滚动零溢出
        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('播放速度'), findsOneWidget);
        expect(find.text('下载视频'), findsOneWidget);
        expect(find.text('使用外部浏览器打开'), findsOneWidget);

        // 点击「播放速度」进入倍速面板同样零溢出
        await tester.tap(find.text('播放速度'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('1.25x'));
        await tester.pumpAndSettle();
        expect(fakePlatform.players.values.last.playbackSpeed, 1.25);

        // 2) 点击全屏：Chewie 先切换共享 isFullScreen，过渡帧内联 240×135 控制栏按真实约束布局零溢出
        await tester.tap(find.byTooltip('全屏播放'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byTooltip('退出全屏').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tearDownPlayer(tester);
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls preserves playable button hit area on ultra-short 3:1 videos under 2x text scale',
      (tester) async {
        fakePlatform.videoSize = const Size(300, 100);

        for (final width in const [220.0, 165.0]) {
          await pumpMaterialVideoPlayer(
            tester,
            url: 'https://img.nga.cn/attachments/wide_3_1.mp4',
            width: width,
            initialWidth: 300,
            initialHeight: 100,
            textScale: 2.0,
          );

          expect(tester.takeException(), isNull);

          final playFinder = find.byKey(
            const Key('m3_video_play_pause_button'),
          );
          final playRect = tester.getRect(playFinder);
          expect(
            playRect.width,
            greaterThanOrEqualTo(36),
            reason: 'width=$width (3:1, 2x font) 播放按钮实际渲染宽度应 >=36dp',
          );
          expect(
            playRect.height,
            greaterThanOrEqualTo(36),
            reason: 'width=$width (3:1, 2x font) 播放按钮实际渲染高度应 >=36dp',
          );

          final sliderFinder = find.byKey(
            const Key('m3_video_controls_progress_slider'),
          );
          if (width == 220.0) {
            expect(sliderFinder, findsOneWidget);
            final sliderRect = tester.getRect(sliderFinder);
            expect(playRect.overlaps(sliderRect), isFalse);
            expect(playRect.bottom, lessThanOrEqualTo(sliderRect.top));
          }

          final player = fakePlatform.players.values.last;
          expect(player.isPlaying, isTrue);
          await tester.tap(playFinder);
          await tester.pump();
          expect(player.isPlaying, isFalse);

          // 165dp 超窄超矮下，静音和倍速均可通过「更多操作」面板操作
          if (width == 165.0) {
            await tester.tap(find.byTooltip('更多操作'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('静音'), findsOneWidget);
            expect(find.text('播放速度'), findsOneWidget);
            await tester.tap(find.text('静音'));
            await tester.pumpAndSettle();
            expect(player.volume, 0.0);
          }

          await tearDownPlayer(tester);
        }
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls collapses top speed on narrow tall portrait videos and moves mute to menu on 180dp compact videos',
      (tester) async {
        // 1) 390×1000 竖屏视频在 320dp 宽容器（限高 420dp → 实际宽 163.8dp）+ 1.9x 大字号 + 1.25x 倍速：
        // 顶部浮岛按实测宽度将倍速收进「更多操作」，避免横向溢出
        fakePlatform.videoSize = const Size(390, 1000);
        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/tall_narrow.mp4',
          width: 320,
          initialWidth: 390,
          initialHeight: 1000,
          textScale: 1.9,
        );

        final tallChewie = tester.widget<Chewie>(find.byType(Chewie));
        await tallChewie.controller.videoPlayerController.setPlaybackSpeed(
          1.25,
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('1.25x'), findsNothing);
        expect(find.byTooltip('静音'), findsOneWidget);
        expect(find.byTooltip('更多操作'), findsOneWidget);

        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('播放速度'), findsOneWidget);
        await tester.tap(find.text('播放速度'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('1.5x'));
        await tester.pumpAndSettle();
        expect(fakePlatform.players.values.last.playbackSpeed, 1.5);

        await tearDownPlayer(tester);

        // 2) 180dp 宽 16:9 紧凑视频：静音收入「更多操作」，为时间胶囊保留充足宽度避免省略总时长
        fakePlatform.videoSize = const Size(640, 360);
        await pumpMaterialVideoPlayer(
          tester,
          url: 'https://img.nga.cn/attachments/narrow_16_9.mp4',
          width: 180,
          initialWidth: 640,
          initialHeight: 360,
        );

        expect(tester.takeException(), isNull);
        expect(find.byTooltip('静音'), findsNothing);
        expect(find.byTooltip('更多操作'), findsOneWidget);

        final timePillRect = tester.getRect(
          find.byKey(const Key('m3_video_controls_time_pill')),
        );
        // 胶囊总宽 >= 88dp（扣除左右各 8dp padding + 边框后净文本宽 >= 71dp，可完整显示 00:00 / 00:10）
        expect(timePillRect.width, greaterThanOrEqualTo(88));

        final narrowCompactPlayer = fakePlatform.players.values.last;
        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        expect(find.text('静音'), findsOneWidget);
        expect(find.text('播放速度'), findsOneWidget);
        await tester.tap(find.text('静音'));
        await tester.pumpAndSettle();
        expect(narrowCompactPlayer.volume, 0.0);

        await tearDownPlayer(tester);
      },
    );

    testWidgets(
      'MaterialExpressiveVideoControls preserves drag end and resumes playback when resizing into minimal layout mid-drag',
      (tester) async {
        fakePlatform.videoSize = const Size(300, 100);
        final widthNotifier = ValueNotifier<double>(330.0);
        addTearDown(widthNotifier.dispose);

        await pumpMaterialVideoPlayer(
          tester,
          body: ValueListenableBuilder<double>(
            valueListenable: widthNotifier,
            builder: (context, width, _) => SizedBox(
              width: width,
              child: const NgaVideoPlayer(
                url: 'https://img.nga.cn/attachments/drag_resize.mp4',
                mode: NgaVideoPlayMode.standardPlayer,
                initialWidth: 300,
                initialHeight: 100,
                platformSupportedOverride: true,
              ),
            ),
          ),
        );

        final player = fakePlatform.players.values.last;
        expect(player.isPlaying, isTrue);

        // 1) 在 330dp 宽（紧凑两段式）开始拖拽进度条，中途缩窄到 280dp（极简带进度条）再松手
        final sliderFinder = find.byKey(
          const Key('m3_video_controls_progress_slider'),
        );
        final startPoint = tester.getCenter(sliderFinder);
        final gesture = await tester.startGesture(startPoint);
        await gesture.moveBy(const Offset(36, 0));
        await tester.pump();

        expect(player.isPlaying, isFalse);
        expect(
          tester
              .widget<MaterialExpressiveProgressSlider>(sliderFinder)
              .dragging,
          isTrue,
        );

        // 中途窗口缩窄进入极简布局，进度条子树保持稳定
        widthNotifier.value = 280.0;
        await tester.pump();
        expect(sliderFinder, findsOneWidget);

        await gesture.up();
        await tester.pump();
        await tester.pump();

        expect(
          tester
              .widget<MaterialExpressiveProgressSlider>(sliderFinder)
              .dragging,
          isFalse,
        );
        expect(player.isPlaying, isTrue);
        expect(player.position, greaterThan(Duration.zero));

        // 2) 拖拽中途直接缩窄到 165dp（极简隐藏进度条）：自动收尾拖拽并恢复播放
        widthNotifier.value = 330.0;
        await tester.pump();
        final secondGesture = await tester.startGesture(
          tester.getCenter(sliderFinder),
        );
        await secondGesture.moveBy(const Offset(24, 0));
        await tester.pump();
        expect(player.isPlaying, isFalse);

        widthNotifier.value = 165.0;
        await tester.pump();
        await tester.pump();
        await secondGesture.up();
        await tester.pump();

        expect(sliderFinder, findsNothing);
        expect(player.isPlaying, isTrue);
        expect(tester.takeException(), isNull);

        await tearDownPlayer(tester);
      },
    );
  });

  group('M4 business UI, wantsPlay, budget & buffering track', () {
    Future<void> pump(WidgetTester t) async {
      for (int i = 0; i < 4; i++) {
        await t.pump();
      }
    }

    Future<void> flushDispose(WidgetTester t) async {
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await pump(t);
    }

    test(
      'computeBufferedFraction locates contiguous range containing position',
      () {
        const duration = Duration(seconds: 100);
        final ranges = [
          DurationRange(Duration.zero, const Duration(seconds: 10)),
          DurationRange(
            const Duration(seconds: 80),
            const Duration(seconds: 90),
          ),
        ];

        expect(
          computeBufferedFraction(
            position: const Duration(seconds: 5),
            duration: duration,
            buffered: ranges,
          ),
          closeTo(0.1, 0.0001),
        );
        expect(
          computeBufferedFraction(
            position: const Duration(seconds: 82),
            duration: duration,
            buffered: ranges,
          ),
          closeTo(0.9, 0.0001),
        );

        // 合并首尾相邻区间 [0, 10s] + [10s, 25s]
        expect(
          computeBufferedFraction(
            position: const Duration(seconds: 5),
            duration: duration,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 10)),
              DurationRange(
                const Duration(seconds: 10),
                const Duration(seconds: 25),
              ),
              DurationRange(
                const Duration(seconds: 80),
                const Duration(seconds: 90),
              ),
            ],
          ),
          closeTo(0.25, 0.0001),
        );

        // 位于两段之间时匹配最近的前向连续段 [30s, 45s]
        expect(
          computeBufferedFraction(
            position: const Duration(seconds: 20),
            duration: duration,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 10)),
              DurationRange(
                const Duration(seconds: 30),
                const Duration(seconds: 45),
              ),
            ],
          ),
          closeTo(0.45, 0.0001),
        );

        // 当前位置之后无缓冲段时返回 0.0
        expect(
          computeBufferedFraction(
            position: const Duration(seconds: 50),
            duration: duration,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 10)),
            ],
          ),
          0.0,
        );
      },
    );

    testWidgets(
      'MaterialExpressiveProgressSlider uses discrete buffered segment',
      (tester) async {
        fakePlatform.videoDuration = const Duration(seconds: 100);
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/buffered_ranges.mp4',
                  mode: NgaVideoPlayMode.standardPlayer,
                  platformSupportedOverride: true,
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);

        final player = fakePlatform.players.values.single;
        player.position = const Duration(seconds: 5);
        await tester.pump(const Duration(milliseconds: 550));
        player.controller.add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 10)),
              DurationRange(
                const Duration(seconds: 80),
                const Duration(seconds: 90),
              ),
            ],
          ),
        );
        await pump(tester);

        final slider = tester.widget<MaterialExpressiveProgressSlider>(
          find.byKey(const Key('m3_video_controls_progress_slider')),
        );
        expect(slider.buffered, closeTo(0.1, 0.001));

        await tester.pumpWidget(const SizedBox.shrink());
        await pump(tester);
      },
    );

    testWidgets(
      'displays real PlatformException error messages across L699, L794 and L807 paths',
      (tester) async {
        // 1) L699: _initializeAndPlay catch(err) 提取 PlatformException.message
        fakePlatform.shouldFailCreate = true;
        fakePlatform.createError = PlatformException(
          code: 'forbidden',
          message: '播放被拦截，可尝试外部打开',
        );

        await tester.pumpWidget(
          _wrapApp(
            const SizedBox(
              width: 360,
              child: NgaVideoPlayer(
                url: 'https://img.nga.cn/attachments/err_l699.mp4',
                mode: NgaVideoPlayMode.standardPlayer,
                platformSupportedOverride: true,
              ),
            ),
          ),
        );
        await pump(tester);
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);
        expect(find.text('播放被拦截，可尝试外部打开'), findsOneWidget);

        // 2) L794: ChewieController.errorBuilder 透传非空 errorMessage
        fakePlatform.shouldFailCreate = false;
        fakePlatform.createError = null;
        await tester.tap(find.text('重试'));
        await pump(tester);
        final standardPlayer = fakePlatform.players.values.last;
        standardPlayer.controller.addError(
          PlatformException(code: 'network', message: '网络异常（HTTP 404），加载失败'),
        );
        await pump(tester);
        expect(find.text('网络异常（HTTP 404），加载失败'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);

        // 3) L807: _onVideoValueChanged 无 Chewie 场景透传 errorDescription
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/err_l807.gif.mp4',
                  mode: NgaVideoPlayMode.autoplayLoop,
                  platformSupportedOverride: true,
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        final loopPlayer = fakePlatform.players.values.last;
        loopPlayer.controller.addError(
          PlatformException(
            code: 'unsupported_format',
            message: '不支持此媒体格式，可尝试外部打开',
          ),
        );
        await pump(tester);
        expect(find.text('不支持此媒体格式，可尝试外部打开'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    test('NgaVideoController tracks wantsPlay across play/pause/cancel/complete/dispose', () async {
      final controller = NgaVideoController(
        videoUri: Uri.parse('https://example.com/a.mp4'),
        muted: true,
      );
      expect(controller.wantsPlay, isFalse);

      await controller.initialize();
      expect(controller.wantsPlay, isFalse);

      await controller.play();
      expect(controller.wantsPlay, isTrue);

      await controller.pause();
      expect(controller.wantsPlay, isFalse);

      await controller.play();
      expect(controller.wantsPlay, isTrue);

      controller.cancelPendingPlay();
      expect(controller.wantsPlay, isFalse);

      await controller.play();
      expect(controller.wantsPlay, isTrue);

      final record = fakePlatform.players.values.single;
      record.controller.add(VideoEvent(eventType: VideoEventType.completed));
      await Future<void>.delayed(Duration.zero);
      expect(controller.wantsPlay, isFalse);

      await controller.play();
      expect(controller.wantsPlay, isTrue);

      await controller.dispose();
      expect(controller.wantsPlay, isFalse);
    });

    testWidgets(
      'pauses buffering video when scrolled offscreen or covered by pushed route',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              navigatorObservers: [appRouteObserver],
              home: Scaffold(
                body: SingleChildScrollView(
                  controller: scrollController,
                  child: const Column(
                    children: [
                      SizedBox(height: 1200),
                      SizedBox(
                        width: 360,
                        child: NgaVideoPlayer(
                          url: 'https://img.nga.cn/attachments/buffering.gif.mp4',
                          mode: NgaVideoPlayMode.autoplayLoop,
                          platformSupportedOverride: true,
                        ),
                      ),
                      SizedBox(height: 1200),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);

        scrollController.jumpTo(1100);
        await pump(tester);
        final player = fakePlatform.players.values.single;
        expect(player.isPlaying, isTrue);

        // 进入 buffering 状态（原生停止出帧并发送 isPlayingStateUpdate(false) + bufferingStart，但控制器仍持有 wantsPlay）
        player.controller.add(
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: false,
          ),
        );
        player.controller.add(
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
        await pump(tester);
        final videoWidget = tester.widget<VideoPlayer>(
          find.byType(VideoPlayer),
        );
        final ngaController = videoWidget.controller as NgaVideoController;
        expect(ngaController.value.isBuffering, isTrue);
        expect(ngaController.value.isPlaying, isFalse);
        expect(ngaController.wantsPlay, isTrue);

        final pauseCallsBeforeScroll = player.pauseCalls;
        scrollController.jumpTo(0);
        await pump(tester);
        expect(player.pauseCalls, greaterThan(pauseCallsBeforeScroll));
        expect(ngaController.wantsPlay, isFalse);

        // 滚回视口后恢复，再测页面覆盖时在 buffering 状态同样触发暂停
        scrollController.jumpTo(1100);
        await pump(tester);
        player.controller.add(
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: false,
          ),
        );
        player.controller.add(
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
        await pump(tester);
        expect(ngaController.value.isBuffering, isTrue);
        expect(ngaController.wantsPlay, isTrue);

        final pauseCallsBeforePush = player.pauseCalls;
        Navigator.of(tester.element(find.byType(NgaVideoPlayer))).push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('covered')),
          ),
        );
        await tester.pumpAndSettle();
        expect(player.pauseCalls, greaterThan(pauseCallsBeforePush));
        expect(ngaController.wantsPlay, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'caps visible muted autoplay at 3 and starts 4th when a slot opens',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              controller: scrollController,
              child: const Column(
                children: [
                  SizedBox(
                    width: 240,
                    height: 120,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/v1.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 240,
                      initialHeight: 120,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    height: 120,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/v2.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 240,
                      initialHeight: 120,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    height: 120,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/v3.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 240,
                      initialHeight: 120,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    height: 120,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/v4.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 240,
                      initialHeight: 120,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        );
        await pump(tester);

        // 同时可见 4 个自动播视频：仅前 3 个初始化并播放，第 4 个保持 idle 封面占位
        expect(fakePlatform.players.length, 3);
        expect(
          find.byKey(const Key('nga_video_poster_surface')),
          findsOneWidget,
        );

        // 向下滚动使第 1 个滚出视口，释放 1 个名额，第 4 个自动开始初始化播放
        scrollController.jumpTo(140);
        await pump(tester);
        await flushDispose(tester);

        expect(fakePlatform.players.length, 4);
        expect(fakePlatform.players[1]!.isPlaying, isFalse);
        expect(fakePlatform.players[4]!.isPlaying, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'LRU-evicts excess offscreen paused instances beyond 2 while retaining 2 most recent',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              controller: scrollController,
              child: const Column(
                children: [
                  SizedBox(
                    width: 320,
                    height: 200,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/lru_1.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 320,
                      initialHeight: 200,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(height: 700),
                  SizedBox(
                    width: 320,
                    height: 200,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/lru_2.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 320,
                      initialHeight: 200,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(height: 700),
                  SizedBox(
                    width: 320,
                    height: 200,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/lru_3.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      initialWidth: 320,
                      initialHeight: 200,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(height: 900),
                ],
              ),
            ),
          ),
        );
        await pump(tester);

        // 视频 1 进入视口
        expect(fakePlatform.players.length, 1);
        expect(fakePlatform.players[1]!.disposed, isFalse);

        // 滚到视频 2（视频 1 离屏暂停 #1）
        scrollController.jumpTo(750);
        await pump(tester);
        expect(fakePlatform.players.length, 2);
        expect(fakePlatform.players[1]!.isPlaying, isFalse);
        expect(fakePlatform.players[1]!.disposed, isFalse);

        // 滚到视频 3（视频 2 离屏暂停 #2，共 2 个离屏保留）
        scrollController.jumpTo(1650);
        await pump(tester);
        expect(fakePlatform.players.length, 3);
        expect(fakePlatform.players[1]!.disposed, isFalse);
        expect(fakePlatform.players[2]!.disposed, isFalse);

        // 继续滚到末尾，使视频 3 也离屏暂停（总计 3 个离屏 -> 淘汰最旧的视频 1）
        scrollController.jumpTo(2200);
        await pump(tester);
        await flushDispose(tester);
        expect(fakePlatform.players[1]!.disposed, isTrue);
        expect(fakePlatform.players[2]!.disposed, isFalse);
        expect(fakePlatform.players[3]!.disposed, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'excludes fullscreen and initializing instances from offscreen LRU eviction',
      (tester) async {
        const wakelockChannel =
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(
              wakelockChannel,
              (_) async =>
                  const StandardMessageCodec().encodeMessage(<Object?>[null]),
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMessageHandler(wakelockChannel, null),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);

        // 1) 全屏实例不受离屏淘汰影响
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 360,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/fs_protected.mp4',
                      mode: NgaVideoPlayMode.standardPlayer,
                      platformSupportedOverride: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);
        await tester.tap(find.byTooltip('全屏播放'));
        await tester.pumpAndSettle();

        final notifier = container.read(inlineVideoPlaybackProvider.notifier);
        final fsPlayer = fakePlatform.players.values.single;
        expect(fsPlayer.disposed, isFalse);

        // 再推入 3 个离屏暂停项以触发淘汰，全屏实例不应被淘汰
        notifier.markOffscreenPaused('other_1', onEvict: () {});
        notifier.markOffscreenPaused('other_2', onEvict: () {});
        notifier.markOffscreenPaused('other_3', onEvict: () {});
        expect(fsPlayer.disposed, isFalse);
        expect(find.byTooltip('退出全屏'), findsOneWidget);
        expect(find.byType(Chewie, skipOffstage: false), findsOneWidget);

        await tester.tap(find.byTooltip('退出全屏').last);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);

        // 2) 初始化中（initializing）的实例不参与离屏淘汰
        fakePlatform.initGate = Completer<void>();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 360,
                  child: NgaVideoPlayer(
                    url: 'https://img.nga.cn/attachments/init_protected.mp4',
                    mode: NgaVideoPlayMode.standardPlayer,
                    platformSupportedOverride: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);

        final initPlayer = fakePlatform.players.values.last;
        expect(initPlayer.disposed, isFalse);
        notifier.markOffscreenPaused('extra_1', onEvict: () {});
        notifier.markOffscreenPaused('extra_2', onEvict: () {});
        notifier.markOffscreenPaused('extra_3', onEvict: () {});
        expect(initPlayer.disposed, isFalse);

        fakePlatform.initGate!.complete();
        await pump(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'account switch invalidates active NgaVideoPlayer and resets to idle poster',
      (tester) async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 360,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/account_switch.gif.mp4',
                      mode: NgaVideoPlayMode.autoplayLoop,
                      platformSupportedOverride: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);

        final player = fakePlatform.players.values.single;
        expect(player.isPlaying, isTrue);
        expect(player.disposed, isFalse);

        container.read(accountSessionVersionProvider.notifier).bump();
        await pump(tester);
        await flushDispose(tester);

        expect(player.disposed, isTrue);
        expect(
          find.byKey(const Key('nga_video_poster_surface')),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'account switch while in fullscreen exits cleanly without ChewieController disposed assertion',
      (tester) async {
        const wakelockChannel =
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(
              wakelockChannel,
              (_) async =>
                  const StandardMessageCodec().encodeMessage(<Object?>[null]),
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMessageHandler(wakelockChannel, null),
        );

        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 360,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/fs_account_switch.mp4',
                      mode: NgaVideoPlayMode.standardPlayer,
                      platformSupportedOverride: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);

        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);
        await tester.tap(find.byTooltip('全屏播放'));
        await tester.pumpAndSettle();

        final player = fakePlatform.players.values.single;
        expect(player.isPlaying, isTrue);
        expect(find.byTooltip('退出全屏'), findsOneWidget);

        container.read(accountSessionVersionProvider.notifier).bump();
        await tester.pumpAndSettle();
        await flushDispose(tester);

        expect(tester.takeException(), isNull);
        expect(player.disposed, isTrue);
        expect(find.byTooltip('退出全屏'), findsNothing);
        expect(
          find.byKey(const Key('nga_video_poster_surface')),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    testWidgets(
      'user-paused video still buffering does not auto-resume after scrolling offscreen and back',
      (tester) async {
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              controller: scrollController,
              child: const Column(
                children: [
                  SizedBox(
                    width: 360,
                    child: NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/user_paused_buffering.mp4',
                      mode: NgaVideoPlayMode.standardPlayer,
                      platformSupportedOverride: true,
                    ),
                  ),
                  SizedBox(height: 1500),
                ],
              ),
            ),
          ),
        );
        await pump(tester);

        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await pump(tester);
        final player = fakePlatform.players.values.single;
        expect(player.isPlaying, isTrue);

        // 用户主动暂停后，底层仍处于 buffering 状态
        await tester.tap(find.byKey(const Key('m3_video_play_pause_button')));
        await pump(tester);
        player.controller.add(
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
        await pump(tester);

        final chewie = tester.widget<Chewie>(find.byType(Chewie));
        final ngaController =
            chewie.controller.videoPlayerController as NgaVideoController;
        expect(player.isPlaying, isFalse);
        expect(ngaController.wantsPlay, isFalse);
        expect(ngaController.value.isBuffering, isTrue);

        // 滚出视口再滚回视口：不得自动恢复播放
        scrollController.jumpTo(800);
        await pump(tester);
        expect(player.isPlaying, isFalse);

        scrollController.jumpTo(0);
        await pump(tester);
        expect(player.isPlaying, isFalse);
        expect(ngaController.wantsPlay, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    test(
      'NgaVideoController resets wantsPlay on error event and failed play()',
      () async {
        final first = NgaVideoController(
          videoUri: Uri.parse('https://example.com/err_event.mp4'),
          muted: false,
        );
        await first.initialize();
        await first.play();
        expect(first.wantsPlay, isTrue);

        final firstRecord = fakePlatform.players.values.last;
        firstRecord.controller.addError(
          PlatformException(code: 'network', message: '网络错误'),
        );
        await Future<void>.delayed(Duration.zero);
        expect(first.value.hasError, isTrue);
        expect(first.wantsPlay, isFalse);
        await first.dispose();

        final second = NgaVideoController(
          videoUri: Uri.parse('https://example.com/play_throw.mp4'),
          muted: false,
        );
        await second.initialize();
        fakePlatform.playError = PlatformException(
          code: 'playback_failed',
          message: '起播失败',
        );
        await expectLater(second.play(), throwsA(isA<PlatformException>()));
        expect(second.wantsPlay, isFalse);
        fakePlatform.playError = null;
        await second.dispose();
      },
    );

    testWidgets(
      'P1-10: only autoplayLoop sets permanent mixWithOthers; autoplayOnce keeps false',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: AppDesignStyleScope(
              style: AppDesignStyle.material,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                navigatorObservers: [appRouteObserver],
                home: const Scaffold(
                  body: NgaVideoPlayer(
                    url: 'https://example.com/loop.mp4',
                    mode: NgaVideoPlayMode.autoplayLoop,
                    platformSupportedOverride: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        expect(fakePlatform.mixWithOthers, isTrue);

        await tester.pumpWidget(
          ProviderScope(
            child: AppDesignStyleScope(
              style: AppDesignStyle.material,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                navigatorObservers: [appRouteObserver],
                home: const Scaffold(
                  body: NgaVideoPlayer(
                    url: 'https://example.com/once.mp4',
                    mode: NgaVideoPlayMode.autoplayOnce,
                    platformSupportedOverride: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await pump(tester);
        expect(fakePlatform.mixWithOthers, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await flushDispose(tester);
      },
    );

    test(
      'P1-10: muted non-looping Android reload keeps mixWithOthers false',
      () async {
        final source = NgaVideoController(
          videoUri: Uri.parse('https://example.com/muted_reload.mp4'),
          muted: true,
          mixWithOthers: false,
        );
        await source.initialize();
        await source.setVolume(0.0);
        fakePlatform.mixWithOthers = true;
        final reloaded = await createReloadedAndroidVideoController(
          videoUri: Uri.parse('https://example.com/muted_reload.mp4'),
          source: source,
          bindReload: (_) => ({initialPosition, required autoPlay}) async {},
          isStillValid: () => true,
        );
        expect(reloaded, isNotNull);
        expect(fakePlatform.mixWithOthers, isFalse);
        await reloaded!.dispose();
        await source.dispose();
      },
    );
  });
}
