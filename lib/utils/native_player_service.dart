import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

const _playerMethodChannel = MethodChannel(
  'io.github.loshine.flutternga/player',
);
const _playerEventChannel = EventChannel(
  'io.github.loshine.flutternga/player/events',
);

/// 播放器结构化错误，优先于底层通用异常文案展示给用户。
class PlayerException implements Exception {
  const PlayerException({
    required this.code,
    required this.message,
    this.httpStatus,
  });

  factory PlayerException.fromCode(
    String code, {
    int? httpStatus,
    String? message,
  }) {
    final trimmed = message?.trim();
    return PlayerException(
      code: code,
      httpStatus: httpStatus,
      message: (trimmed != null && trimmed.isNotEmpty)
          ? trimmed
          : defaultMessageForCode(code, httpStatus: httpStatus),
    );
  }

  final String code;
  final String message;
  final int? httpStatus;

  static const defaultPlaybackErrorMessage = '无法播放，可尝试外部打开';

  static const unsupportedPlatform = PlayerException(
    code: 'unsupported_platform',
    message: '当前平台暂不支持应用内播放，可尝试外部打开',
  );

  static String defaultMessageForCode(String code, {int? httpStatus}) =>
      switch (code) {
        'forbidden' => '播放被拦截，可尝试外部打开',
        'not_found' => '媒体文件不存在',
        'network' =>
          httpStatus != null ? '网络异常（HTTP $httpStatus），加载失败' : '网络异常，加载失败',
        'invalid_content' => '媒体内容无效，可尝试外部打开',
        'unsupported_format' => '不支持此媒体格式，可尝试外部打开',
        'unsupported_platform' => unsupportedPlatform.message,
        _ => defaultPlaybackErrorMessage,
      };

  @override
  String toString() => message;
}

/// 播放器缓存治理接口，供设置页清理与附件下载复用（音视频共用）。
abstract class PlayerCacheManager {
  Future<int> getCacheSizeBytes();
  Future<void> clearCache();
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  });
}

/// 判断指定平台是否启用自建原生音视频播放、缓存与系统画中画（Android / iOS / macOS）。
bool isNativeMediaPlatformSupported({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
}) {
  if (isWeb) return false;
  final target = platform ?? defaultTargetPlatform;
  return target == TargetPlatform.android ||
      target == TargetPlatform.iOS ||
      target == TargetPlatform.macOS;
}

/// 基于原生 MethodChannel 的播放器缓存治理实现（支持 Android / iOS / macOS）。
class NativePlayerCacheManager implements PlayerCacheManager {
  NativePlayerCacheManager._();

  static final NativePlayerCacheManager instance = NativePlayerCacheManager._();

  static bool get isSupportedPlatform => isNativeMediaPlatformSupported();

  Future<T> _invokeSafely<T>(Future<T> Function() action, T fallback) async {
    if (!isSupportedPlatform) return fallback;
    try {
      return await action();
    } on MissingPluginException {
      return fallback;
    } on PlatformException {
      return fallback;
    }
  }

  @override
  Future<int> getCacheSizeBytes() => _invokeSafely(() async {
    final result = await _playerMethodChannel.invokeMethod<num>('getCacheSize');
    return result?.toInt() ?? 0;
  }, 0);

  @override
  Future<void> clearCache() => _invokeSafely(
    () => _playerMethodChannel.invokeMethod<void>('clearCache'),
    null,
  );

  @override
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  }) {
    if (url.trim().isEmpty || destPath.trim().isEmpty) {
      return Future<bool>.value(false);
    }
    return _invokeSafely(() async {
      final request = await resolvePlayerRequestFromData(url);
      if (request.cacheKey.isEmpty) return false;
      final exported = await _playerMethodChannel.invokeMethod<bool>(
        'exportCachedFile',
        <String, dynamic>{'cacheKey': request.cacheKey, 'destPath': destPath},
      );
      return exported == true;
    }, false);
  }
}

/// 基于项目自建原生通道（Android Media3 / Apple AVPlayer）的播放器后端。
class NativePlayerBackend implements InlineAudioBackend {
  NativePlayerBackend({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    Future<PlayerRequest> Function(String url)? requestResolver,
    bool Function()? isPlatformSupported,
  }) : _methodChannel = methodChannel ?? _playerMethodChannel,
       _eventChannel = eventChannel ?? _playerEventChannel,
       _requestResolver = requestResolver ?? resolvePlayerRequestFromData,
       _isPlatformSupported =
           isPlatformSupported ??
           (() => NativePlayerCacheManager.isSupportedPlatform);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final Future<PlayerRequest> Function(String url) _requestResolver;
  final bool Function() _isPlatformSupported;

  final _progressController = StreamController<InlineAudioProgress>.broadcast();
  final _stateController =
      StreamController<InlineAudioBackendState>.broadcast();
  final _errorController = StreamController<Object>.broadcast();

