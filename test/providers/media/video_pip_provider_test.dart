import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/video_pip_provider.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/ui/widget/video_pip_overlay.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/native_video_pip_service.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  int _nextId = 1;
  final Map<int, StreamController<VideoEvent>> _events = {};
  final Set<int> disposedIds = <int>{};
  final Map<int, bool> playingById = <int, bool>{};
  final Map<int, Duration> positionById = <int, Duration>{};

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    var initializedEmitted = false;
    late final StreamController<VideoEvent> controller;
    controller = StreamController<VideoEvent>.broadcast(
      onListen: () {
        if (initializedEmitted || controller.isClosed) return;
        initializedEmitted = true;
        scheduleMicrotask(() {
          if (!controller.isClosed) {
            controller.add(
              VideoEvent(
                eventType: VideoEventType.initialized,
                duration: const Duration(seconds: 60),
                size: const Size(1280, 720),
              ),
            );
          }
        });
      },
    );
    _events[id] = controller;
    playingById[id] = false;
    positionById[id] = Duration.zero;
    final idSink = Zone.current[ngaVideoControllerPlayerIdSinkKey];
    if (idSink is void Function(int)) {
      idSink(id);
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _events[playerId]?.stream ?? const Stream<VideoEvent>.empty();

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      SizedBox(key: ValueKey('fake_video_view_${options.playerId}'));

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> play(int playerId) async {
    playingById[playerId] = true;
    _events[playerId]?.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: true,
      ),
    );
  }

  @override
  Future<void> pause(int playerId) async {
    playingById[playerId] = false;
    _events[playerId]?.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: false,
      ),
    );
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positionById[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      positionById[playerId] ?? Duration.zero;

  @override
  Future<void> dispose(int playerId) async {
    disposedIds.add(playerId);
    playingById.remove(playerId);
    await _events.remove(playerId)?.close();
  }
}

class _FakeVideoPipBackend implements VideoPipBackend {
  _FakeVideoPipBackend({this.supported = true, this.enterResult = true});

  bool supported;
  bool enterResult;
  final StreamController<VideoPipNativeEvent> _controller =
      StreamController<VideoPipNativeEvent>.broadcast();

  final List<Map<String, dynamic>> enterCalls = [];
  final List<Map<String, dynamic>> autoEnterCalls = [];
  final List<Map<String, dynamic>> playbackUpdates = [];
  final List<Map<String, dynamic>> completeRestoreCalls = [];
  int exitCalls = 0;

  void emit(VideoPipNativeEvent event) {
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }

  @override
  Stream<VideoPipNativeEvent> get events => _controller.stream;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> enterPip({
    required int playerId,
    required int width,
    required int height,
    required bool isPlaying,
  }) async {
    enterCalls.add({
      'playerId': playerId,
      'width': width,
      'height': height,
      'isPlaying': isPlaying,
    });
    return enterResult;
  }

  @override
  Future<void> exitPip() async {
    exitCalls++;
  }

  @override
  Future<void> setAutoEnterConfig({
    required bool enabled,
    int? playerId,
    int width = 0,
    int height = 0,
    bool isPlaying = false,
  }) async {
    autoEnterCalls.add({
      'enabled': enabled,
      'playerId': playerId,
      'width': width,
      'height': height,
      'isPlaying': isPlaying,
    });
  }

  @override
  Future<void> updatePlaybackState({
    required int playerId,
    required bool isPlaying,
    int? width,
    int? height,
    bool replaceActivePlayer = false,
  }) async {
    playbackUpdates.add({
      'playerId': playerId,
      'isPlaying': isPlaying,
      'width': width,
      'height': height,
      'replaceActivePlayer': replaceActivePlayer,
    });
  }

  @override
  Future<void> completeRestore({
    required int playerId,
    required bool restored,
  }) async {
    completeRestoreCalls.add({'playerId': playerId, 'restored': restored});
  }

  @override
  void dispose() {
    unawaited(_controller.close());
  }
}

class _FakeAudioBackend implements InlineAudioBackend {
  final _progress = StreamController<InlineAudioProgress>.broadcast();
  final _state = StreamController<InlineAudioBackendState>.broadcast();
  final _error = StreamController<Object>.broadcast();

  @override
  Stream<InlineAudioProgress> get onProgressChanged => _progress.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => _state.stream;

