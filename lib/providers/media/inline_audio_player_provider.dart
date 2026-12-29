import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

/// 帖子楼层内联音频的播放状态。
enum InlineAudioPlaybackStatus {
  idle,
  loading,
  playing,
  paused,
  completed,
  error,
}

/// 底层播放器事件状态（用于与具体原生播放实现解耦并支持纯 Dart 单元测试）。
enum InlineAudioBackendState { stopped, playing, paused, completed, disposed }

/// 底层音频播放抽象接口，默认由 [NativePlayerBackend] 实现。
abstract class InlineAudioBackend {
  /// 原生后端是否在真正就绪（readyToPlay / STATE_READY）后再推送 `playing` 状态。
  ///
  /// 为 `true` 时，[InlineAudioPlayerNotifier.play] 会保持 `loading` 直到后端推送状态或错误；
  /// 为 `false` 时，兼容在 `playUrl` 返回后即认为进入播放态的测试替身。
  bool get emitsPreparedState => false;

  Stream<Duration> get onPositionChanged;
  Stream<Duration> get onBufferedPositionChanged => const Stream.empty();
  Stream<double?> get onBufferedRatioChanged => const Stream.empty();
  Stream<Duration> get onDurationChanged;
  Stream<bool> get onSeekCapabilityChanged => const Stream.empty();
  Stream<void> get onPlayerComplete;
  Stream<InlineAudioBackendState> get onStateChanged;
  Stream<Object> get onError => const Stream.empty();

  Future<void> playUrl(String url);
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

/// 全局内联音频播放状态（全局互斥单实例）。
@immutable
class InlineAudioPlayerState {
  const InlineAudioPlayerState({
    this.activeUrl,
    this.status = InlineAudioPlaybackStatus.idle,
    this.position = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.bufferedRatio,
    this.duration = Duration.zero,
    this.canSeek,
    this.errorMessage,
  });

  const InlineAudioPlayerState.idle() : this();

  final String? activeUrl;
  final InlineAudioPlaybackStatus status;
  final Duration position;
  final Duration bufferedPosition;

  /// 原生回报的字节级或时间级缓冲比例（`0.0..1.0`），在总时长尚未解析或完整缓存命中时也能显示缓冲轨。
  final double? bufferedRatio;

  final Duration duration;

  /// 原生回报的可寻址能力；为空时回退按 `duration > Duration.zero` 判断。
  final bool? canSeek;

  final String? errorMessage;

  bool get hasActivePlayback =>
      activeUrl != null && status != InlineAudioPlaybackStatus.idle;

  /// 当前有效的缓冲进度比例（`0.0..1.0`）。
  double get effectiveBufferedProgress {
    if (status == InlineAudioPlaybackStatus.completed) return 1.0;
    double ratio = 0.0;
    if (duration > Duration.zero && bufferedPosition > Duration.zero) {
      ratio = (bufferedPosition.inMilliseconds / duration.inMilliseconds).clamp(
        0.0,
        1.0,
      );
    }
    final reported = bufferedRatio;
    if (reported != null && reported > ratio) {
      ratio = reported.clamp(0.0, 1.0);
    }
    return ratio;
  }

  /// 当前是否允许拖动进度条。
  bool get effectiveCanSeek {
    if (duration <= Duration.zero) return false;
    final seekableStatus =
        status == InlineAudioPlaybackStatus.playing ||
        status == InlineAudioPlaybackStatus.paused ||
        status == InlineAudioPlaybackStatus.completed;
    if (!seekableStatus) return false;
    return canSeek ?? true;
  }

  InlineAudioPlayerState copyWith({
    String? activeUrl,
    InlineAudioPlaybackStatus? status,
    Duration? position,
    Duration? bufferedPosition,
    double? bufferedRatio,
    bool clearBufferedRatio = false,
    Duration? duration,
    bool? canSeek,
    bool clearCanSeek = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return InlineAudioPlayerState(
      activeUrl: activeUrl ?? this.activeUrl,
      status: status ?? this.status,
      position: position ?? this.position,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      bufferedRatio: clearBufferedRatio
          ? null
          : (bufferedRatio ?? this.bufferedRatio),
      duration: duration ?? this.duration,
      canSeek: clearCanSeek ? null : (canSeek ?? this.canSeek),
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
            other.bufferedPosition == bufferedPosition &&
            other.bufferedRatio == bufferedRatio &&
            other.duration == duration &&
            other.canSeek == canSeek &&
            other.errorMessage == errorMessage);
  }

  @override
  int get hashCode => Object.hash(
    activeUrl,
    status,
    position,
    bufferedPosition,
    bufferedRatio,
    duration,
    canSeek,
    errorMessage,
  );
}

/// 后端工厂 Provider，测试时可通过 override 注入假实现。
final inlineAudioBackendFactoryProvider =
    Provider<InlineAudioBackend Function()>((ref) => NativePlayerBackend.new);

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

