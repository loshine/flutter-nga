import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _defaultVideoPipMethodChannel = MethodChannel(
  'io.github.loshine.flutternga/video_pip',
);
const EventChannel _defaultVideoPipEventChannel = EventChannel(
  'io.github.loshine.flutternga/video_pip/events',
);

/// 画中画状态变更原因。
enum VideoPipModeReason {
  entered,
  restored,
  closed,
  failed;

  static VideoPipModeReason fromRaw(String? raw) => switch (raw) {
    'entered' => VideoPipModeReason.entered,
    'restored' => VideoPipModeReason.restored,
    'closed' => VideoPipModeReason.closed,
    'failed' => VideoPipModeReason.failed,
    _ => VideoPipModeReason.closed,
  };
}

/// Android 系统画中画窗口内的远程播控动作。
enum VideoPipRemoteAction {
  togglePlayPause,
  seekBackward,
  seekForward;

  static VideoPipRemoteAction? fromRaw(String? raw) => switch (raw) {
    'togglePlayPause' => VideoPipRemoteAction.togglePlayPause,
    'seekBackward' => VideoPipRemoteAction.seekBackward,
    'seekForward' => VideoPipRemoteAction.seekForward,
    _ => null,
  };
}

/// 来自原生画中画通道的结构化事件。
@immutable
sealed class VideoPipNativeEvent {
  const VideoPipNativeEvent();
}

final class VideoPipModeChangedEvent extends VideoPipNativeEvent {
  const VideoPipModeChangedEvent({
    required this.active,
    required this.reason,
    this.playerId,
  });

  final bool active;
  final VideoPipModeReason reason;
  final int? playerId;
}

final class VideoPipRestoreRequestedEvent extends VideoPipNativeEvent {
  const VideoPipRestoreRequestedEvent({required this.playerId});

  final int playerId;
}

final class VideoPipRemoteActionEvent extends VideoPipNativeEvent {
  const VideoPipRemoteActionEvent({required this.action, this.playerId});

  final VideoPipRemoteAction action;
  final int? playerId;
}

/// 系统级画中画原生通道抽象，测试时可注入替身。
abstract class VideoPipBackend {
  Stream<VideoPipNativeEvent> get events;

  Future<bool> isSupported();

  Future<bool> enterPip({
    required int playerId,
    required int width,
    required int height,
    required bool isPlaying,
  });

  Future<void> exitPip();

  Future<void> setAutoEnterConfig({
    required bool enabled,
    int? playerId,
    int width = 0,
    int height = 0,
    bool isPlaying = false,
  });

  Future<void> updatePlaybackState({
    required int playerId,
    required bool isPlaying,
    int? width,
    int? height,
    bool replaceActivePlayer = false,
  });

  Future<void> completeRestore({required int playerId, required bool restored});

  void dispose();
}

/// Android / iOS / macOS 系统级画中画原生通道实现。
class NativeVideoPipBackend implements VideoPipBackend {
  NativeVideoPipBackend({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    bool Function()? isPlatformSupported,
  }) : _methodChannel = methodChannel ?? _defaultVideoPipMethodChannel,
       _eventChannel = eventChannel ?? _defaultVideoPipEventChannel,
       _isPlatformSupported =
           isPlatformSupported ?? (() => isSupportedPlatform);

  static final NativeVideoPipBackend instance = NativeVideoPipBackend();

  static bool isSupportedForPlatform({
    required bool isWeb,
    required TargetPlatform platform,
  }) {
    if (isWeb) return false;
    return platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS ||
        platform == TargetPlatform.macOS;
  }

  static bool get isSupportedPlatform =>
      isSupportedForPlatform(isWeb: kIsWeb, platform: defaultTargetPlatform);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool Function() _isPlatformSupported;

  final StreamController<VideoPipNativeEvent> _eventController =
      StreamController<VideoPipNativeEvent>.broadcast();
  StreamSubscription<dynamic>? _subscription;
  bool _disposed = false;