  @override
  Stream<Object> get onError => _error.stream;

  void emitPlaying() => _state.add(InlineAudioBackendState.playing);

  @override
  Future<void> playUrl(String url) async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await _progress.close();
    await _state.close();
    await _error.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late VideoPlayerPlatform originalPlatform;
  late _FakeVideoPlayerPlatform fakeVideoPlatform;

  setUp(() {
    originalPlatform = VideoPlayerPlatform.instance;
    fakeVideoPlatform = _FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = fakeVideoPlatform;
  });

  tearDown(() {
    VideoPlayerPlatform.instance = originalPlatform;
  });

  group('VideoPipNotifier state machine', () {
    test(
      'enters PiP, handles remote actions, and pauses on user close',
      () async {
        final pipBackend = _FakeVideoPipBackend();
        final audioBackend = _FakeAudioBackend();
        final container = ProviderContainer(
          overrides: [
            videoPipBackendProvider.overrideWithValue(pipBackend),
            inlineAudioBackendFactoryProvider.overrideWithValue(
              () => audioBackend,
            ),
          ],
        );
        addTearDown(() {
          container.dispose();
          pipBackend.dispose();
          unawaited(audioBackend.dispose());
        });

        final notifier = container.read(videoPipProvider.notifier);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(videoPipProvider).isSupported, isTrue);

        final video = NgaVideoController(
          videoUri: Uri.parse('https://img.nga.cn/attachments/demo.mp4'),
          muted: false,
        );
        await video.initialize();
        await video.play();

        final entered = await notifier.enterPip(
          VideoPipCandidate(
            ownerToken: 'token_1',
            url: 'https://img.nga.cn/attachments/demo.mp4',
            title: 'demo.mp4',
            controller: video,
            aspectRatio: 16 / 9,
          ),
        );
        expect(entered, isTrue);
        expect(pipBackend.enterCalls.length, 1);

        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(videoPipProvider).isActive, isTrue);

        // Remote seekForward & togglePlayPause
        pipBackend.emit(
          VideoPipRemoteActionEvent(
            action: VideoPipRemoteAction.seekForward,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          fakeVideoPlatform.positionById[video.playerId],
          const Duration(seconds: 10),
        );

        pipBackend.emit(
          VideoPipRemoteActionEvent(
            action: VideoPipRemoteAction.togglePlayPause,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(fakeVideoPlatform.playingById[video.playerId], isFalse);

        // User closes PiP window -> clears session and keeps controller paused
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.closed,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(videoPipProvider).isActive, isFalse);
        expect(container.read(videoPipProvider).session, isNull);
        expect(video.isDisposed, isFalse);
        await video.dispose();
      },
    );

    test('detaches owner during PiP and disposes on close or restores detached page', () async {
      final pipBackend = _FakeVideoPipBackend();
      final container = ProviderContainer(
        overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
      );
      addTearDown(() {
        container.dispose();
        pipBackend.dispose();
      });

      final notifier = container.read(videoPipProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      // Case 1: Detached owner + user closes PiP -> disposes hosted controller
      final video1 = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/v1.mp4'),
        muted: false,
      );
      await video1.initialize();
      await video1.play();

      await notifier.enterPip(
        VideoPipCandidate(
          ownerToken: 'owner_1',
          url: 'https://img.nga.cn/attachments/v1.mp4',
          title: 'v1.mp4',
          controller: video1,
          aspectRatio: 16 / 9,
        ),
      );
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: video1.playerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.detachOwner('owner_1'), isTrue);
      expect(video1.isDisposed, isFalse);

      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.closed,
          playerId: video1.playerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(video1.isDisposed, isTrue);

      // Case 2: Detached owner + user restores -> schedules detached fullscreen restore
      final video2 = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/v2.mp4'),
        muted: false,
      );
      await video2.initialize();
      await video2.play();

      await notifier.enterPip(
        VideoPipCandidate(
          ownerToken: 'owner_2',
          url: 'https://img.nga.cn/attachments/v2.mp4',
          title: 'v2.mp4',
          controller: video2,
          aspectRatio: 16 / 9,
        ),
      );
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: video2.playerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifier.detachOwner('owner_2'), isTrue);

      pipBackend.emit(VideoPipRestoreRequestedEvent(playerId: video2.playerId));
      await Future<void>.delayed(Duration.zero);
      expect(pipBackend.completeRestoreCalls.last['restored'], isTrue);
      expect(
        container.read(videoPipProvider).pendingDetachedRestore,
        isNotNull,
      );

      final restored = notifier.consumePendingDetachedRestore();
      expect(restored?.playerId, video2.playerId);
      expect(video2.isDisposed, isFalse);

      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.restored,
          playerId: video2.playerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(video2.isDisposed, isFalse);
      await video2.dispose();
    });

    test('promotes auto-enter candidate on native PiP start and stops on account change', () async {
      final pipBackend = _FakeVideoPipBackend();
      final container = ProviderContainer(
        overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
      );
      addTearDown(() {
        container.dispose();
        pipBackend.dispose();
      });

      final notifier = container.read(videoPipProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      final video = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/auto.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();

      notifier.syncAutoEnterCandidate(
        VideoPipCandidate(
          ownerToken: 'auto_token',
          url: 'https://img.nga.cn/attachments/auto.mp4',
          title: 'auto.mp4',
          controller: video,
          aspectRatio: 16 / 9,
        ),
      );
      expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
      expect(notifier.isTokenAutoEnterCandidate('auto_token'), isTrue);

      // Native enters PiP automatically on background
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: video.playerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(videoPipProvider).isActive, isTrue);
      expect(
        container.read(videoPipProvider).session?.ownerToken,
        'auto_token',
      );

      // Account change forces PiP stop
      container.read(accountSessionVersionProvider.notifier).bump();
      await Future<void>.delayed(Duration.zero);
      expect(pipBackend.exitCalls, 1);
      expect(container.read(videoPipProvider).isActive, isFalse);
      await video.dispose();
    });

    test(
      'rolls back entering state when native enterPip returns false',
      () async {
        final pipBackend = _FakeVideoPipBackend(enterResult: false);
        final container = ProviderContainer(
          overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
        );
        addTearDown(() {
          container.dispose();
          pipBackend.dispose();
        });

        final notifier = container.read(videoPipProvider.notifier);
        await Future<void>.delayed(Duration.zero);

        final video = NgaVideoController(
          videoUri: Uri.parse('https://img.nga.cn/attachments/fail.mp4'),
          muted: false,
        );
        await video.initialize();
        await video.play();

        final entered = await notifier.enterPip(
          VideoPipCandidate(
            ownerToken: 'fail_token',
            url: 'https://img.nga.cn/attachments/fail.mp4',
            title: 'fail.mp4',
            controller: video,
            aspectRatio: 16 / 9,
          ),
        );
        expect(entered, isFalse);
        expect(container.read(videoPipProvider).isEntering, isFalse);
        expect(container.read(videoPipProvider).isActive, isFalse);
        expect(container.read(videoPipProvider).session, isNull);
        await video.dispose();
      },
    );

    test(
      'hot-swaps active PiP session controller without dropping session',
      () async {
        final pipBackend = _FakeVideoPipBackend();
        final container = ProviderContainer(
          overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
        );
        addTearDown(() {
          container.dispose();
          pipBackend.dispose();
        });

        final notifier = container.read(videoPipProvider.notifier);
        await Future<void>.delayed(Duration.zero);

        final oldVideo = NgaVideoController(
          videoUri: Uri.parse('https://img.nga.cn/attachments/eos.mp4'),
          muted: false,
        );
        await oldVideo.initialize();
        await oldVideo.play();

        await notifier.enterPip(
          VideoPipCandidate(
            ownerToken: 'eos_token',
            url: 'https://img.nga.cn/attachments/eos.mp4',
            title: 'eos.mp4',
            controller: oldVideo,
            aspectRatio: 16 / 9,
          ),
        );
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: oldVideo.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final newVideo = NgaVideoController(
          videoUri: Uri.parse('https://img.nga.cn/attachments/eos.mp4'),
          muted: false,
        );
        await newVideo.initialize();
        await newVideo.play();

        notifier.replaceSessionController(
          VideoPipCandidate(
            ownerToken: 'eos_token',
            url: 'https://img.nga.cn/attachments/eos.mp4',
            title: 'eos.mp4',
            controller: newVideo,
            aspectRatio: 16 / 9,
          ),
        );

        final updated = container.read(videoPipProvider);
        expect(updated.isActive, isTrue);
        expect(updated.session?.playerId, newVideo.playerId);
        expect(identical(updated.session?.controller, newVideo), isTrue);
        expect(pipBackend.playbackUpdates.last['playerId'], newVideo.playerId);
        expect(pipBackend.playbackUpdates.last['replaceActivePlayer'], isTrue);

        await oldVideo.dispose();
        await newVideo.dispose();
      },
    );

    test(
      'pauses auto-enter candidate when late closed arrives after restored',
      () async {
        final pipBackend = _FakeVideoPipBackend();
        final container = ProviderContainer(
          overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
        );
        addTearDown(() {
          container.dispose();
          pipBackend.dispose();
        });

        final notifier = container.read(videoPipProvider.notifier);
        await Future<void>.delayed(Duration.zero);

        final video = NgaVideoController(
          videoUri: Uri.parse('https://img.nga.cn/attachments/late_close.mp4'),
          muted: false,
        );
        await video.initialize();
        await video.play();

        await notifier.enterPip(
          VideoPipCandidate(
            ownerToken: 'late_close_token',
            url: 'https://img.nga.cn/attachments/late_close.mp4',
            title: 'late_close.mp4',
            controller: video,
            aspectRatio: 16 / 9,
          ),
        );
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Android 16 order: restored fires immediately before onStop -> late closed
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.restored,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(fakeVideoPlatform.playingById[video.playerId], isTrue);

        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.closed,
            playerId: video.playerId,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(fakeVideoPlatform.playingById[video.playerId], isFalse);

        await video.dispose();
      },
    );
  });

  group('NativeVideoPipBackend channel contract', () {
    test('invokes expected methods and parses platform events', () async {
      const methodChannel = MethodChannel('test.video.pip/methods');
      const eventChannel = EventChannel('test.video.pip/events');
      final recorded = <MethodCall>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            recorded.add(call);
            if (call.method == 'isSupported') return true;
            if (call.method == 'enterPip') return true;
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            eventChannel,
            MockStreamHandler.inline(
              onListen: (args, events) {
                events.success({
                  'type': 'pipModeChanged',
                  'active': true,
                  'reason': 'entered',
                  'playerId': 7,
                });
                events.success({
                  'type': 'pipAction',
                  'action': 'seekBackward',
                  'playerId': 7,
                });
              },
            ),
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockStreamHandler(eventChannel, null);
      });

      final backend = NativeVideoPipBackend(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
        isPlatformSupported: () => true,
      );
      addTearDown(backend.dispose);

      final received = <VideoPipNativeEvent>[];
      final sub = backend.events.listen(received.add);
      addTearDown(sub.cancel);

      expect(await backend.isSupported(), isTrue);
      expect(
        await backend.enterPip(
          playerId: 7,
          width: 1280,
          height: 720,
          isPlaying: true,
        ),
        isTrue,
      );
      await backend.updatePlaybackState(playerId: 7, isPlaying: false);
      await Future<void>.delayed(Duration.zero);

      expect(
        recorded.map((c) => c.method),
        containsAll(['isSupported', 'enterPip', 'updatePlaybackState']),
      );
      expect(received.length, 2);
      expect(received[0], isA<VideoPipModeChangedEvent>());
      expect((received[0] as VideoPipModeChangedEvent).active, isTrue);
      expect(received[1], isA<VideoPipRemoteActionEvent>());
      expect(
        (received[1] as VideoPipRemoteActionEvent).action,
        VideoPipRemoteAction.seekBackward,
      );
    });
  });

  group('NgaVideoPlayer & VideoPipRootHost widget integration', () {
    testWidgets(
      'shows PiP button on standard player, keeps playing across lifecycle during PiP, and shows inline reclaim placeholder on Darwin',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: true);
        final navKey = GlobalKey<NavigatorState>();
        addTearDown(pipBackend.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: MaterialApp(
              navigatorKey: navKey,
              builder: (context, child) => VideoPipRootHost(
                navigatorKey: navKey,
                child: child ?? const SizedBox.shrink(),
              ),
              home: const Scaffold(
                body: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/standard.mp4',
                  mode: NgaVideoPlayMode.standardPlayer,
                  platformSupportedOverride: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap poster to start standard player
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Apple controls PiP button is visible on iOS and triggers enterPip
        final pipBtn = find.byKey(const Key('apple_video_pip_button'));
        expect(pipBtn, findsOneWidget);
        await tester.tap(pipBtn);
        await tester.pump();

        expect(pipBackend.enterCalls.length, 1);
        final playerId = pipBackend.enterCalls.single['playerId'] as int;

        // Native confirms PiP started -> inline placeholder appears on iOS
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: playerId,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('nga_video_inline_pip_placeholder')),
          findsOneWidget,
        );

        // App lifecycle inactive/paused during PiP must NOT pause the video
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Return to foreground so frames resume before tapping reclaim
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();

        // Tap reclaim button -> calls exitPip
        await tester.tap(
          find.byKey(const Key('nga_video_inline_pip_reclaim_button')),
        );
        await tester.pump();
        expect(pipBackend.exitCalls, 1);

        // Native exits PiP -> placeholder disappears
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.restored,
            playerId: playerId,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('nga_video_inline_pip_placeholder')),
          findsNothing,
        );
      },
    );

    testWidgets('renders Android fullscreen pure video overlay while in PiP', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
      final navKey = GlobalKey<NavigatorState>();
      addTearDown(pipBackend.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
          child: MaterialApp(
            navigatorKey: navKey,
            builder: (context, child) => VideoPipRootHost(
              navigatorKey: navKey,
              child: child ?? const SizedBox.shrink(),
            ),
            home: const Scaffold(
              body: NgaVideoPlayer(
                url: 'https://img.nga.cn/attachments/android_pip.mp4',
                mode: NgaVideoPlayMode.standardPlayer,
                platformSupportedOverride: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const Key('m3_video_pip_button')));
      await tester.pump();

      expect(
        find.byKey(const Key('android_video_pip_fullscreen_overlay')),
        findsOneWidget,
      );

      final playerId = pipBackend.enterCalls.single['playerId'] as int;
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.restored,
          playerId: playerId,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('android_video_pip_fullscreen_overlay')),
        findsNothing,
      );
    });

    testWidgets(
      'muted autoplayLoop GIF does not register PiP auto-enter candidate',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: true);
        addTearDown(pipBackend.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: const MaterialApp(
              home: Scaffold(
                body: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/meme.mp4',
                  mode: NgaVideoPlayMode.autoplayLoop,
                  platformSupportedOverride: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          pipBackend.autoEnterCalls.where((c) => c['enabled'] == true),
          isEmpty,
        );
      },
    );

    testWidgets(
      'Darwin pushes detached fullscreen restore page when owner unmounts during PiP',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: true);
        final navKey = GlobalKey<NavigatorState>();
        final showInline = ValueNotifier<bool>(true);
        addTearDown(() {
          showInline.dispose();
          pipBackend.dispose();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: MaterialApp(
              navigatorKey: navKey,
              builder: (context, child) => VideoPipRootHost(
                navigatorKey: navKey,
                child: child ?? const SizedBox.shrink(),
              ),
              home: Scaffold(
                body: ValueListenableBuilder<bool>(
                  valueListenable: showInline,
                  builder: (context, visible, _) {
                    if (!visible) return const Text('other topic');
                    return const NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/detached.mp4',
                      mode: NgaVideoPlayMode.standardPlayer,
                      platformSupportedOverride: true,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.byKey(const Key('apple_video_pip_button')));
        await tester.pump();
        final playerId = pipBackend.enterCalls.single['playerId'] as int;

        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: playerId,
          ),
        );
        await tester.pump();

        // Unmount original inline NgaVideoPlayer while PiP is active
        showInline.value = false;
        await tester.pump();
        expect(find.text('other topic'), findsOneWidget);
        expect(fakeVideoPlatform.disposedIds, isNot(contains(playerId)));

        // System requests restore -> pushes detached fullscreen restore page
        pipBackend.emit(VideoPipRestoreRequestedEvent(playerId: playerId));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsOneWidget,
        );

        // AVKit finishes exiting PiP after restore handshake
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.restored,
            playerId: playerId,
          ),
        );
        await tester.pump();
        expect(
          ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
              .read(videoPipProvider)
              .isActive,
          isFalse,
        );

        // Tap close button on detached page -> pops page and disposes hosted controller
        await tester.tap(
          find.byKey(const Key('detached_pip_restore_close_button')),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsNothing,
        );
        expect(fakeVideoPlatform.disposedIds, contains(playerId));
      },
    );
  });
}
