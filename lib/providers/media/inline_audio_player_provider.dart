import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 帖子楼层内联音频的播放状态。
enum InlineAudioPlaybackStatus {
  idle,
  loading,
  playing,
  paused,
  completed,
  error,
}

/// 底层播放器事件状态（用于与具体播放库解耦并支持纯 Dart 单元测试）。
enum InlineAudioBackendState { stopped, playing, paused, completed, disposed }

/// 底层音频播放抽象接口，默认由 [AudioplayersInlineBackend] 实现。
abstract class InlineAudioBackend {
  Stream<Duration> get onPositionChanged;
  Stream<Duration> get onDurationChanged;
  Stream<void> get onPlayerComplete;
  Stream<InlineAudioBackendState> get onStateChanged;

  Future<void> playUrl(String url);
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

/// 基于 `audioplayers` 的跨平台内联音频后端实现。
class AudioplayersInlineBackend implements InlineAudioBackend {
  AudioplayersInlineBackend({AudioPlayer? player})
    : _player = player ?? AudioPlayer() {
    unawaited(_player.setReleaseMode(ReleaseMode.stop));
  }

  final AudioPlayer _player;

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;

  @override
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  @override
  Stream<InlineAudioBackendState> get onStateChanged =>
      _player.onPlayerStateChanged.map(_mapPlayerState);

  static InlineAudioBackendState _mapPlayerState(PlayerState state) {
    switch (state) {
      case PlayerState.stopped:
        return InlineAudioBackendState.stopped;
      case PlayerState.playing:
        return InlineAudioBackendState.playing;
      case PlayerState.paused:
        return InlineAudioBackendState.paused;
      case PlayerState.completed:
        return InlineAudioBackendState.completed;
      case PlayerState.disposed:
        return InlineAudioBackendState.disposed;
    }
  }

  @override
  Future<void> playUrl(String url) => _player.play(UrlSource(url));

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() => _player.release();

  @override
  Future<void> dispose() => _player.dispose();
}

/// 全局内联音频播放状态（全局互斥单实例）。
@immutable
class InlineAudioPlayerState {
  const InlineAudioPlayerState({
    this.activeUrl,
    this.status = InlineAudioPlaybackStatus.idle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.errorMessage,
  });

  const InlineAudioPlayerState.idle() : this();

  final String? activeUrl;
  final InlineAudioPlaybackStatus status;
  final Duration position;
  final Duration duration;
  final String? errorMessage;

  bool isActive(String url) => activeUrl == url;

  bool get hasActivePlayback =>
      activeUrl != null && status != InlineAudioPlaybackStatus.idle;

  InlineAudioPlayerState copyWith({
    String? activeUrl,
    bool clearActiveUrl = false,
    InlineAudioPlaybackStatus? status,
    Duration? position,
    Duration? duration,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return InlineAudioPlayerState(
      activeUrl: clearActiveUrl ? null : (activeUrl ?? this.activeUrl),
      status: status ?? this.status,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is InlineAudioPlayerState &&
            other.activeUrl == activeUrl &&
            other.status == status &&
            other.position == position &&
            other.duration == duration &&
            other.errorMessage == errorMessage);
  }

  @override
  int get hashCode =>
      Object.hash(activeUrl, status, position, duration, errorMessage);
}

/// 后端工厂 Provider，测试时可通过 override 注入假实现。
final inlineAudioBackendFactoryProvider =
    Provider<InlineAudioBackend Function()>(
      (ref) => AudioplayersInlineBackend.new,
    );

/// 全局内联音频播放器 Provider（互斥单音频播放，滚动/翻页不中断）。
final inlineAudioPlayerProvider =
    NotifierProvider<InlineAudioPlayerNotifier, InlineAudioPlayerState>(
      InlineAudioPlayerNotifier.new,
    );

class InlineAudioPlayerNotifier extends Notifier<InlineAudioPlayerState> {
  InlineAudioBackend? _backend;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  int _operationSeq = 0;
  bool _disposed = false;
  bool _isStoppingOldSource = false;

  /// 当前操作序号，供页面退出时防误杀新会话的播放。
  int get currentSeq => _operationSeq;

