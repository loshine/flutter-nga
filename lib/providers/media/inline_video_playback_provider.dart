import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

/// 判断当前运行平台是否支持内联视频播放（Linux 端降级为外部打开）。
bool isInlineVideoSupportedPlatform({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
}) {
  if (isWeb) return true;
  final target = platform ?? defaultTargetPlatform;
  return target != TargetPlatform.linux;
}

/// 帖子内联视频的轻量全局协调状态。
///
/// 不持有重量级原生解码器资源（控制器由各视频组件本地按需创建并在销毁时释放），
/// 仅负责：
/// - 有声/主动播放视频之间的互斥；
/// - 可见静音自动播放并发预算（最多 3 个）与离屏已暂停实例 LRU 回收预算（最多 2 个）；
/// - 与 [inlineAudioPlayerProvider] 互斥，避免音视频同时出声；
/// - 账号切换或离开帖子页时作废/暂停所有活跃与待播视频。
@immutable
class InlineVideoPlaybackState {
  const InlineVideoPlaybackState({
    this.activeAudibleToken,
    this.pauseAllEpoch = 0,
  });

  /// 当前处于有声/主动播放状态的视频实例标识。
  final String? activeAudibleToken;

  /// 全局暂停信号递增版本号。
  final int pauseAllEpoch;

  InlineVideoPlaybackState copyWith({
    String? activeAudibleToken,
    bool clearActiveAudibleToken = false,
    int? pauseAllEpoch,
  }) {
    return InlineVideoPlaybackState(
      activeAudibleToken: clearActiveAudibleToken
          ? null
          : (activeAudibleToken ?? this.activeAudibleToken),
      pauseAllEpoch: pauseAllEpoch ?? this.pauseAllEpoch,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is InlineVideoPlaybackState &&
            other.activeAudibleToken == activeAudibleToken &&
            other.pauseAllEpoch == pauseAllEpoch);
  }

  @override
  int get hashCode => Object.hash(activeAudibleToken, pauseAllEpoch);
}

final inlineVideoPlaybackProvider =
    NotifierProvider<InlineVideoPlaybackNotifier, InlineVideoPlaybackState>(
      InlineVideoPlaybackNotifier.new,
    );

class _OffscreenVideoEntry {
  const _OffscreenVideoEntry({required this.onEvict, this.canEvict});

  final VoidCallback onEvict;
  final bool Function()? canEvict;
}

class InlineVideoPlaybackNotifier extends Notifier<InlineVideoPlaybackState> {
  static const int maxVisibleAutoplayCount = 3;
  static const int maxOffscreenPausedCount = 2;

  bool _disposed = false;
  int _accountEpoch = 0;

  final Set<String> _visibleAutoplayTokens = <String>{};
  final Map<String, VoidCallback> _waitingAutoplayCallbacks =
      <String, VoidCallback>{};
  final Map<String, _OffscreenVideoEntry> _offscreenPausedEntries =
      <String, _OffscreenVideoEntry>{};
  final Map<String, VoidCallback> _activeVideoInvalidators =
      <String, VoidCallback>{};
  bool _slotNotifyScheduled = false;

  int get accountEpoch => _accountEpoch;

  @visibleForTesting
  int get activeVisibleAutoplayCount => _visibleAutoplayTokens.length;

  @visibleForTesting
  int get offscreenPausedCount => _offscreenPausedEntries.length;

  @visibleForTesting
  List<String> get offscreenPausedTokens =>
      List<String>.unmodifiable(_offscreenPausedEntries.keys);

