import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

/// 播放器结构化错误，优先于底层通用异常文案展示给用户。
class PlayerException implements Exception {
  const PlayerException({
    required this.code,
    required this.message,
    this.httpStatus,
  });

  final String code;
  final String message;
  final int? httpStatus;

  static const unsupportedPlatform = PlayerException(
    code: 'unsupported_platform',
    message: '当前平台暂不支持应用内播放，可尝试外部打开',
  );

  @override
  String toString() => message;
}

/// 播放器缓存治理接口，供设置页清理、内存压力回收与附件下载复用（音视频共用）。
abstract class PlayerCacheManager {
  Future<int> getCacheSizeBytes();
  Future<void> clearCache();
  Future<void> trimMemory();
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  });
}

/// 基于原生 MethodChannel 的播放器缓存治理实现（支持 Android / iOS / macOS）。
class NativePlayerCacheManager implements PlayerCacheManager {
  NativePlayerCacheManager._();

  static final NativePlayerCacheManager instance = NativePlayerCacheManager._();

  static const MethodChannel _channel = MethodChannel(
    'io.github.loshine.flutternga/player',
  );

  static bool get isSupportedPlatform {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  @override
  Future<int> getCacheSizeBytes() async {
    if (!isSupportedPlatform) return 0;
    try {
      final result = await _channel.invokeMethod<num>('getCacheSize');
      return result?.toInt() ?? 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }

  @override
  Future<void> clearCache() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('clearCache');
    } on MissingPluginException {
      // 未实现原生缓存的平台忽略
    } on PlatformException {
      // 忽略清理异常
    }
  }

