import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/media/video_pip_provider.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/ui/widget/video_pip_overlay.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/native_video_pip_service.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';
import 'package:flutter_nga/utils/route_observer.dart';

import '../../test_utils/fake_inline_audio_backend.dart';

class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  int _nextId = 1;
  bool bindNativePlayerId = true;
  Completer<void>? nextInitGate;
  final Map<int, StreamController<VideoEvent>> _events = {};
  final Set<int> disposedIds = <int>{};
  final Map<int, bool> playingById = <int, bool>{};
  final Map<int, Duration> positionById = <int, Duration>{};

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final initGate = nextInitGate;
    nextInitGate = null;
    var initializedEmitted = false;
    late final StreamController<VideoEvent> controller;
    controller = StreamController<VideoEvent>.broadcast(
      onListen: () {
        if (initializedEmitted || controller.isClosed) return;
        initializedEmitted = true;
        Future<void> emitInit() async {
          if (initGate != null) {
            await initGate.future;
          }
          if (!controller.isClosed) {
            controller.add(
              VideoEvent(
                eventType: VideoEventType.initialized,
                duration: const Duration(seconds: 60),
                size: const Size(1280, 720),
              ),
            );
          }
        }

        if (initGate != null) {
          unawaited(emitInit());
        } else {
          scheduleMicrotask(emitInit);
        }
      },
    );
    _events[id] = controller;
    playingById[id] = false;
    positionById[id] = Duration.zero;
    if (bindNativePlayerId) {
      final idSink = Zone.current[ngaVideoControllerPlayerIdSinkKey];
      if (idSink is void Function(int)) {
        idSink(id);
      }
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

  void emitCompleted(int playerId) {
    playingById[playerId] = false;
    positionById[playerId] = const Duration(seconds: 60);
    _events[playerId]?.add(VideoEvent(eventType: VideoEventType.completed));
    _events[playerId]?.add(
      VideoEvent(
        eventType: VideoEventType.isPlayingStateUpdate,
        isPlaying: false,
      ),
    );
  }

  void emitError(int playerId, {String code = 'evicted'}) {
    playingById[playerId] = false;
    _events[playerId]?.addError(PlatformException(code: code, message: code));
  }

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
  Completer<void>? exitGate;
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
    final gate = exitGate;
    exitGate = null;
    if (gate != null) {
      await gate.future;
    }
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
        final audioBackend = FakeInlineAudioBackend();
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

      final candidate = VideoPipCandidate(
        ownerToken: 'auto_token',
        url: 'https://img.nga.cn/attachments/auto.mp4',
        title: 'auto.mp4',
        controller: video,
        aspectRatio: 16 / 9,
      );
      notifier.syncAutoEnterCandidate(candidate);
      final callsAfterFirst = pipBackend.autoEnterCalls.length;
      // 连续同步相同参数（如播放进度 tick）必须去重，避免高频跨平台 IPC 风暴
      notifier.syncAutoEnterCandidate(candidate);
      expect(pipBackend.autoEnterCalls.length, callsAfterFirst);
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
      'tapping mini-player enters in-app floating (not system PiP), transitions to system PiP on background, and reclaims cleanly on Darwin',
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

        // Tapping Apple controls mini-player enters in-app floating WITHOUT triggering OS PiP
        final pipBtn = find.byKey(const Key('apple_video_pip_button'));
        expect(pipBtn, findsOneWidget);
        await tester.tap(pipBtn);
        await tester.pump();
        await tester.pump();

        expect(pipBackend.enterCalls, isEmpty);
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('nga_video_inline_pip_placeholder')),
          findsOneWidget,
        );
        expect(find.text('正在小窗播放'), findsOneWidget);

        final playerId =
            pipBackend.autoEnterCalls.lastWhere(
                  (c) => c['enabled'] == true,
                )['playerId']
                as int;

        // Background auto-PiP activates -> hides in-app floating while OS PiP is active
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
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
        expect(find.text('正在画中画中播放'), findsOneWidget);

        // App lifecycle inactive/paused during system PiP must NOT pause the video
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Return to foreground -> Darwin automatically exits system PiP and restores in-app floating window
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(pipBackend.exitCalls, 1);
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
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(find.text('正在小窗播放'), findsOneWidget);

        // Tap inline reclaim button -> closes floating window back to inline
        await tester.tap(
          find.byKey(const Key('nga_video_inline_pip_reclaim_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('nga_video_inline_pip_placeholder')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Android uses in-app floating in foreground and switches to pure video overlay only when entering system PiP on background',
      (tester) async {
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
        await tester.pump();

        // Foreground tap shows draggable in-app floating window, NOT Android system PiP overlay
        expect(pipBackend.enterCalls, isEmpty);
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('android_video_pip_fullscreen_overlay')),
          findsNothing,
        );

        final playerId =
            pipBackend.autoEnterCalls.lastWhere(
                  (c) => c['enabled'] == true,
                )['playerId']
                as int;

        // Background triggers Android system PiP -> switches to edge-to-edge pure video overlay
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
          find.byKey(const Key('android_video_pip_fullscreen_overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );

        // Return to foreground -> restores in-app floating window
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
          find.byKey(const Key('android_video_pip_fullscreen_overlay')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );

        // Tap floating close × -> pauses immediately, then fades out
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_close_button')),
        );
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isFalse);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
        expect(fakeVideoPlatform.playingById[playerId], isFalse);
      },
    );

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
      'detached in-app floating survives owner unmount, transitions through background PiP, expands to fullscreen, shrinks back, and disposes on close',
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

        // Enter in-app floating
        await tester.tap(find.byKey(const Key('apple_video_pip_button')));
        await tester.pump();
        await tester.pump();
        final playerId =
            pipBackend.autoEnterCalls.lastWhere(
                  (c) => c['enabled'] == true,
                )['playerId']
                as int;

        // Unmount original inline NgaVideoPlayer while in-app floating is active
        showInline.value = false;
        await tester.pump();
        expect(find.text('other topic'), findsOneWidget);
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(fakeVideoPlatform.disposedIds, isNot(contains(playerId)));
        // Unmounting original floor must NOT cancel auto-enter PiP config
        expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);

        // Background auto-PiP while detached -> restores back to in-app floating (not fullscreen)
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: playerId,
          ),
        );
        await tester.pump();
        pipBackend.emit(VideoPipRestoreRequestedEvent(playerId: playerId));
        await tester.pump();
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
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );

        // Tap expand button on detached floating window -> pushes fullscreen restore page
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );

        // Tap mini-player button inside fullscreen page -> pops and returns to in-app floating
        await tester.tap(find.byKey(const Key('apple_video_pip_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(fakeVideoPlatform.disposedIds, isNot(contains(playerId)));

        // Close floating window -> disposes detached controller
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_close_button')),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
        expect(fakeVideoPlatform.disposedIds, contains(playerId));
      },
    );

    testWidgets(
      'in-app floating still works when system PiP is unsupported and pauses safely on background',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: false);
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
                    if (!visible) return const Text('other page');
                    return const NgaVideoPlayer(
                      url: 'https://img.nga.cn/attachments/no_sys_pip.mp4',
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

        // Mini-player button is still available even when OS PiP is unsupported
        await tester.tap(find.byKey(const Key('apple_video_pip_button')));
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );

        final playerId = fakeVideoPlatform.playingById.keys.single;
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Detach original floor, then background the app -> must pause cleanly
        showInline.value = false;
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isFalse);
      },
    );

    testWidgets(
      'Android in-app floating replay hot-swaps player and resumes playback while mounted, covered by route, and detached',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: true);
        final navKey = GlobalKey<NavigatorState>();
        final showInline = ValueNotifier<bool>(true);
        addTearDown(() {
          showInline.dispose();
          pipBackend.dispose();
        });

        Future<void> flushDispose() async {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
          await tester.pump();
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: MaterialApp(
              navigatorKey: navKey,
              navigatorObservers: [appRouteObserver],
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
                      url: 'https://img.nga.cn/attachments/android_replay.mp4',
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

        await tester.tap(find.byKey(const Key('m3_video_pip_button')));
        await tester.pump();
        await tester.pump();
        final firstId = fakeVideoPlatform.playingById.keys.single;
        expect(fakeVideoPlatform.playingById[firstId], isTrue);

        // 1) Mounted floor: reach EOS, tap Replay inside floating window -> hot-swaps and resumes playing
        fakeVideoPlatform.emitCompleted(firstId);
        await tester.pump();
        await tester.pump();
        expect(pipBackend.autoEnterCalls.last['enabled'], isFalse);

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_play_pause_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await flushDispose();

        expect(fakeVideoPlatform.disposedIds, contains(firstId));
        final secondId = fakeVideoPlatform.playingById.keys.single;
        expect(secondId, isNot(firstId));
        expect(fakeVideoPlatform.playingById[secondId], isTrue);
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
        expect(pipBackend.autoEnterCalls.last['playerId'], secondId);

        // 2) Covered by a pushed route (still mounted, _isPageVisible == false): EOS -> Replay still resumes
        unawaited(
          navKey.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('covered page')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        fakeVideoPlatform.emitCompleted(secondId);
        await tester.pump();
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_play_pause_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await flushDispose();

        expect(fakeVideoPlatform.disposedIds, contains(secondId));
        final thirdId = fakeVideoPlatform.playingById.keys.single;
        expect(thirdId, isNot(secondId));
        expect(fakeVideoPlatform.playingById[thirdId], isTrue);
        expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
        expect(pipBackend.autoEnterCalls.last['playerId'], thirdId);

        // 3) Detached floor (original NgaVideoPlayer unmounted): EOS -> Replay uses detached reload
        navKey.currentState!.pop();
        await tester.pumpAndSettle();
        showInline.value = false;
        await tester.pump();
        expect(fakeVideoPlatform.disposedIds, isNot(contains(thirdId)));

        fakeVideoPlatform.emitCompleted(thirdId);
        await tester.pump();
        await tester.pump();
        expect(pipBackend.autoEnterCalls.last['enabled'], isFalse);

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_play_pause_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await flushDispose();

        expect(fakeVideoPlatform.disposedIds, contains(thirdId));
        final fourthId = fakeVideoPlatform.playingById.keys.single;
        expect(fourthId, isNot(thirdId));
        expect(fakeVideoPlatform.playingById[fourthId], isTrue);
        expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
        expect(pipBackend.autoEnterCalls.last['playerId'], fourthId);

        // Closing detached floating window disposes the hot-swapped controller too
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_close_button')),
        );
        await tester.pumpAndSettle();
        await flushDispose();
        expect(fakeVideoPlatform.disposedIds, contains(fourthId));
      },
    );

    testWidgets(
      'Android entering in-app floating from completed video hot-swaps and resumes cleanly',
      (tester) async {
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
                  url: 'https://img.nga.cn/attachments/android_eos_enter.mp4',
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

        final firstId = fakeVideoPlatform.playingById.keys.single;
        fakeVideoPlatform.emitCompleted(firstId);
        await tester.pump();
        await tester.pump();

        // Tap mini-player button while inline video is already at EOS
        await tester.tap(find.byKey(const Key('m3_video_pip_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(fakeVideoPlatform.disposedIds, contains(firstId));
        final freshId = fakeVideoPlatform.playingById.keys.single;
        expect(freshId, isNot(firstId));
        expect(fakeVideoPlatform.playingById[freshId], isTrue);
        expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
        expect(pipBackend.autoEnterCalls.last['playerId'], freshId);
      },
    );

    testWidgets(
      'P1-6: Darwin pauses playing video if background system PiP fails or never starts within grace period',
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
                  url: 'https://img.nga.cn/attachments/darwin_bg_guard.mp4',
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
        final playerId = fakeVideoPlatform.playingById.keys.single;
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Background without system PiP starting -> stays playing briefly, then pauses after grace period
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump(const Duration(milliseconds: 400));
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        await tester.pump(const Duration(milliseconds: 1000));
        expect(fakeVideoPlatform.playingById[playerId], isFalse);

        // Resume, play again, enter in-app floating, background, and emit native PiP failed -> pauses immediately
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('apple_video_pip_button')));
        await tester.pump();
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_play_pause_button')),
        );
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: false,
            reason: VideoPipModeReason.failed,
            playerId: playerId,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isFalse);
      },
    );

    testWidgets(
      'P1-7: ignores remote PiP actions when system PiP is inactive or playerId is null',
      (tester) async {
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
                  url: 'https://img.nga.cn/attachments/remote_guard.mp4',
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
        await tester.pump();

        final playerId = fakeVideoPlatform.playingById.keys.single;
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Only in-app floating (not system PiP) -> remote action must be ignored
        pipBackend.emit(
          VideoPipRemoteActionEvent(
            action: VideoPipRemoteAction.togglePlayPause,
            playerId: playerId,
          ),
        );
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Enter system PiP -> null playerId remote action still ignored
        pipBackend.emit(
          VideoPipModeChangedEvent(
            active: true,
            reason: VideoPipModeReason.entered,
            playerId: playerId,
          ),
        );
        await tester.pump();
        pipBackend.emit(
          const VideoPipRemoteActionEvent(
            action: VideoPipRemoteAction.togglePlayPause,
            playerId: null,
          ),
        );
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isTrue);

        // Matching playerId while system PiP is active -> toggles pause cleanly
        pipBackend.emit(
          VideoPipRemoteActionEvent(
            action: VideoPipRemoteAction.togglePlayPause,
            playerId: playerId,
          ),
        );
        await tester.pump();
        expect(fakeVideoPlatform.playingById[playerId], isFalse);
      },
    );

    testWidgets(
      'P1-8: closing in-app floating during Android replay reload does not auto-play replacement controller',
      (tester) async {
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
                  url: 'https://img.nga.cn/attachments/reload_cancel.mp4',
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
        await tester.pump();

        final firstId = fakeVideoPlatform.playingById.keys.single;
        fakeVideoPlatform.emitCompleted(firstId);
        await tester.pump();
        await tester.pump();

        // Stall replacement player initialization mid-flight
        final initGate = Completer<void>();
        fakeVideoPlatform.nextInitGate = initGate;

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_play_pause_button')),
        );
        await tester.pump();

        // User closes floating window while replacement is still initializing
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_close_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );

        // Complete replacement initialization -> must stay paused and not reopen floating
        initGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
        expect(fakeVideoPlatform.playingById.values, everyElement(isFalse));
      },
    );

    testWidgets(
      'P1-9: expanding in-app floating pushes fullscreen page when original floor scrolled offscreen while still mounted',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: true);
        final navKey = GlobalKey<NavigatorState>();
        final scrollController = ScrollController();
        addTearDown(() {
          scrollController.dispose();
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
                body: SingleChildScrollView(
                  controller: scrollController,
                  child: const Column(
                    children: [
                      NgaVideoPlayer(
                        url: 'https://img.nga.cn/attachments/scroll_expand.mp4',
                        mode: NgaVideoPlayMode.standardPlayer,
                        platformSupportedOverride: true,
                      ),
                      SizedBox(height: 2400),
                    ],
                  ),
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
        await tester.pump();
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );

        // Scroll floor completely offscreen (still mounted in SingleChildScrollView!)
        scrollController.jumpTo(1600);
        await tester.pump();
        await tester.pump();

        // Tap expand on floating window -> must push detached fullscreen restore page
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsNothing,
        );
      },
    );

    group('应用内小窗进出动画', () {
      final window = find.byKey(const Key('in_app_floating_video_window'));
      // 小窗组件铺满窗口，画面的实际位置取它里面的视频。
      final surface = find.descendant(
        of: window,
        matching: find.byType(ClipRRect),
      );
      final inlineBox = find.byType(NgaVideoBox);
      final placeholder = find.byKey(
        const Key('nga_video_inline_pip_placeholder'),
      );
      late ValueNotifier<bool> showInline;

      Future<void> start(WidgetTester tester, {bool enter = true}) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final pipBackend = _FakeVideoPipBackend(supported: true);
        final navKey = GlobalKey<NavigatorState>();
        showInline = ValueNotifier(true);
        addTearDown(() {
          showInline.dispose();
          pipBackend.dispose();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: MaterialApp(
              navigatorKey: navKey,
              builder: (context, child) =>
                  VideoPipRootHost(navigatorKey: navKey, child: child!),
              home: Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: showInline,
                  builder: (_, visible, _) => visible
                      ? const NgaVideoPlayer(
                          url: 'https://img.nga.cn/attachments/flight.mp4',
                          platformSupportedOverride: true,
                        )
                      : const Text('其他内容'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        if (!enter) return;
        await tester.tap(find.byKey(const Key('m3_video_pip_button')));
        await tester.pump();
        await tester.pump();
      }

      void expectSameRect(Rect a, Rect b) {
        expect((a.topLeft - b.topLeft).distance, lessThan(1));
        expect((a.bottomRight - b.bottomRight).distance, lessThan(1));
      }

      testWidgets('从原位置飞到角落，还原时飞回原位置，全程不断播', (tester) async {
        await start(tester);
        final id = fakeVideoPlatform.playingById.keys.single;
        final inline = tester.getRect(inlineBox);
        expectSameRect(tester.getRect(surface), inline);

        await tester.pump(const Duration(milliseconds: 160));
        final middle = tester.getRect(surface);
        expect(middle.width, lessThan(inline.width));
        expect(middle.top, greaterThan(inline.top));

        await tester.pump(const Duration(milliseconds: 200));
        final docked = tester.getRect(surface);
        expect(docked.width, lessThan(middle.width));
        expect(docked.top, greaterThan(middle.top));

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        expectSameRect(tester.getRect(surface), docked);
        await tester.pump(const Duration(milliseconds: 319));
        expectSameRect(tester.getRect(surface), inline);
        expect(placeholder, findsOneWidget);

        await tester.pump(const Duration(milliseconds: 2));
        await tester.pump();
        expect(window, findsNothing);
        expect(placeholder, findsNothing);
        expect(fakeVideoPlatform.playingById, {id: true});
      });

      testWidgets('还原途中原楼层被销毁时改为全屏续播', (tester) async {
        await start(tester);
        await tester.pump(const Duration(milliseconds: 400));
        final id = fakeVideoPlatform.playingById.keys.single;
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        showInline.value = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsOneWidget,
        );
        expect(window, findsNothing);
        expect(fakeVideoPlatform.disposedIds, isNot(contains(id)));
      });

      testWidgets('从全屏进入时等退出全屏和转屏结束再起飞', (tester) async {
        const portrait = Size(1200, 2400);
        tester.view.physicalSize = portrait;
        addTearDown(tester.view.reset);
        await start(tester, enter: false);
        final inline = tester.getRect(inlineBox);
        await tester.tap(find.byTooltip('全屏播放'));
        await tester.pump();
        await tester.pump();
        tester.view.physicalSize = portrait.flipped;
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(find.byKey(const Key('m3_video_pip_button')).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // 全屏页已退出，但还没转回竖屏。
        await tester.pump(const Duration(milliseconds: 200));
        expect(window, findsNothing);

        tester.view.physicalSize = portrait;
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 300));
        expect(window, findsNothing);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        expect(window, findsOneWidget);
        expectSameRect(tester.getRect(surface), inline);
        await tester.pump(const Duration(milliseconds: 400));
        expect(fakeVideoPlatform.playingById.values, [true]);
      });

      testWidgets('原楼层销毁后，其他视频开始出声时关闭小窗', (tester) async {
        await start(tester);
        await tester.pump(const Duration(milliseconds: 400));
        final id = fakeVideoPlatform.playingById.keys.single;
        final container = ProviderScope.containerOf(tester.element(window));
        showInline.value = false;
        await tester.pump();
        expect(window, findsOneWidget);

        container
            .read(inlineVideoPlaybackProvider.notifier)
            .activateAudibleVideo('bilibili_embed');
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(window, findsNothing);
        expect(fakeVideoPlatform.disposedIds, contains(id));
      });

      testWidgets('系统要求减少动画时直接切换', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await start(tester);
        expect(
          tester.getRect(surface).width,
          lessThan(tester.getRect(inlineBox).width),
        );
        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        await tester.pump();
        expect(window, findsNothing);
        expect(placeholder, findsNothing);
      });
    });

    testWidgets(
      'P2-5: hides mini-player button when platform backend does not provide a nativePlayerId',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        fakeVideoPlatform.bindNativePlayerId = false;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final pipBackend = _FakeVideoPipBackend(supported: false);
        addTearDown(pipBackend.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
            child: const MaterialApp(
              home: Scaffold(
                body: NgaVideoPlayer(
                  url: 'https://img.nga.cn/attachments/win_no_floating.mp4',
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

        expect(find.byKey(const Key('m3_video_pip_button')), findsNothing);
        expect(find.byKey(const Key('apple_video_pip_button')), findsNothing);
      },
    );

    test('P1-7: macOS floating -> system PiP -> floating preserves mounted owner callbacks', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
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
        videoUri: Uri.parse('https://img.nga.cn/attachments/mac_owner.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();
      addTearDown(() async {
        if (!video.isDisposed) await video.dispose();
      });

      var ownerVisible = true;
      var relinquished = false;
      await notifier.enterInAppFloating(
        VideoPipCandidate(
          ownerToken: 'mac_floor',
          url: 'https://img.nga.cn/attachments/mac_owner.mp4',
          title: 'mac_owner.mp4',
          controller: video,
          aspectRatio: 16 / 9,
          isOwnerVisible: () => ownerVisible,
          onRelinquishOwnership: () => relinquished = true,
        ),
      );

      // 隐藏窗口进入系统 PiP，再恢复前台回到应用内浮窗
      notifier.handleAppLifecycleState(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: video.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.restored,
          playerId: video.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // 原楼层滚出视口后点击展开，必须仍识别为不可见并推出独立全屏恢复页
      ownerVisible = false;
      notifier.expandInAppFloating();

      expect(relinquished, isTrue);
      expect(
        container.read(videoPipProvider).pendingDetachedRestore?.ownerToken,
        'mac_floor',
      );
    });

    test('P1-8: resuming playback in floating after pausing inside system PiP re-syncs autoEnter enabled=true', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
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
        videoUri: Uri.parse('https://img.nga.cn/attachments/auto_sync.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();
      addTearDown(() async {
        if (!video.isDisposed) await video.dispose();
      });

      await notifier.enterInAppFloating(
        VideoPipCandidate(
          ownerToken: 'float_sync',
          url: 'https://img.nga.cn/attachments/auto_sync.mp4',
          title: 'auto_sync.mp4',
          controller: video,
          aspectRatio: 16 / 9,
        ),
      );
      expect(notifier.detachOwner('float_sync', controller: video), isTrue);

      // 进入系统 PiP，在系统 PiP 内暂停，再退回应用内浮窗
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: video.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await video.pause();
      await Future<void>.delayed(Duration.zero);

      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.restored,
          playerId: video.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(pipBackend.autoEnterCalls.last['enabled'], isFalse);

      // 浮窗内重新点击播放，必须重新同步 enabled=true
      await video.play();
      await Future<void>.delayed(Duration.zero);
      expect(pipBackend.autoEnterCalls.last['enabled'], isTrue);
      expect(pipBackend.autoEnterCalls.last['playerId'], video.nativePlayerId);
    });

    test('P1-5: late PiP mode events and slow stopPipIfActive do not clobber a newer session', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
      final container = ProviderContainer(
        overrides: [videoPipBackendProvider.overrideWithValue(pipBackend)],
      );
      addTearDown(() {
        container.dispose();
        pipBackend.dispose();
      });

      final notifier = container.read(videoPipProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      final videoA = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/session_a.mp4'),
        muted: false,
      );
      final videoB = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/session_b.mp4'),
        muted: false,
      );
      await videoA.initialize();
      await videoA.play();
      await videoB.initialize();
      await videoB.play();
      addTearDown(() async {
        if (!videoA.isDisposed) await videoA.dispose();
        if (!videoB.isDisposed) await videoB.dispose();
      });

      await notifier.enterPip(
        VideoPipCandidate(
          ownerToken: 'owner_a',
          url: 'https://img.nga.cn/attachments/session_a.mp4',
          title: 'a.mp4',
          controller: videoA,
          aspectRatio: 16 / 9,
        ),
      );
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: true,
          reason: VideoPipModeReason.entered,
          playerId: videoA.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // 挂起 A 的 exitPip，期间切换到 B 的应用内浮窗
      final exitGate = Completer<void>();
      pipBackend.exitGate = exitGate;
      final stopAFuture = notifier.stopPipIfActive(pauseVideo: true);
      await Future<void>.delayed(Duration.zero);

      await notifier.enterInAppFloating(
        VideoPipCandidate(
          ownerToken: 'owner_b',
          url: 'https://img.nga.cn/attachments/session_b.mp4',
          title: 'b.mp4',
          controller: videoB,
          aspectRatio: 16 / 9,
        ),
      );

      // 放行旧 A 的 exitPip，并补发 A 的迟到 closed 事件
      exitGate.complete();
      await stopAFuture;
      pipBackend.emit(
        VideoPipModeChangedEvent(
          active: false,
          reason: VideoPipModeReason.closed,
          playerId: videoA.nativePlayerId,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final state = container.read(videoPipProvider);
      expect(state.isInAppFloating, isTrue);
      expect(state.session?.ownerToken, 'owner_b');
      expect(fakeVideoPlatform.playingById[videoB.nativePlayerId], isTrue);
    });

    test('P1-6: macOS resume cancels system PiP even while state.isEntering is true', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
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
        videoUri: Uri.parse('https://img.nga.cn/attachments/mac_enter.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();
      addTearDown(() async {
        if (!video.isDisposed) await video.dispose();
      });

      notifier.syncAutoEnterCandidate(
        VideoPipCandidate(
          ownerToken: 'mac_entering',
          url: 'https://img.nga.cn/attachments/mac_enter.mp4',
          title: 'mac_enter.mp4',
          controller: video,
          aspectRatio: 16 / 9,
        ),
      );

      notifier.handleAppLifecycleState(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(videoPipProvider).isEntering, isTrue);
      expect(pipBackend.exitCalls, 0);

      notifier.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(pipBackend.exitCalls, 1);
    });

    test('P1-4 lite: controller fatal error closes floating session and disposes detached controller', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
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
        videoUri: Uri.parse('https://img.nga.cn/attachments/evict_err.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();
      final id = video.nativePlayerId;

      await notifier.enterInAppFloating(
        VideoPipCandidate(
          ownerToken: 'evict_owner',
          url: 'https://img.nga.cn/attachments/evict_err.mp4',
          title: 'evict_err.mp4',
          controller: video,
          aspectRatio: 16 / 9,
        ),
      );
      expect(notifier.detachOwner('evict_owner', controller: video), isTrue);

      fakeVideoPlatform.emitError(id, code: 'evicted');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(videoPipProvider).isInFloatingOrPip, isFalse);
      expect(container.read(videoPipProvider).session, isNull);
      expect(fakeVideoPlatform.disposedIds, contains(id));
    });

    test('P2-2: detachOwner checks controller identity and clears autoEnterCandidate while floating', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final pipBackend = _FakeVideoPipBackend(supported: true);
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
        videoUri: Uri.parse(
          'https://img.nga.cn/attachments/detach_identity.mp4',
        ),
        muted: false,
      );
      final otherVideo = NgaVideoController(
        videoUri: Uri.parse('https://img.nga.cn/attachments/other.mp4'),
        muted: false,
      );
      await video.initialize();
      await video.play();
      await otherVideo.initialize();
      addTearDown(() async {
        if (!video.isDisposed) await video.dispose();
        if (!otherVideo.isDisposed) await otherVideo.dispose();
      });

      await notifier.enterInAppFloating(
        VideoPipCandidate(
          ownerToken: 'detach_floor',
          url: 'https://img.nga.cn/attachments/detach_identity.mp4',
          title: 'detach_identity.mp4',
          controller: video,
          aspectRatio: 16 / 9,
        ),
      );

      expect(
        notifier.detachOwner('detach_floor', controller: otherVideo),
        isFalse,
      );
      expect(notifier.detachOwner('detach_floor', controller: video), isTrue);
      // 脱离后浮窗本身仍可作为退后台自动进 PiP 候选，关闭后自动同步关闭配置
      expect(notifier.isTokenAutoEnterCandidate('detach_floor'), isTrue);
      await notifier.closeInAppFloating();
      expect(pipBackend.autoEnterCalls.last['enabled'], isFalse);
    });

    testWidgets(
      'P1-9: re-floating during detached restore Android EOS reload invalidates reload and keeps handed-off controller',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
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
                  builder: (context, visible, _) => visible
                      ? const NgaVideoPlayer(
                          url:
                              'https://img.nga.cn/attachments/restore_race.mp4',
                          mode: NgaVideoPlayMode.standardPlayer,
                          platformSupportedOverride: true,
                        )
                      : const Text('other topic'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 起播 -> 进应用内浮窗 -> 卸载原楼层 -> 展开进独立全屏恢复页
        await tester.tap(find.byKey(const Key('nga_video_poster_surface')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byKey(const Key('m3_video_pip_button')));
        await tester.pump();
        await tester.pump();

        final originalId = fakeVideoPlatform.playingById.keys.single;
        showInline.value = false;
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_expand_button')),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('detached_video_pip_restore_page')),
          findsOneWidget,
        );

        // 播完后点击重播，卡住新控制器初始化
        fakeVideoPlatform.emitCompleted(originalId);
        await tester.pump();
        await tester.pump();
        final reloadGate = Completer<void>();
        fakeVideoPlatform.nextInitGate = reloadGate;

        await tester.tap(find.byKey(const Key('m3_video_play_pause_button')));
        await tester.pump();

        // 重建尚未完成时重新缩入应用内浮窗
        await tester.tap(find.byKey(const Key('m3_video_pip_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );

        // 放行在途重建：新控制器应被自动释放，浮窗仍持有未销毁的原控制器
        reloadGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();

        expect(
          find.byKey(const Key('in_app_floating_video_window')),
          findsOneWidget,
        );
        expect(fakeVideoPlatform.disposedIds, isNot(contains(originalId)));
        expect(fakeVideoPlatform.disposedIds.length, greaterThanOrEqualTo(1));

        await tester.tap(
          find.byKey(const Key('in_app_floating_video_close_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 21));
      },
    );
  });
}