  @override
  InlineAudioPlayerState build() {
    _disposed = false;
    // 切换登录账号时停止旧账号下的音频会话，避免携带旧账号 Cookie/缓存上下文继续播放。
    ref.listen<int>(accountSessionVersionProvider, (previous, next) {
      if (previous != null && previous != next && state.hasActivePlayback) {
        unawaited(stop());
      }
    });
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
      backend.onBufferedPositionChanged.listen((buffered) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        if (state.status == InlineAudioPlaybackStatus.idle ||
            state.status == InlineAudioPlaybackStatus.error) {
          return;
        }
        final clamped = _clampPosition(buffered, state.duration);
        if (clamped == state.bufferedPosition) return;
        state = state.copyWith(bufferedPosition: clamped);
      }),
      backend.onBufferedRatioChanged.listen((ratio) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        if (state.status == InlineAudioPlaybackStatus.idle ||
            state.status == InlineAudioPlaybackStatus.error) {
          return;
        }
        final clamped = ratio?.clamp(0.0, 1.0);
        if (clamped == state.bufferedRatio) return;
        state = state.copyWith(
          bufferedRatio: clamped,
          clearBufferedRatio: clamped == null,
        );
      }),
      backend.onSeekCapabilityChanged.listen((canSeek) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        if (canSeek == state.canSeek) return;
        state = state.copyWith(canSeek: canSeek);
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
        _markCompleted();
      }),
      backend.onStateChanged.listen((backendState) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        switch (backendState) {
          case InlineAudioBackendState.playing:
            if (state.status == InlineAudioPlaybackStatus.loading ||
                state.status == InlineAudioPlaybackStatus.paused ||
                state.status == InlineAudioPlaybackStatus.completed) {
              state = state.copyWith(
                status: InlineAudioPlaybackStatus.playing,
                clearErrorMessage: true,
              );
            }
          case InlineAudioBackendState.paused:
            if (state.status == InlineAudioPlaybackStatus.playing ||
                state.status == InlineAudioPlaybackStatus.loading) {
              state = state.copyWith(status: InlineAudioPlaybackStatus.paused);
            }
          case InlineAudioBackendState.completed:
            _markCompleted();
          case InlineAudioBackendState.stopped:
            // 原生后端带 sessionId 隔离，系统播控（锁屏/通知栏/键盘）主动停止时同步复位 UI。
            if (backend.emitsPreparedState && state.hasActivePlayback) {
              state = const InlineAudioPlayerState.idle();
            }
          case InlineAudioBackendState.disposed:
            break;
        }
      }),
      backend.onError.listen((error) {
        if (_disposed || _isStoppingOldSource || state.activeUrl == null) {
          return;
        }
        state = state.copyWith(
          status: InlineAudioPlaybackStatus.error,
          errorMessage: _formatErrorMessage(error),
        );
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
      bufferedPosition: Duration.zero,
      duration: Duration.zero,
    );

    await _safeStopExistingBackend();
    if (_disposed || seq != _operationSeq) return;

    try {
      final backend = _ensureBackend();
      await backend.playUrl(trimmed);
      if (_disposed || seq != _operationSeq) return;
      if (!backend.emitsPreparedState &&
          state.status == InlineAudioPlaybackStatus.loading) {
        state = state.copyWith(
          status: InlineAudioPlaybackStatus.playing,
          clearErrorMessage: true,
        );
      }
    } catch (error) {
      _setErrorIfCurrent(seq, error);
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
      _setErrorIfCurrent(seq, error);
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
      _setErrorIfCurrent(seq, error);
    }
  }

  /// 拖动当前活跃音频的播放进度。
  Future<void> seek(String url, Duration position) async {
    final trimmed = url.trim();
    if (_disposed || state.activeUrl != trimmed) return;
    if (!state.effectiveCanSeek &&
        !(state.duration == Duration.zero &&
            (state.status == InlineAudioPlaybackStatus.playing ||
                state.status == InlineAudioPlaybackStatus.paused ||
                state.status == InlineAudioPlaybackStatus.completed))) {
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
      _setErrorIfCurrent(seq, error);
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

  /// 在 Widget dispose 回调中安全触发停止（避免在树卸载期间同步修改 Provider，
  /// 且若微任务执行前已开始新播放，则不误杀新音频）。
  void scheduleStop() {
    if (_disposed || !state.hasActivePlayback) return;
    final expectedSeq = _operationSeq;
    Future<void>.microtask(() async {
      if (_disposed || _operationSeq != expectedSeq) return;
      await stop();
    });
  }

  void _markCompleted() {
    state = state.copyWith(
      status: InlineAudioPlaybackStatus.completed,
      position: state.duration > Duration.zero
          ? state.duration
          : state.position,
      bufferedPosition: state.duration > Duration.zero
          ? state.duration
          : state.bufferedPosition,
      bufferedRatio: 1.0,
      clearErrorMessage: true,
    );
  }

  void _setErrorIfCurrent(int expectedSeq, Object error) {
    if (_disposed || expectedSeq != _operationSeq) return;
    state = state.copyWith(
      status: InlineAudioPlaybackStatus.error,
      errorMessage: _formatErrorMessage(error),
    );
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
    if (error is PlayerException) {
      return error.message;
    }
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
