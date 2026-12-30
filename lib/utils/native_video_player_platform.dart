import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

const MethodChannel _defaultVideoPlayerMethodChannel = MethodChannel(
  'io.github.loshine.flutternga/video_player',
);
const EventChannel _defaultVideoPlayerEventChannel = EventChannel(
  'io.github.loshine.flutternga/video_player/events',
);

/// `NgaVideoController.initialize()` 在独立 [Zone] 内绑定的回调键，用于在
/// `createWithOptions` 返回真实原生 `playerId` 时同步回传，避免依赖
/// `VideoPlayerController.playerId` 的 `@visibleForTesting` 成员。
const Object ngaVideoControllerPlayerIdSinkKey = Object();

/// 自定义请求头禁止覆盖的受保护字段（大小写无关）。
const Set<String> _forbiddenCustomHeaders = <String>{
  'cookie',
  'range',
  'accept-encoding',
  'authorization',
  'referer',
  'x-user-agent',
  'if-range',
  'host',
};

/// 供 Android / iOS / macOS 使用的自建原生视频平台实现，负责两阶段握手、
/// 请求上下文隔离、广播事件路由与多实例生命周期治理。
class NgaNativeVideoPlayerPlatform extends VideoPlayerPlatform {
  NgaNativeVideoPlayerPlatform({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    Future<PlayerRequest> Function(String url)? requestResolver,
    bool Function()? isPlatformSupported,
  }) : _methodChannel = methodChannel ?? _defaultVideoPlayerMethodChannel,
       _eventChannel = eventChannel ?? _defaultVideoPlayerEventChannel,
       _requestResolver = requestResolver ?? resolvePlayerRequestFromData,
       _isPlatformSupported =
           isPlatformSupported ?? (() => isSupportedPlatform);

  /// 应用启动时注册到 [VideoPlayerPlatform.instance] 的全局单例。
  static final NgaNativeVideoPlayerPlatform instance =
      NgaNativeVideoPlayerPlatform();

  /// 判断指定运行环境是否启用自建原生视频播放器。
  ///
  /// 必须先判断 `!isWeb`，再仅对 Android / iOS / macOS 返回 `true`；
  /// Windows、Web、Linux 保持原有实现或外部打开降级。
  static bool isSupportedForPlatform({
    required bool isWeb,
    required TargetPlatform platform,
  }) {
    if (isWeb) return false;
    return platform == TargetPlatform.android ||
        platform == TargetPlatform.iOS ||
        platform == TargetPlatform.macOS;
  }

  /// 当前运行平台是否支持自建原生视频播放器。
  static bool get isSupportedPlatform =>
      isSupportedForPlatform(isWeb: kIsWeb, platform: defaultTargetPlatform);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final Future<PlayerRequest> Function(String url) _requestResolver;
  final bool Function() _isPlatformSupported;

  final Map<int, _PlayerEntry> _players = <int, _PlayerEntry>{};

  Future<void> _lifecycleChain = Future<void>.value();
  StreamSubscription<dynamic>? _eventSubscription;
  int _platformEpoch = 0;
  int _latestInitSeq = 0;
  int _accountEpoch = 0;
  int _nextSyntheticPlayerId = -1;

  /// 当前平台生命周期代数（每次 `init()` 递增）。
  @visibleForTesting
  int get platformEpoch => _platformEpoch;

  /// 当前账号会话代数（每次 `invalidateAccountSession()` 递增）。
  @visibleForTesting
  int get accountEpoch => _accountEpoch;