  @override
  Stream<VideoPipNativeEvent> get events {
    _ensureEventSubscription();
    return _eventController.stream;
  }

  void _ensureEventSubscription() {
    if (_disposed || _subscription != null || !_isPlatformSupported()) return;
    _subscription = _eventChannel.receiveBroadcastStream().listen(
      _handleRawEvent,
      onError: (_) {},
      onDone: () {
        _subscription = null;
      },
    );
  }

  static int? _safeInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.toInt();
    return null;
  }

  void _handleRawEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    final type = raw['type'] as String?;
    switch (type) {
      case 'pipModeChanged':
        final active = raw['active'];
        if (active is! bool) return;
        _eventController.add(
          VideoPipModeChangedEvent(
            active: active,
            reason: VideoPipModeReason.fromRaw(raw['reason'] as String?),
            playerId: _safeInt(raw['playerId']),
          ),
        );
      case 'restoreRequested':
        final playerId = _safeInt(raw['playerId']);
        if (playerId == null) return;
        _eventController.add(VideoPipRestoreRequestedEvent(playerId: playerId));
      case 'pipAction':
        final action = VideoPipRemoteAction.fromRaw(raw['action'] as String?);
        if (action == null) return;
        _eventController.add(
          VideoPipRemoteActionEvent(
            action: action,
            playerId: _safeInt(raw['playerId']),
          ),
        );
    }
  }

  Future<T> _invokeSafely<T>(Future<T> Function() action, T fallback) async {
    if (_disposed || !_isPlatformSupported()) return fallback;
    try {
      return await action();
    } on MissingPluginException {
      return fallback;
    } on PlatformException {
      return fallback;
    }
  }

  @override
  Future<bool> isSupported() => _invokeSafely(() async {
    final supported = await _methodChannel.invokeMethod<bool>('isSupported');
    return supported == true;
  }, false);

  @override
  Future<bool> enterPip({
    required int playerId,
    required int width,
    required int height,
    required bool isPlaying,
  }) {
    _ensureEventSubscription();
    return _invokeSafely(() async {
      final entered = await _methodChannel.invokeMethod<bool>(
        'enterPip',
        <String, dynamic>{
          'playerId': playerId,
          'width': width,
          'height': height,
          'isPlaying': isPlaying,
        },
      );
      return entered == true;
    }, false);
  }

  @override
  Future<void> exitPip() =>
      _invokeSafely(() => _methodChannel.invokeMethod<void>('exitPip'), null);

  @override
  Future<void> setAutoEnterConfig({
    required bool enabled,
    int? playerId,
    int width = 0,
    int height = 0,
    bool isPlaying = false,
  }) {
    _ensureEventSubscription();
    return _invokeSafely(
      () => _methodChannel.invokeMethod<void>(
        'setAutoEnterConfig',
        <String, dynamic>{
          'enabled': enabled,
          'playerId': ?playerId,
          'width': width,
          'height': height,
          'isPlaying': isPlaying,
        },
      ),
      null,
    );
  }

  @override
  Future<void> updatePlaybackState({
    required int playerId,
    required bool isPlaying,
    int? width,
    int? height,
    bool replaceActivePlayer = false,
  }) => _invokeSafely(
    () => _methodChannel.invokeMethod<void>(
      'updatePlaybackState',
      <String, dynamic>{
        'playerId': playerId,
        'isPlaying': isPlaying,
        'width': ?width,
        'height': ?height,
        if (replaceActivePlayer) 'replaceActivePlayer': true,
      },
    ),
    null,
  );

  @override
  Future<void> completeRestore({
    required int playerId,
    required bool restored,
  }) => _invokeSafely(
    () => _methodChannel.invokeMethod<void>(
      'completeRestore',
      <String, dynamic>{'playerId': playerId, 'restored': restored},
    ),
    null,
  );

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(_eventController.close());
  }
}