  StreamSubscription<dynamic>? _eventSubscription;
  int _activeSessionId = 0;

  /// 已实际下发给原生的最新会话 ID；在切歌异步解析请求期间仍指向原生正在播的旧会话，
  /// 保证取消加载、离页或切账号时的 `stop()` 能精准停掉旧会话。
  int _dispatchedSessionId = 0;
  bool _disposed = false;

  @override
  Stream<InlineAudioProgress> get onProgressChanged =>
      _progressController.stream;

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
            _stateController.add(InlineAudioBackendState.completed);
          case 'stopped':
            if (_dispatchedSessionId == sessionId) {
              _dispatchedSessionId = 0;
            }
            _stateController.add(InlineAudioBackendState.stopped);
        }
      case 'progress':
        final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
        final positionMs = (raw['positionMs'] as num?)?.toInt() ?? 0;
        final bufferedMs = (raw['bufferedMs'] as num?)?.toInt() ?? 0;
        final bufferedRatio = (raw['bufferedRatio'] as num?)?.toDouble();
        final canSeek = raw['canSeek'] as bool?;

        _progressController.add(
          InlineAudioProgress(
            position: Duration(milliseconds: positionMs < 0 ? 0 : positionMs),
            bufferedPosition: Duration(
              milliseconds: bufferedMs < 0 ? 0 : bufferedMs,
            ),
            bufferedRatio: bufferedRatio?.clamp(0.0, 1.0),
            duration: durationMs > 0
                ? Duration(milliseconds: durationMs)
                : null,
            canSeek: canSeek,
          ),
        );
      case 'error':
        final code = (raw['code'] as String?) ?? 'playback_failed';
        final httpStatus = (raw['httpStatus'] as num?)?.toInt();
        _errorController.add(
          PlayerException.fromCode(
            code,
            httpStatus: httpStatus,
            message: raw['message'] as String?,
          ),
        );
    }
  }

  Future<void> _invokeSessionCommand(
    String method, {
    int? sessionId,
    Map<String, dynamic> extra = const {},
  }) async {
    final targetSessionId = sessionId ?? _activeSessionId;
    if (targetSessionId <= 0 || !_isPlatformSupported()) return;
    try {
      await _methodChannel.invokeMethod<void>(method, <String, dynamic>{
        'sessionId': targetSessionId,
        ...extra,
      });
    } on MissingPluginException {
      // 未注册原生通道的平台静默忽略
    }
  }

  @override
  Future<void> playUrl(String url) async {
    if (!_isPlatformSupported()) {
      throw PlayerException.unsupportedPlatform;
    }
    _ensureEventSubscription();
    final sessionId = ++_activeSessionId;
    final request = await _requestResolver(url);
    if (_disposed || sessionId != _activeSessionId) return;

    final previousDispatched = _dispatchedSessionId;
    _dispatchedSessionId = sessionId;
    try {
      await _methodChannel.invokeMethod<void>(
        'play',
        request.toChannelMap(sessionId: sessionId),
      );
    } on MissingPluginException {
      if (_dispatchedSessionId == sessionId) {
        _dispatchedSessionId = previousDispatched;
      }
      throw PlayerException.unsupportedPlatform;
    } catch (_) {
      if (_dispatchedSessionId == sessionId) {
        _dispatchedSessionId = previousDispatched;
      }
      rethrow;
    }
  }

  @override
  Future<void> pause() {
    if (_disposed || _dispatchedSessionId != _activeSessionId) {
      return Future<void>.value();
    }
    return _invokeSessionCommand('pause', sessionId: _dispatchedSessionId);
  }

  @override
  Future<void> resume() {
    if (_disposed || _dispatchedSessionId != _activeSessionId) {
      return Future<void>.value();
    }
    return _invokeSessionCommand('resume', sessionId: _dispatchedSessionId);
  }

  @override
  Future<void> seek(Duration position) {
    if (_disposed || _dispatchedSessionId != _activeSessionId) {
      return Future<void>.value();
    }
    return _invokeSessionCommand(
      'seek',
      sessionId: _dispatchedSessionId,
      extra: {
        'positionMs': position.inMilliseconds < 0 ? 0 : position.inMilliseconds,
      },
    );
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _activeSessionId++;
    final nativeSession = _dispatchedSessionId;
    _dispatchedSessionId = 0;
    await _invokeSessionCommand('stop', sessionId: nativeSession);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    final nativeSession = _dispatchedSessionId;
    _disposed = true;
    _activeSessionId++;
    _dispatchedSessionId = 0;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    if (nativeSession > 0 && _isPlatformSupported()) {
      try {
        await _methodChannel.invokeMethod<void>('stop', <String, dynamic>{
          'sessionId': nativeSession,
        });
      } catch (_) {
        // 忽略销毁阶段通道异常
      }
    }
    await _progressController.close();
    await _stateController.close();
    await _errorController.close();
  }
}