  @override
  InlineVideoPlaybackState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _visibleAutoplayTokens.clear();
      _waitingAutoplayCallbacks.clear();
      _offscreenPausedEntries.clear();
      _activeVideoInvalidators.clear();
    });
    // 内联音频开始播放时自动暂停所有活跃视频，避免音视频混音且不引入循环依赖。
    ref.listen<InlineAudioPlaybackStatus>(
      inlineAudioPlayerProvider.select((s) => s.status),
      (previous, next) {
        if (next == InlineAudioPlaybackStatus.playing &&
            previous != InlineAudioPlaybackStatus.playing) {
          pauseAll();
        }
      },
    );
    // 切换登录账号或退出时立即作废旧账号活跃视频及在途请求，避免跨账号残留。
    ref.listen<int>(accountSessionVersionProvider, (previous, next) {
      if (previous != null && previous != next) {
        invalidateAccountSession();
      }
    });
    return const InlineVideoPlaybackState();
  }

  /// 登记处于初始化或已就绪状态的视频实例，供账号切换时统一作废。
  void registerActiveVideo(
    String token, {
    required VoidCallback onAccountInvalidated,
  }) {
    if (_disposed) return;
    _activeVideoInvalidators[token] = onAccountInvalidated;
  }

  /// 注销视频实例的全部协调状态。
  void unregisterVideo(String token) {
    _activeVideoInvalidators.remove(token);
    _offscreenPausedEntries.remove(token);
    releaseVisibleAutoplay(token);
  }

  /// 申请可见静音自动播放名额（最多 3 个并发）；无空余名额时登记回调待释放后唤醒。
  bool tryAcquireVisibleAutoplay(
    String token, {
    VoidCallback? onSlotAvailable,
  }) {
    if (_disposed) return false;
    _offscreenPausedEntries.remove(token);
    if (_visibleAutoplayTokens.contains(token)) {
      _waitingAutoplayCallbacks.remove(token);
      return true;
    }
    if (_visibleAutoplayTokens.length < maxVisibleAutoplayCount) {
      _visibleAutoplayTokens.add(token);
      _waitingAutoplayCallbacks.remove(token);
      return true;
    }
    if (onSlotAvailable != null) {
      _waitingAutoplayCallbacks[token] = onSlotAvailable;
    }
    return false;
  }

  /// 释放可见静音自动播放名额，并在空出名额时按 FIFO 唤醒等待中的可见实例。
  void releaseVisibleAutoplay(String token) {
    _waitingAutoplayCallbacks.remove(token);
    final removed = _visibleAutoplayTokens.remove(token);
    if (removed &&
        !_disposed &&
        _visibleAutoplayTokens.length < maxVisibleAutoplayCount &&
        _waitingAutoplayCallbacks.isNotEmpty) {
      _scheduleNextAutoplaySlot();
    }
  }

  void _scheduleNextAutoplaySlot() {
    if (_slotNotifyScheduled || _disposed) return;
    _slotNotifyScheduled = true;
    scheduleMicrotask(() {
      _slotNotifyScheduled = false;
      if (_disposed) return;
      while (_visibleAutoplayTokens.length < maxVisibleAutoplayCount &&
          _waitingAutoplayCallbacks.isNotEmpty) {
        final nextToken = _waitingAutoplayCallbacks.keys.first;
        final callback = _waitingAutoplayCallbacks.remove(nextToken)!;
        callback();
      }
    });
  }

  /// 标记视频进入视口（不再属于离屏暂停池）。
  void markInViewport(String token) {
    _offscreenPausedEntries.remove(token);
  }

  /// 登记离屏已暂停且已初始化的视频实例；超出上限（2 个）时按 LRU 淘汰最久未用实例。
  void markOffscreenPaused(
    String token, {
    required VoidCallback onEvict,
    bool Function()? canEvict,
  }) {
    if (_disposed) return;
    releaseVisibleAutoplay(token);
    if (canEvict != null && !canEvict()) {
      _offscreenPausedEntries.remove(token);
      return;
    }
    _offscreenPausedEntries.remove(token);
    _offscreenPausedEntries[token] = _OffscreenVideoEntry(
      onEvict: onEvict,
      canEvict: canEvict,
    );
    _evictExcessOffscreenPaused();
  }

  void _evictExcessOffscreenPaused() {
    while (_offscreenPausedEntries.length > maxOffscreenPausedCount) {
      final oldestToken = _offscreenPausedEntries.keys.first;
      final entry = _offscreenPausedEntries.remove(oldestToken)!;
      if (entry.canEvict?.call() ?? true) {
        entry.onEvict();
      }
    }
  }

  /// 账号切换或登出时递增账号代数，立即释放当前所有活跃/待播视频并通知自建原生平台。
  void invalidateAccountSession() {
    if (_disposed) return;
    final nextEpoch = ++_accountEpoch;
    _visibleAutoplayTokens.clear();
    _waitingAutoplayCallbacks.clear();
    _offscreenPausedEntries.clear();
    final invalidators = _activeVideoInvalidators.values.toList(
      growable: false,
    );
    _activeVideoInvalidators.clear();
    pauseAll();
    for (final invalidate in invalidators) {
      invalidate();
    }
    final platform = VideoPlayerPlatform.instance;
    if (platform is NgaNativeVideoPlayerPlatform) {
      unawaited(platform.invalidateAccountSession(accountEpoch: nextEpoch));
    }
  }

  /// 登记某个视频开始有声/主动播放：互斥其它有声视频，并停止正在播放的内联音频。
  void activateAudibleVideo(String token) {
    if (_disposed) return;
    if (state.activeAudibleToken != token) {
      state = state.copyWith(activeAudibleToken: token);
    }
    final audioState = ref.read(inlineAudioPlayerProvider);
    if (audioState.hasActivePlayback) {
      ref.read(inlineAudioPlayerProvider.notifier).scheduleStop();
    }
  }

  /// 释放某个视频的有声活跃标记（仅在仍是当前活跃项时清除）。
  void releaseAudibleVideo(String token) {
    if (_disposed || state.activeAudibleToken != token) return;
    state = state.copyWith(clearActiveAudibleToken: true);
  }

  /// 立即广播暂停所有活跃内联视频。
  void pauseAll() {
    if (_disposed) return;
    state = state.copyWith(
      clearActiveAudibleToken: true,
      pauseAllEpoch: state.pauseAllEpoch + 1,
    );
  }

  /// 延迟到微任务后广播暂停，供页面 `dispose` / `useEffect` 清理阶段安全调用。
  void schedulePauseAll() {
    Future<void>.microtask(pauseAll);
  }
}
