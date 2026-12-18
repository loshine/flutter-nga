import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';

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
/// - 与 [inlineAudioPlayerProvider] 互斥，避免音视频同时出声；
/// - 离开帖子页时通过 [pauseAllEpoch] 广播统一暂停所有活跃视频。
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

class InlineVideoPlaybackNotifier extends Notifier<InlineVideoPlaybackState> {
  bool _disposed = false;

  @override
  InlineVideoPlaybackState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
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
    return const InlineVideoPlaybackState();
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