  Future<T> _enqueueLifecycle<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _lifecycleChain = _lifecycleChain.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<T?> _invokeSafely<T>(String method, [Object? arguments]) async {
    try {
      return await _methodChannel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void _disposeEntriesBeforeInit(int initSeq) {
    if (_players.isEmpty) return;
    final toDispose = _players.values
        .where(
          (entry) => !entry.isSyntheticErrorOnly || entry.initSeq < initSeq,
        )
        .toList(growable: false);
    for (final entry in toDispose) {
      _players.remove(entry.playerId);
      entry.isDisposed = true;
      entry.bufferedEvents.clear();
      if (!entry.controller.isClosed) {
        unawaited(entry.controller.close());
      }
    }
  }

  void _disposeAllEntriesLocally() {
    if (_players.isEmpty) return;
    final entries = _players.values.toList(growable: false);
    _players.clear();
    for (final entry in entries) {
      entry.isDisposed = true;
      entry.bufferedEvents.clear();
      if (!entry.controller.isClosed) {
        unawaited(entry.controller.close());
      }
    }
  }

  void _ensureEventSubscription() {
    if (_eventSubscription != null || !_isPlatformSupported()) return;
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      _handleNativeEvent,
      onError: _handleNativeStreamError,
      onDone: () {
        _eventSubscription = null;
      },
    );
  }

  static int? _safeFiniteInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.toInt();
    return null;
  }

  void _handleNativeStreamError(Object error) {
    if (error is PlatformException && error.details is Map) {
      final details = error.details as Map;
      final playerId = _safeFiniteInt(details['playerId']);
      final generation = _safeFiniteInt(details['generation']);
      if (playerId != null && generation != null) {
        final entry = _players[playerId];
        if (entry != null &&
            !entry.isDisposed &&
            !entry.isSyntheticErrorOnly &&
            entry.generation == generation &&
            entry.platformEpoch == _platformEpoch) {
          final httpStatus = _safeFiniteInt(details['httpStatus']);
          final playerException = PlayerException.fromCode(
            error.code.isEmpty ? 'playback_failed' : error.code,
            httpStatus: httpStatus,
            message: error.message,
          );
          _deliverOrBufferError(
            entry,
            PlatformException(
              code: playerException.code,
              message: playerException.message,
              details: <String, dynamic>{
                'playerId': playerId,
                'generation': generation,
                'httpStatus': ?httpStatus,
              },
            ),
          );
        }
      }
    }
  }