  @override
  InlineAudioPlayerState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _operationSeq++;
      for (final sub in _subscriptions) {
        unawaited(sub.cancel());
      }
      _subscriptions.clear();
      final backend = _backend;
      _backend = null;
      if (backend != null) {
        unawaited(_safeDispose(backend));
      }
    });
    return const InlineAudioPlayerState.idle();
  }

  InlineAudioBackend _ensureBackend() {
    final existing = _backend;
    if (existing != null) return existing;

    final backend = ref.read(inlineAudioBackendFactoryProvider)();
    _backend = backend;

    _subscriptions.addAll([
      backend.onDurationChanged.listen((duration) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        if (duration <= Duration.zero || duration == state.duration) return;
        state = state.copyWith(duration: duration);
      }),
      backend.onPositionChanged.listen((position) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        if (state.status == InlineAudioPlaybackStatus.idle ||
            state.status == InlineAudioPlaybackStatus.error) {
          return;
        }
        final clamped = _clampPosition(position, state.duration);
        if (clamped == state.position) return;
        state = state.copyWith(position: clamped);
      }),
      backend.onPlayerComplete.listen((_) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        state = state.copyWith(
          status: InlineAudioPlaybackStatus.completed,
          position: state.duration > Duration.zero
              ? state.duration
              : state.position,
          clearErrorMessage: true,
        );
      }),
      backend.onStateChanged.listen((backendState) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        switch (backendState) {
          case InlineAudioBackendState.playing:
            if (state.status == InlineAudioPlaybackStatus.loading ||
                state.status == InlineAudioPlaybackStatus.paused) {
              state = state.copyWith(
                status: InlineAudioPlaybackStatus.playing,
                clearErrorMessage: true,
              );
            }
          case InlineAudioBackendState.paused:
            if (state.status == InlineAudioPlaybackStatus.playing) {
              state = state.copyWith(status: InlineAudioPlaybackStatus.paused);
            }
          case InlineAudioBackendState.completed:
            state = state.copyWith(
              status: InlineAudioPlaybackStatus.completed,
              position: state.duration > Duration.zero
                  ? state.duration
                  : state.position,
              clearErrorMessage: true,
            );
          case InlineAudioBackendState.stopped:
          case InlineAudioBackendState.disposed:
            break;
        }
      }),
    ]);

    return backend;
  }

  /// 点击播放/暂停按钮的统一入口。
  Future<void> togglePlayPause(String url) async {
    final trimmed = url.trim();
    if (state.activeUrl == trimmed) {
      switch (state.status) {
        case InlineAudioPlaybackStatus.playing:
          await pause();
          return;
        case InlineAudioPlaybackStatus.paused:
          await resume();
          return;
        case InlineAudioPlaybackStatus.loading:
          await stop();
          return;
        case InlineAudioPlaybackStatus.completed:
        case InlineAudioPlaybackStatus.error:
        case InlineAudioPlaybackStatus.idle:
          await play(trimmed);
          return;
      }
    }
    await play(trimmed);
  }

  /// 播放指定 URL；若已有其他音频在播放，会先停止旧音频实现全局互斥。
  Future<void> play(String url) async {
    final trimmed = url.trim();
    final seq = ++_operationSeq;

    final uri = Uri.tryParse(trimmed);
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null ||
        (scheme != 'http' && scheme != 'https') ||
        uri.host.isEmpty) {
      await _safeStopExistingBackend();
      if (_disposed || seq != _operationSeq) return;
      state = InlineAudioPlayerState(
        activeUrl: trimmed,
        status: InlineAudioPlaybackStatus.error,
        errorMessage: '音频链接无效',
      );
      return;
    }

    state = InlineAudioPlayerState(
      activeUrl: trimmed,
      status: InlineAudioPlaybackStatus.loading,
      position: Duration.zero,
      duration: Duration.zero,
    );

    await _safeStopExistingBackend();
    if (_disposed || seq != _operationSeq) return;

    try {
      final backend = _ensureBackend();
      await backend.playUrl(trimmed);
      if (_disposed || seq != _operationSeq) return;
      if (state.status == InlineAudioPlaybackStatus.loading) {
        state = state.copyWith(
          status: InlineAudioPlaybackStatus.playing,
          clearErrorMessage: true,
        );
      }
    } catch (error) {
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(
        status: InlineAudioPlaybackStatus.error,
        errorMessage: _formatErrorMessage(error),
      );
    }
  }

  Future<void> pause() async {
    if (_disposed ||
        state.activeUrl == null ||
        state.status != InlineAudioPlaybackStatus.playing) {
      return;
    }
    final seq = _operationSeq;
    try {
      await _backend?.pause();
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(status: InlineAudioPlaybackStatus.paused);
    } catch (error) {
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(
        status: InlineAudioPlaybackStatus.error,
        errorMessage: _formatErrorMessage(error),
      );
    }
  }

  Future<void> resume() async {
    if (_disposed ||
        state.activeUrl == null ||
        state.status != InlineAudioPlaybackStatus.paused) {
      return;
    }
    final seq = _operationSeq;
    try {
      await _backend?.resume();
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(
        status: InlineAudioPlaybackStatus.playing,
        clearErrorMessage: true,
      );
    } catch (error) {
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(
        status: InlineAudioPlaybackStatus.error,
        errorMessage: _formatErrorMessage(error),
      );
    }
  }

  /// 拖动当前活跃音频的播放进度。
  Future<void> seek(String url, Duration position) async {
    final trimmed = url.trim();
    if (_disposed || state.activeUrl != trimmed) return;
    if (state.status != InlineAudioPlaybackStatus.playing &&
        state.status != InlineAudioPlaybackStatus.paused &&
        state.status != InlineAudioPlaybackStatus.completed) {
      return;
    }

    final seq = _operationSeq;
    final clamped = _clampPosition(position, state.duration);
    final nextStatus = state.status == InlineAudioPlaybackStatus.completed
        ? InlineAudioPlaybackStatus.paused
        : state.status;
    state = state.copyWith(position: clamped, status: nextStatus);

    try {
      await _backend?.seek(clamped);
    } catch (error) {
      if (_disposed || seq != _operationSeq) return;
      state = state.copyWith(
        status: InlineAudioPlaybackStatus.error,
        errorMessage: _formatErrorMessage(error),
      );
    }
  }

  /// 立即停止并释放当前音频播放资源。
  Future<void> stop() async {
    _operationSeq++;
    if (!_disposed && state != const InlineAudioPlayerState.idle()) {
      state = const InlineAudioPlayerState.idle();
    }
    await _safeStopExistingBackend();
  }

  /// 仅当操作序号未变化时停止播放（用于页面 dispose 阶段的异步安全停止）。
  Future<void> stopIfUnchanged(int expectedSeq) async {
    if (_disposed || _operationSeq != expectedSeq) return;
    await stop();
  }

  /// 在 Widget dispose 回调中安全触发停止（避免在树卸载期间同步修改 Provider）。
  void scheduleStopIfUnchanged(int expectedSeq) {
    if (_disposed || !state.hasActivePlayback) return;
    Future<void>.microtask(() => stopIfUnchanged(expectedSeq));
  }

  Future<void> _safeStopExistingBackend() async {
    final backend = _backend;
    if (backend == null) return;
    _isStoppingOldSource = true;
    try {
      await backend.stop();
    } catch (_) {
      // 忽略停止已释放或未加载音频时的底层异常。
    } finally {
      _isStoppingOldSource = false;
    }
  }

  static Future<void> _safeDispose(InlineAudioBackend backend) async {
    try {
      await backend.dispose();
    } catch (_) {
      // 忽略销毁阶段底层插件异常。
    }
  }

  static Duration _clampPosition(Duration position, Duration duration) {
    if (position < Duration.zero) return Duration.zero;
    if (duration > Duration.zero && position > duration) return duration;
    return position;
  }

  static String _formatErrorMessage(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('403') || text.contains('forbidden')) {
      return '播放被拦截，可尝试外部打开';
    }
    if (text.contains('404') || text.contains('not found')) {
      return '音频文件不存在';
    }
    if (text.contains('socket') ||
        text.contains('network') ||
        text.contains('timeout') ||
        text.contains('failed host lookup')) {
      return '网络异常，加载失败';
    }
    return '无法播放，可尝试外部打开';
  }
}