  @override
  Future<void> trimMemory() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('trimMemory');
    } on MissingPluginException {
      // ignore
    } on PlatformException {
      // ignore
    }
  }

  @override
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  }) async {
    if (!isSupportedPlatform || url.trim().isEmpty || destPath.trim().isEmpty) {
      return false;
    }
    try {
      final request = await resolvePlayerRequestFromData(url);
      if (request.cacheKey.isEmpty) return false;
      final exported = await _channel.invokeMethod<bool>(
        'exportCachedFile',
        <String, dynamic>{'cacheKey': request.cacheKey, 'destPath': destPath},
      );
      return exported == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 基于项目自建原生通道（Android Media3 / Apple AVPlayer）的播放器后端。
class NativePlayerBackend implements InlineAudioBackend {
  NativePlayerBackend({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    Future<PlayerRequest> Function(String url)? requestResolver,
    bool Function()? isPlatformSupported,
  }) : _methodChannel =
           methodChannel ??
           const MethodChannel('io.github.loshine.flutternga/player'),
       _eventChannel =
           eventChannel ??
           const EventChannel('io.github.loshine.flutternga/player/events'),
       _requestResolver = requestResolver ?? resolvePlayerRequestFromData,
       _isPlatformSupported =
           isPlatformSupported ??
           (() => NativePlayerCacheManager.isSupportedPlatform);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final Future<PlayerRequest> Function(String url) _requestResolver;
  final bool Function() _isPlatformSupported;

  final _positionController = StreamController<Duration>.broadcast();
  final _bufferedPositionController = StreamController<Duration>.broadcast();
  final _bufferedRatioController = StreamController<double?>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _seekCapabilityController = StreamController<bool>.broadcast();
  final _completeController = StreamController<void>.broadcast();
  final _stateController =
      StreamController<InlineAudioBackendState>.broadcast();
  final _errorController = StreamController<Object>.broadcast();

  StreamSubscription<dynamic>? _eventSubscription;
  int _activeSessionId = 0;
  bool _disposed = false;

  @override
  bool get emitsPreparedState => true;

  @override
  Stream<Duration> get onPositionChanged => _positionController.stream;

  @override
  Stream<Duration> get onBufferedPositionChanged =>
      _bufferedPositionController.stream;

  @override
  Stream<double?> get onBufferedRatioChanged => _bufferedRatioController.stream;

  @override
  Stream<Duration> get onDurationChanged => _durationController.stream;

  @override
  Stream<bool> get onSeekCapabilityChanged => _seekCapabilityController.stream;

  @override
  Stream<void> get onPlayerComplete => _completeController.stream;

  @override
  Stream<InlineAudioBackendState> get onStateChanged => _stateController.stream;

  @override
  Stream<Object> get onError => _errorController.stream;

  void _ensureEventSubscription() {
    if (_eventSubscription != null || _disposed) return;
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      _handleNativeEvent,
      onError: (Object error) {
        if (_disposed || _activeSessionId == 0) return;
        _errorController.add(error);
      },
    );
  }

  void _handleNativeEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    final sessionId = (raw['sessionId'] as num?)?.toInt();
    if (sessionId == null || sessionId != _activeSessionId) return;

    final type = raw['type'] as String?;
    switch (type) {
      case 'state':
        final stateName = raw['state'] as String?;
        switch (stateName) {
          case 'loading':
            break;
          case 'playing':
            _stateController.add(InlineAudioBackendState.playing);
          case 'paused':
            _stateController.add(InlineAudioBackendState.paused);
          case 'completed':
            _completeController.add(null);
          case 'stopped':
            _stateController.add(InlineAudioBackendState.stopped);
        }
      case 'progress':
        final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
        final positionMs = (raw['positionMs'] as num?)?.toInt() ?? 0;
        final bufferedMs = (raw['bufferedMs'] as num?)?.toInt() ?? 0;
        final bufferedRatio = (raw['bufferedRatio'] as num?)?.toDouble();
        final canSeek = raw['canSeek'] as bool?;

        if (durationMs > 0) {
          _durationController.add(Duration(milliseconds: durationMs));
        }
        if (canSeek != null) {
          _seekCapabilityController.add(canSeek);
        }
        _bufferedPositionController.add(
          Duration(milliseconds: bufferedMs < 0 ? 0 : bufferedMs),
        );
        if (bufferedRatio != null) {
          _bufferedRatioController.add(bufferedRatio.clamp(0.0, 1.0));
        }
        _positionController.add(
          Duration(milliseconds: positionMs < 0 ? 0 : positionMs),
        );
      case 'error':
        final code = (raw['code'] as String?) ?? 'playback_failed';
        final httpStatus = (raw['httpStatus'] as num?)?.toInt();
        final message =
            (raw['message'] as String?) ?? _defaultMessageForCode(code);
        _errorController.add(
          PlayerException(code: code, message: message, httpStatus: httpStatus),
        );
    }
  }

  static String _defaultMessageForCode(String code) => switch (code) {
    'forbidden' => '播放被拦截，可尝试外部打开',
    'not_found' => '媒体文件不存在',
    'network' => '网络异常，加载失败',
    'invalid_content' => '媒体内容无效，可尝试外部打开',
    'unsupported_format' => '不支持此媒体格式，可尝试外部打开',
    'unsupported_platform' => '当前平台暂不支持应用内播放，可尝试外部打开',
    _ => '无法播放，可尝试外部打开',
  };

  @override
  Future<void> playUrl(String url) async {
    if (!_isPlatformSupported()) {
      throw PlayerException.unsupportedPlatform;
    }
    _ensureEventSubscription();
    final sessionId = ++_activeSessionId;
    final request = await _requestResolver(url);
    if (_disposed || sessionId != _activeSessionId) return;

    try {
      await _methodChannel.invokeMethod<void>(
        'play',
        request.toChannelMap(sessionId: sessionId),
      );
    } on MissingPluginException {
      throw PlayerException.unsupportedPlatform;
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed || _activeSessionId == 0 || !_isPlatformSupported()) return;
    try {
      await _methodChannel.invokeMethod<void>('pause', <String, dynamic>{
        'sessionId': _activeSessionId,
      });
    } on MissingPluginException {
      // ignore
    }
  }

  @override
  Future<void> resume() async {
    if (_disposed || _activeSessionId == 0 || !_isPlatformSupported()) return;
    try {
      await _methodChannel.invokeMethod<void>('resume', <String, dynamic>{
        'sessionId': _activeSessionId,
      });
    } on MissingPluginException {
      // ignore
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed || _activeSessionId == 0 || !_isPlatformSupported()) return;
    try {
      await _methodChannel.invokeMethod<void>('seek', <String, dynamic>{
        'sessionId': _activeSessionId,
        'positionMs': position.inMilliseconds < 0 ? 0 : position.inMilliseconds,
      });
    } on MissingPluginException {
      // ignore
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    final previousSession = _activeSessionId;
    _activeSessionId++;
    if (previousSession == 0 || !_isPlatformSupported()) return;
    try {
      await _methodChannel.invokeMethod<void>('stop', <String, dynamic>{
        'sessionId': previousSession,
      });
    } on MissingPluginException {
      // ignore
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    final previousSession = _activeSessionId;
    _disposed = true;
    _activeSessionId++;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    if (previousSession > 0 && _isPlatformSupported()) {
      try {
        await _methodChannel.invokeMethod<void>('stop', <String, dynamic>{
          'sessionId': previousSession,
        });
      } catch (_) {
        // 忽略销毁阶段通道异常
      }
    }
    await _positionController.close();
    await _bufferedPositionController.close();
    await _bufferedRatioController.close();
    await _durationController.close();
    await _seekCapabilityController.close();
    await _completeController.close();
    await _stateController.close();
    await _errorController.close();
  }
}