  void _handleNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final playerId = _safeFiniteInt(raw['playerId']);
    final generation = _safeFiniteInt(raw['generation']);
    if (playerId == null || generation == null) return;

    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        entry.generation != generation ||
        entry.platformEpoch != _platformEpoch) {
      return;
    }

    final type = raw['type'] as String?;
    switch (type) {
      case 'initialized':
        if (entry.hasEmittedInitialized) return;
        entry.hasEmittedInitialized = true;

        final durationMsRaw = _safeFiniteInt(raw['durationMs']) ?? 0;
        final durationMs = durationMsRaw < 0 ? 0 : durationMsRaw;

        final widthRaw = (raw['width'] as num?)?.toDouble() ?? 0.0;
        final heightRaw = (raw['height'] as num?)?.toDouble() ?? 0.0;
        final width = (widthRaw.isFinite && widthRaw >= 0.0) ? widthRaw : 0.0;
        final height = (heightRaw.isFinite && heightRaw >= 0.0)
            ? heightRaw
            : 0.0;

        final rotationRaw = _safeFiniteInt(raw['rotationCorrection']) ?? 0;
        final rotation = switch (rotationRaw) {
          0 || 90 || 180 || 270 => rotationRaw,
          _ => 0,
        };

        _deliverOrBufferEvent(
          entry,
          VideoEvent(
            eventType: VideoEventType.initialized,
            duration: Duration(milliseconds: durationMs),
            size: Size(width, height),
            rotationCorrection: rotation,
          ),
        );
      case 'completed':
        _deliverOrBufferEvent(
          entry,
          VideoEvent(eventType: VideoEventType.completed),
        );
      case 'bufferingStart':
        _deliverOrBufferEvent(
          entry,
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
      case 'bufferingEnd':
        _deliverOrBufferEvent(
          entry,
          VideoEvent(eventType: VideoEventType.bufferingEnd),
        );
      case 'bufferingUpdate':
        final rawRanges = raw['ranges'];
        final ranges = <DurationRange>[];
        if (rawRanges is List) {
          for (final item in rawRanges) {
            if (item is List && item.length >= 2) {
              final startMs = _safeFiniteInt(item[0]);
              final endMs = _safeFiniteInt(item[1]);
              if (startMs != null &&
                  endMs != null &&
                  startMs >= 0 &&
                  endMs >= startMs) {
                ranges.add(
                  DurationRange(
                    Duration(milliseconds: startMs),
                    Duration(milliseconds: endMs),
                  ),
                );
              }
            }
          }
        }
        _deliverOrBufferEvent(
          entry,
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: ranges,
          ),
        );
      case 'isPlayingStateUpdate':
        final isPlaying = raw['isPlaying'];
        if (isPlaying is! bool) return;
        _deliverOrBufferEvent(
          entry,
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: isPlaying,
          ),
        );
      case 'error':
        final rawCode = (raw['code'] as String?)?.trim();
        final code = (rawCode != null && rawCode.isNotEmpty)
            ? rawCode
            : 'playback_failed';
        final httpStatus = _safeFiniteInt(raw['httpStatus']);
        final playerException = PlayerException.fromCode(
          code,
          httpStatus: httpStatus,
          message: raw['message'] as String?,
        );
        _deliverOrBufferError(
          entry,
          PlatformException(
            code: playerException.code,
            message: playerException.message,
            details: <String, dynamic>{
              'playerId': playerId,
              'generation': generation,
              'httpStatus': ?httpStatus,
            },
          ),
        );
    }
  }

  void _deliverOrBufferEvent(_PlayerEntry entry, VideoEvent event) {
    if (entry.isDisposed || entry.controller.isClosed) return;
    if (entry.hasListener) {
      entry.controller.add(event);
    } else {
      entry.bufferedEvents.add(_BufferedEvent.data(event));
    }
  }

  void _deliverOrBufferError(_PlayerEntry entry, PlatformException error) {
    if (entry.isDisposed || entry.controller.isClosed) return;
    entry.hasTerminalError = true;
    if (entry.hasListener) {
      entry.controller.addError(error);
    } else {
      entry.bufferedEvents.add(_BufferedEvent.error(error));
    }
  }

  _PlayerEntry _registerSyntheticErrorEntry({
    required PlatformException error,
    required int platformEpoch,
    required int accountEpoch,
    required int initSeq,
  }) {
    final playerId = --_nextSyntheticPlayerId;
    final entry = _PlayerEntry(
      playerId: playerId,
      textureId: null,
      generation: 0,
      platformEpoch: platformEpoch,
      accountEpoch: accountEpoch,
      initSeq: initSeq,
      isSyntheticErrorOnly: true,
      pendingError: error,
    );
    entry.controller = StreamController<VideoEvent>(
      onListen: () => _onEntryListen(entry),
    );
    _players[playerId] = entry;
    return entry;
  }

  void _onEntryListen(_PlayerEntry entry) {
    if (entry.isDisposed) {
      return;
    }
    if (!entry.isSyntheticErrorOnly && entry.platformEpoch != _platformEpoch) {
      return;
    }
    entry.hasListener = true;
    if (!entry.isSyntheticErrorOnly) {
      _ensureEventSubscription();
    }

    if (entry.bufferedEvents.isNotEmpty) {
      final pending = List<_BufferedEvent>.from(entry.bufferedEvents);
      entry.bufferedEvents.clear();
      for (final item in pending) {
        if (entry.isDisposed || entry.controller.isClosed) return;
        item.deliverTo(entry.controller);
      }
    }

    final pendingError = entry.pendingError;
    if (pendingError != null) {
      entry.hasTerminalError = true;
      if (!entry.isDisposed && !entry.controller.isClosed) {
        entry.controller.addError(pendingError);
      }
      return;
    }

    if (!entry.isSyntheticErrorOnly &&
        !entry.hasTerminalError &&
        !entry.isDisposed &&
        entry.platformEpoch == _platformEpoch) {
      unawaited(_preparePlayer(entry));
    }
  }

  Future<void> _preparePlayer(_PlayerEntry entry) async {
    if (entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        entry.platformEpoch != _platformEpoch ||
        !_isPlatformSupported()) {
      return;
    }
    try {
      await _methodChannel.invokeMethod<void>('prepare', <String, dynamic>{
        'playerId': entry.playerId,
        'generation': entry.generation,
      });
    } on MissingPluginException {
      if (!entry.isDisposed &&
          entry.platformEpoch == _platformEpoch &&
          !entry.controller.isClosed) {
        entry.controller.addError(
          PlatformException(
            code: PlayerException.unsupportedPlatform.code,
            message: PlayerException.unsupportedPlatform.message,
            details: <String, dynamic>{
              'playerId': entry.playerId,
              'generation': entry.generation,
            },
          ),
        );
      }
    } on PlatformException catch (error) {
      if (!entry.isDisposed &&
          entry.platformEpoch == _platformEpoch &&
          !entry.controller.isClosed) {
        final code = error.code.isEmpty ? 'playback_failed' : error.code;
        final playerException = PlayerException.fromCode(
          code,
          message: error.message,
        );
        entry.controller.addError(
          PlatformException(
            code: playerException.code,
            message: playerException.message,
            details: <String, dynamic>{
              'playerId': entry.playerId,
              'generation': entry.generation,
              'nativeDetails': ?error.details,
            },
          ),
        );
      }
    }
  }

  static Map<String, String> _mergeSafeNetworkHeaders(
    Map<String, String> baseHeaders,
    Map<String, String> customHeaders,
  ) {
    if (customHeaders.isEmpty) {
      return baseHeaders;
    }
    final merged = Map<String, String>.from(baseHeaders);
    final lowerToActual = <String, String>{
      for (final key in merged.keys) key.toLowerCase(): key,
    };

    for (final entry in customHeaders.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) continue;
      final lower = key.toLowerCase();
      if (_forbiddenCustomHeaders.contains(lower)) continue;

      final existingKey = lowerToActual[lower];
      if (existingKey != null && existingKey != key) {
        merged.remove(existingKey);
      }
      merged[key] = entry.value;
      lowerToActual[lower] = key;
    }
    return Map<String, String>.unmodifiable(merged);
  }

  static PlatformException _platformExceptionFromCode(
    String code, {
    String? message,
    Object? details,
  }) {
    final normalizedCode = code.trim().isEmpty
        ? 'playback_failed'
        : code.trim();
    final playerException = PlayerException.fromCode(
      normalizedCode,
      message: message,
    );
    return PlatformException(
      code: playerException.code,
      message: playerException.message,
      details: details,
    );
  }

  static bool _isValidHttpUrl(String url) {
    if (url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  @override
  Future<void> init() {
    final initSeq = ++_latestInitSeq;
    _disposeEntriesBeforeInit(initSeq);
    return _enqueueLifecycle(() async {
      _platformEpoch++;
      _disposeEntriesBeforeInit(initSeq);
      if (!_isPlatformSupported()) return;
      await _invokeSafely<void>('init');
    });
  }

  @override
  @Deprecated('Use createWithOptions() instead.')
  Future<int?> create(DataSource dataSource) {
    return createWithOptions(
      VideoCreationOptions(
        dataSource: dataSource,
        viewType: VideoViewType.textureView,
      ),
    );
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) {
    final queuedInitSeq = _latestInitSeq;
    final queuedAccountEpoch = _accountEpoch;
    return _enqueueLifecycle<int?>(() async {
      final startPlatformEpoch = _platformEpoch;
      final startAccountEpoch = queuedAccountEpoch;
      final startInitSeq = _latestInitSeq;

      if (queuedInitSeq != startInitSeq) {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            'playback_failed',
            message: '播放器已重置，请重新加载',
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      if (queuedAccountEpoch != _accountEpoch) {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            'account_changed',
            message: '账号已切换，请重新加载',
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      if (!_isPlatformSupported()) {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            PlayerException.unsupportedPlatform.code,
            message: PlayerException.unsupportedPlatform.message,
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      final dataSource = options.dataSource;
      final mixWithOthers = options.videoPlayerOptions?.mixWithOthers ?? false;
      final formatHint = dataSource.formatHint?.name;
      late final Map<String, dynamic> createArgs;

      switch (dataSource.sourceType) {
        case DataSourceType.network:
          final rawUri = dataSource.uri?.trim() ?? '';
          if (rawUri.isEmpty) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'invalid_content',
                message: '视频地址无效，可尝试外部打开',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }

          final PlayerRequest request;
          try {
            request = await _requestResolver(rawUri);
          } on PlayerException catch (error) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                error.code,
                message: error.message,
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          } on PlatformException catch (error) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                error.code,
                message: error.message,
                details: error.details,
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          } catch (_) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode('playback_failed'),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }

          if (_latestInitSeq != startInitSeq ||
              _platformEpoch != startPlatformEpoch) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'playback_failed',
                message: '播放器已重置，请重新加载',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }

          if (_accountEpoch != startAccountEpoch) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'account_changed',
                message: '账号已切换，请重新加载',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }

          if (!_isValidHttpUrl(request.url)) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'invalid_content',
                message: '视频地址无效，可尝试外部打开',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }

          final mergedHeaders = _mergeSafeNetworkHeaders(
            request.headers,
            dataSource.httpHeaders,
          );
          createArgs = <String, dynamic>{
            'sourceType': 'network',
            'uri': request.url,
            'cacheKey': request.cacheKey,
            'headers': mergedHeaders,
            'allowedCredentialDomains': request.allowedCredentialDomains,
            'allowedCredentialExactHosts': request.allowedCredentialExactHosts,
            'mimeType': ?request.mimeType,
            'extension': ?request.extension,
            'formatHint': ?formatHint,
            'mixWithOthers': mixWithOthers,
            'accountEpoch': startAccountEpoch,
          };
        case DataSourceType.file:
          final fileUri = dataSource.uri?.trim() ?? '';
          if (fileUri.isEmpty) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'invalid_content',
                message: '视频路径无效，可尝试外部打开',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }
          createArgs = <String, dynamic>{
            'sourceType': 'file',
            'uri': fileUri,
            'headers': const <String, String>{},
            'allowedCredentialDomains': const <String>[],
            'allowedCredentialExactHosts': const <String>[],
            'formatHint': ?formatHint,
            'mixWithOthers': mixWithOthers,
            'accountEpoch': startAccountEpoch,
          };
        case DataSourceType.contentUri:
          final contentUri = dataSource.uri?.trim() ?? '';
          if (contentUri.isEmpty) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'invalid_content',
                message: '视频路径无效，可尝试外部打开',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }
          createArgs = <String, dynamic>{
            'sourceType': 'contentUri',
            'uri': contentUri,
            'headers': const <String, String>{},
            'allowedCredentialDomains': const <String>[],
            'allowedCredentialExactHosts': const <String>[],
            'formatHint': ?formatHint,
            'mixWithOthers': mixWithOthers,
            'accountEpoch': startAccountEpoch,
          };
        case DataSourceType.asset:
          final asset = dataSource.asset?.trim() ?? '';
          if (asset.isEmpty) {
            return _registerSyntheticErrorEntry(
              error: _platformExceptionFromCode(
                'invalid_content',
                message: '视频资源路径无效',
              ),
              platformEpoch: _platformEpoch,
              accountEpoch: _accountEpoch,
              initSeq: _latestInitSeq,
            ).playerId;
          }
          createArgs = <String, dynamic>{
            'sourceType': 'asset',
            'asset': asset,
            'package': ?dataSource.package,
            'headers': const <String, String>{},
            'allowedCredentialDomains': const <String>[],
            'allowedCredentialExactHosts': const <String>[],
            'formatHint': ?formatHint,
            'mixWithOthers': mixWithOthers,
            'accountEpoch': startAccountEpoch,
          };
      }

      _ensureEventSubscription();

      final Map<dynamic, dynamic>? rawResult;
      try {
        rawResult = await _methodChannel.invokeMapMethod<dynamic, dynamic>(
          'create',
          createArgs,
        );
      } on MissingPluginException {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            PlayerException.unsupportedPlatform.code,
            message: PlayerException.unsupportedPlatform.message,
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      } on PlatformException catch (error) {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            error.code,
            message: error.message,
            details: error.details,
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      final playerId = _safeFiniteInt(rawResult?['playerId']);
      final textureId = _safeFiniteInt(rawResult?['textureId']);
      final generation = _safeFiniteInt(rawResult?['generation']);

      if (playerId == null || textureId == null || generation == null) {
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode('playback_failed'),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      if (_latestInitSeq != startInitSeq ||
          _platformEpoch != startPlatformEpoch ||
          _accountEpoch != startAccountEpoch) {
        unawaited(
          _invokeSafely<void>('dispose', <String, dynamic>{
            'playerId': playerId,
            'generation': generation,
          }),
        );
        final changedAccount = _accountEpoch != startAccountEpoch;
        return _registerSyntheticErrorEntry(
          error: _platformExceptionFromCode(
            changedAccount ? 'account_changed' : 'playback_failed',
            message: changedAccount ? '账号已切换，请重新加载' : '播放器已重置，请重新加载',
          ),
          platformEpoch: _platformEpoch,
          accountEpoch: _accountEpoch,
          initSeq: _latestInitSeq,
        ).playerId;
      }

      final existing = _players.remove(playerId);
      if (existing != null) {
        existing.isDisposed = true;
        existing.bufferedEvents.clear();
        if (!existing.controller.isClosed) {
          unawaited(existing.controller.close());
        }
      }

      final entry = _PlayerEntry(
        playerId: playerId,
        textureId: textureId,
        generation: generation,
        platformEpoch: startPlatformEpoch,
        accountEpoch: startAccountEpoch,
        initSeq: startInitSeq,
      );
      entry.controller = StreamController<VideoEvent>(
        onListen: () => _onEntryListen(entry),
      );
      _players[playerId] = entry;
      final idSink = Zone.current[ngaVideoControllerPlayerIdSinkKey];
      if (idSink is void Function(int)) {
        idSink(playerId);
      }
      return playerId;
    });
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final entry = _players[playerId];
    if (entry == null || entry.isDisposed) {
      return const Stream<VideoEvent>.empty();
    }
    return entry.controller.stream;
  }

  @override
  @Deprecated('Use buildViewWithOptions() instead.')
  Widget buildView(int playerId) {
    return buildViewWithOptions(VideoViewOptions(playerId: playerId));
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    final entry = _players[options.playerId];
    final textureId = entry?.textureId;
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        textureId == null ||
        textureId < 0) {
      return const SizedBox.shrink();
    }
    return Texture(textureId: textureId);
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    await _invokeSafely<void>(
      'setPreventsDisplaySleepDuringVideoPlayback',
      <String, dynamic>{
        'playerId': entry.playerId,
        'generation': entry.generation,
        'prevents': preventsDisplaySleepDuringVideoPlayback,
      },
    );
  }

  @override
  Future<void> play(int playerId) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    await _methodChannel.invokeMethod<void>('play', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
    });
  }

  @override
  Future<void> pause(int playerId) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    await _methodChannel.invokeMethod<void>('pause', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
    });
  }

  @override
  Future<void> dispose(int playerId) async {
    final entry = _players.remove(playerId);
    if (entry == null || entry.isDisposed) {
      return;
    }
    entry.isDisposed = true;
    entry.bufferedEvents.clear();
    if (!entry.controller.isClosed) {
      unawaited(entry.controller.close());
    }
    if (entry.isSyntheticErrorOnly || !_isPlatformSupported()) {
      return;
    }
    await _invokeSafely<void>('dispose', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
    });
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    final positionMs = position.inMilliseconds < 0
        ? 0
        : position.inMilliseconds;
    await _methodChannel.invokeMethod<void>('seekTo', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
      'positionMs': positionMs,
    });
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return Duration.zero;
    }
    final rawMs = await _invokeSafely<num>('getPosition', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
    });
    final ms = _safeFiniteInt(rawMs);
    if (ms == null) {
      return Duration.zero;
    }
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    final safeVolume = volume.isNaN ? 0.0 : volume.clamp(0.0, 1.0).toDouble();
    await _methodChannel.invokeMethod<void>('setVolume', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
      'volume': safeVolume,
    });
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported()) {
      return;
    }
    await _methodChannel.invokeMethod<void>('setLooping', <String, dynamic>{
      'playerId': entry.playerId,
      'generation': entry.generation,
      'looping': looping,
    });
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    final entry = _players[playerId];
    if (entry == null ||
        entry.isDisposed ||
        entry.isSyntheticErrorOnly ||
        !_isPlatformSupported() ||
        !speed.isFinite ||
        speed <= 0) {
      return;
    }
    await _methodChannel.invokeMethod<void>(
      'setPlaybackSpeed',
      <String, dynamic>{
        'playerId': entry.playerId,
        'generation': entry.generation,
        'speed': speed,
      },
    );
  }

  /// 账号切换或登出时递增账号代数并作废旧账号下的活跃实例与在途请求。
  Future<void> invalidateAccountSession({int? accountEpoch}) async {
    final nextEpoch = (accountEpoch != null && accountEpoch > _accountEpoch)
        ? accountEpoch
        : _accountEpoch + 1;
    _accountEpoch = nextEpoch;

    final staleEntries = _players.values
        .where((entry) => !entry.isDisposed && entry.accountEpoch < nextEpoch)
        .toList(growable: false);

    for (final entry in staleEntries) {
      final error = PlatformException(
        code: 'account_changed',
        message: '账号已切换，请重新加载',
        details: <String, dynamic>{
          'playerId': entry.playerId,
          'generation': entry.generation,
        },
      );
      if (entry.hasListener) {
        if (!entry.controller.isClosed) {
          entry.controller.addError(error);
        }
        _players.remove(entry.playerId);
        entry.isDisposed = true;
        entry.bufferedEvents.clear();
        if (!entry.controller.isClosed) {
          unawaited(entry.controller.close());
        }
      } else {
        entry.pendingError ??= error;
        entry.isSyntheticErrorOnly = true;
      }
    }

    if (!_isPlatformSupported()) return;
    await _invokeSafely<void>('invalidateAccount', <String, dynamic>{
      'accountEpoch': nextEpoch,
    });
  }

  @visibleForTesting
  Future<void> debugDispose() async {
    _disposeAllEntriesLocally();
    await _eventSubscription?.cancel();
    _eventSubscription = null;
  }
}

class _PlayerEntry {
  _PlayerEntry({
    required this.playerId,
    required this.textureId,
    required this.generation,
    required this.platformEpoch,
    required this.accountEpoch,
    required this.initSeq,
    this.isSyntheticErrorOnly = false,
    this.pendingError,
  });

  final int playerId;
  final int? textureId;
  final int generation;
  final int platformEpoch;
  final int accountEpoch;
  final int initSeq;

  bool isSyntheticErrorOnly;
  PlatformException? pendingError;
  bool isDisposed = false;
  bool hasListener = false;
  bool hasEmittedInitialized = false;
  bool hasTerminalError = false;
  final List<_BufferedEvent> bufferedEvents = <_BufferedEvent>[];
  late final StreamController<VideoEvent> controller;
}

class _BufferedEvent {
  _BufferedEvent.data(this._event) : _error = null;
  _BufferedEvent.error(this._error) : _event = null;

  final VideoEvent? _event;
  final PlatformException? _error;

  void deliverTo(StreamController<VideoEvent> controller) {
    if (controller.isClosed) return;
    if (_event != null) {
      controller.add(_event);
    } else if (_error != null) {
      controller.addError(_error);
    }
  }
}
