import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/utils/native_video_pip_service.dart';

/// 系统级画中画底层通道 Provider，单测中可 override 注入替身。
final videoPipBackendProvider = Provider<VideoPipBackend>(
  (ref) => NativeVideoPipBackend.instance,
);

/// 判断当前平台在进入系统 PiP 时是否需要 Flutter 根部纯视频覆盖层（仅 Android Activity 级缩窗）。
bool usesAndroidFullscreenPipOverlay({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
}) {
  if (isWeb) return false;
  return (platform ?? defaultTargetPlatform) == TargetPlatform.android;
}

/// 可进入系统画中画的标准视频候选上下文。
@immutable
class VideoPipCandidate {
  const VideoPipCandidate({
    required this.ownerToken,
    required this.url,
    required this.title,
    required this.controller,
    required this.aspectRatio,
    this.onDownload,
    this.onOpenExternal,
  });

  final String ownerToken;
  final String url;
  final String title;
  final NgaVideoController controller;
  final double aspectRatio;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  int get playerId => controller.nativePlayerId;

  (int width, int height) resolvePixelDimensions() {
    final size = controller.value.size;
    if (size.width > 0 && size.height > 0) {
      return (size.width.round(), size.height.round());
    }
    final safeRatio = (aspectRatio.isFinite && aspectRatio > 0)
        ? aspectRatio
        : (16 / 9);
    return ((safeRatio * 1000).round().clamp(100, 10000), 1000);
  }
}

/// 正在系统画中画中播放（或等待独立全屏还原）的视频会话。
@immutable
class VideoPipSession {
  const VideoPipSession({
    required this.ownerToken,
    required this.url,
    required this.title,
    required this.playerId,
    required this.aspectRatio,
    required this.controller,
    this.isDetachedFromOwner = false,
    this.onDownload,
    this.onOpenExternal,
  });

  final String ownerToken;
  final String url;
  final String title;
  final int playerId;
  final double aspectRatio;
  final NgaVideoController controller;

  /// 原楼层 `NgaVideoPlayer` 是否已经从 Widget 树销毁；为 true 时控制器所有权归 [VideoPipNotifier]。
  final bool isDetachedFromOwner;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  VideoPipSession copyWith({double? aspectRatio, bool? isDetachedFromOwner}) {
    return VideoPipSession(
      ownerToken: ownerToken,
      url: url,
      title: title,
      playerId: playerId,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      controller: controller,
      isDetachedFromOwner: isDetachedFromOwner ?? this.isDetachedFromOwner,
      onDownload: onDownload,
      onOpenExternal: onOpenExternal,
    );
  }
}

@immutable
class VideoPipState {
  const VideoPipState({
    this.isSupported = false,
    this.isActive = false,
    this.isEntering = false,
    this.isAndroidOverlayActive = false,
    this.session,
    this.restoreRequestEpoch = 0,
    this.pendingDetachedRestore,
  });

  final bool isSupported;
  final bool isActive;
  final bool isEntering;
  final bool isAndroidOverlayActive;
  final VideoPipSession? session;

  /// iOS / macOS 在原楼层已卸载时触发独立全屏还原的递增版本号。
  final int restoreRequestEpoch;
  final VideoPipSession? pendingDetachedRestore;

  VideoPipState copyWith({
    bool? isSupported,
    bool? isActive,
    bool? isEntering,
    bool? isAndroidOverlayActive,
    VideoPipSession? session,
    bool clearSession = false,
    int? restoreRequestEpoch,
    VideoPipSession? pendingDetachedRestore,
    bool clearPendingDetachedRestore = false,
  }) {
    return VideoPipState(
      isSupported: isSupported ?? this.isSupported,
      isActive: isActive ?? this.isActive,
      isEntering: isEntering ?? this.isEntering,
      isAndroidOverlayActive:
          isAndroidOverlayActive ?? this.isAndroidOverlayActive,
      session: clearSession ? null : (session ?? this.session),
      restoreRequestEpoch: restoreRequestEpoch ?? this.restoreRequestEpoch,
      pendingDetachedRestore: clearPendingDetachedRestore
          ? null
          : (pendingDetachedRestore ?? this.pendingDetachedRestore),
    );
  }
}

final videoPipProvider = NotifierProvider<VideoPipNotifier, VideoPipState>(
  VideoPipNotifier.new,
);

/// 全局系统级画中画状态机与播放器所有权托管控制器。
class VideoPipNotifier extends Notifier<VideoPipState> {
  static const Duration _remoteSeekDelta = Duration(seconds: 10);

  bool _disposed = false;
  late VideoPipBackend _backend;
  StreamSubscription<VideoPipNativeEvent>? _eventSub;

  VideoPipCandidate? _autoEnterCandidate;
  final Set<String> _detachedOwnerTokens = <String>{};
  VideoPipSession? _trackedSession;
  VideoPipSession? _trackedPendingDetachedRestore;
  NgaVideoController? _observedController;
  bool? _lastSyncedPlaying;
  int _lastSyncedWidth = 0;
  int _lastSyncedHeight = 0;
  int? _pendingRestorePlayerId;

  void _setState(VideoPipState next) {
    _trackedSession = next.session;
    _trackedPendingDetachedRestore = next.pendingDetachedRestore;
    state = next;
  }

  @override
  VideoPipState build() {
    _disposed = false;
    _backend = ref.watch(videoPipBackendProvider);
    _autoEnterCandidate = null;
    _trackedSession = null;
    _trackedPendingDetachedRestore = null;
    _pendingRestorePlayerId = null;

    _eventSub?.cancel();
    _eventSub = _backend.events.listen(_handleNativeEvent);
    _detachedOwnerTokens.clear();

    ref.onDispose(() {
      _disposed = true;
      unawaited(_eventSub?.cancel());
      _eventSub = null;
      _detachControllerObserver();
      _autoEnterCandidate = null;
      final session = _trackedSession;
      final pending = _trackedPendingDetachedRestore;
      _trackedSession = null;
      _trackedPendingDetachedRestore = null;
      if (session != null &&
          _isSessionDetached(session) &&
          !session.controller.isDisposed) {
        unawaited(session.controller.dispose());
      }
      if (pending != null &&
          _isSessionDetached(pending) &&
          !identical(pending.controller, session?.controller) &&
          !pending.controller.isDisposed) {
        unawaited(pending.controller.dispose());
      }
      _detachedOwnerTokens.clear();
    });

    // 音频开始播放时自动退出画中画，避免音视频同时出声。
    ref.listen<InlineAudioPlaybackStatus>(
      inlineAudioPlayerProvider.select((s) => s.status),
      (previous, next) {
        if (next == InlineAudioPlaybackStatus.playing &&
            previous != InlineAudioPlaybackStatus.playing) {
          unawaited(stopPipIfActive(pauseVideo: true));
        }
      },
    );

    // 账号切换或退出时立即退出并作废画中画会话。
    ref.listen<int>(accountSessionVersionProvider, (previous, next) {
      if (previous != null && previous != next) {
        unawaited(invalidateForAccountChange());
      }
    });

    unawaited(_probeSupport());
    return const VideoPipState();
  }

  Future<void> _probeSupport() async {
    final supported = await _backend.isSupported();
    if (_disposed || !ref.mounted) return;
    if (state.isSupported != supported) {
      _setState(state.copyWith(isSupported: supported));
    }
  }

  bool get _isAndroidOverlayPlatform => usesAndroidFullscreenPipOverlay();

  /// 指定楼层视频是否正处于系统画中画（或手动进入过渡期）。
  bool isTokenInPipOrEntering(String ownerToken) {
    final session = state.session;
    if (session == null || session.ownerToken != ownerToken) return false;
    return state.isActive || state.isEntering;
  }

  /// 指定楼层视频是否被登记为退后台自动进入画中画的当前候选。
  bool isTokenAutoEnterCandidate(String ownerToken) {
    final candidate = _autoEnterCandidate;
    if (candidate == null || candidate.ownerToken != ownerToken) return false;
    if (!state.isSupported || candidate.controller.isDisposed) return false;
    return candidate.controller.wantsPlay ||
        candidate.controller.value.isPlaying;
  }

  /// 登记或更新当前正在播放的标准视频，供退后台自动进入系统画中画使用。
  void syncAutoEnterCandidate(VideoPipCandidate candidate) {
    if (_disposed || !state.isSupported) return;
    if (candidate.controller.isDisposed ||
        !candidate.controller.value.isInitialized ||
        candidate.playerId < 0) {
      return;
    }

    // 如果另一个视频已处于 PiP 且不是本视频，当新标准视频开始播放时自动退出旧 PiP。
    final activeSession = state.session;
    if (activeSession != null &&
        activeSession.playerId != candidate.playerId &&
        activeSession.ownerToken != candidate.ownerToken &&
        (state.isActive || state.isEntering)) {
      unawaited(stopPipIfActive(pauseVideo: true));
    }

    _autoEnterCandidate = candidate;
    final (w, h) = candidate.resolvePixelDimensions();
    final isPlaying =
        candidate.controller.wantsPlay || candidate.controller.value.isPlaying;
    unawaited(
      _backend.setAutoEnterConfig(
        enabled: true,
        playerId: candidate.playerId,
        width: w,
        height: h,
        isPlaying: isPlaying,
      ),
    );
  }

  /// 取消指定视频的退后台自动进入画中画资格。
  void clearAutoEnterCandidate(String ownerToken) {
    if (_disposed) return;
    if (_autoEnterCandidate?.ownerToken != ownerToken) return;
    _autoEnterCandidate = null;
    if (state.isActive || state.isEntering) return;
    unawaited(_backend.setAutoEnterConfig(enabled: false));
  }

  /// 手动请求将指定视频切入系统级画中画。
  Future<bool> enterPip(VideoPipCandidate candidate) async {
    if (_disposed || !state.isSupported) return false;
    final controller = candidate.controller;
    if (controller.isDisposed ||
        !controller.value.isInitialized ||
        controller.nativePlayerId < 0) {
      return false;
    }

    // 若已有另一条视频在画中画中，先结束旧会话。
    final existing = state.session;
    if (existing != null &&
        existing.ownerToken != candidate.ownerToken &&
        (state.isActive || state.isEntering)) {
      await stopPipIfActive(pauseVideo: true);
      if (_disposed) return false;
    }

    // 互斥停止内联音频与其他有声视频。
    ref
        .read(inlineVideoPlaybackProvider.notifier)
        .activateAudibleVideo(candidate.ownerToken);

    // 若视频已停在结尾，进入画中画前从头继续播放。
    if (isVideoPositionAtEnd(controller.value)) {
      unawaited(controller.play());
    }

    final (width, height) = candidate.resolvePixelDimensions();
    final isPlaying = controller.wantsPlay || controller.value.isPlaying;
    final session = VideoPipSession(
      ownerToken: candidate.ownerToken,
      url: candidate.url,
      title: candidate.title,
      playerId: candidate.playerId,
      aspectRatio: candidate.aspectRatio,
      controller: controller,
      onDownload: candidate.onDownload,
      onOpenExternal: candidate.onOpenExternal,
    );

    _autoEnterCandidate = candidate;
    _attachControllerObserver(controller);
    _setState(
      state.copyWith(
        isEntering: true,
        isActive: false,
        isAndroidOverlayActive: false,
        session: session,
        clearPendingDetachedRestore: true,
      ),
    );

    final ok = await _backend.enterPip(
      playerId: session.playerId,
      width: width,
      height: height,
      isPlaying: isPlaying,
    );
    if (_disposed || !ref.mounted) return false;

    if (!ok) {
      if (state.session?.ownerToken == session.ownerToken && !state.isActive) {
        _detachControllerObserver();
        _setState(
          state.copyWith(
            isEntering: false,
            isActive: false,
            isAndroidOverlayActive: false,
            clearSession: true,
          ),
        );
      }
      return false;
    }

    // Android 在 enterPictureInPictureMode 返回 true 时立刻激活纯视频覆盖层，避免过渡闪烁。
    if (_isAndroidOverlayPlatform &&
        state.session?.ownerToken == session.ownerToken) {
      _setState(
        state.copyWith(
          isEntering: false,
          isActive: true,
          isAndroidOverlayActive: true,
        ),
      );
    }
    return true;
  }

  /// 在系统画中画期间平滑热替换底层控制器（如 Android Exynos 播完后重播/快退重建播放器）。
  void replaceSessionController(VideoPipCandidate candidate) {
    if (_disposed) return;
    final current = state.session;
    if (current == null || current.ownerToken != candidate.ownerToken) return;
    if (candidate.controller.isDisposed ||
        !candidate.controller.value.isInitialized ||
        candidate.playerId < 0) {
      return;
    }

    _detachedOwnerTokens.remove(candidate.ownerToken);
    _autoEnterCandidate = candidate;
    _attachControllerObserver(candidate.controller);

    final (width, height) = candidate.resolvePixelDimensions();
    final isPlaying =
        candidate.controller.wantsPlay || candidate.controller.value.isPlaying;
    _lastSyncedPlaying = isPlaying;
    _lastSyncedWidth = width;
    _lastSyncedHeight = height;

    final nextSession = VideoPipSession(
      ownerToken: candidate.ownerToken,
      url: candidate.url,
      title: candidate.title,
      playerId: candidate.playerId,
      aspectRatio: candidate.aspectRatio,
      controller: candidate.controller,
      isDetachedFromOwner: false,
      onDownload: candidate.onDownload,
      onOpenExternal: candidate.onOpenExternal,
    );
    _setState(state.copyWith(session: nextSession));

    unawaited(
      _backend.updatePlaybackState(
        playerId: candidate.playerId,
        isPlaying: isPlaying,
        width: width,
        height: height,
        replaceActivePlayer: true,
      ),
    );
    unawaited(
      _backend.setAutoEnterConfig(
        enabled: true,
        playerId: candidate.playerId,
        width: width,
        height: height,
        isPlaying: isPlaying,
      ),
    );
  }

  /// 主动退出系统画中画（例如点击楼层卡片上的「收回」按钮）。
  Future<void> exitPip() async {
    if (_disposed || (!state.isActive && !state.isEntering)) return;
    await _backend.exitPip();
  }

  /// 停止并清理当前画中画会话（供音视频互斥、切新视频调用）。
  Future<void> stopPipIfActive({required bool pauseVideo}) async {
    if (_disposed) return;
    final session = state.session;
    if (session == null && !state.isActive && !state.isEntering) return;

    if (pauseVideo && session != null && !session.controller.isDisposed) {
      unawaited(session.controller.pause());
    }
    if (state.isActive || state.isEntering) {
      await _backend.exitPip();
    }
    if (_disposed || !ref.mounted) return;
    _finalizeSession(disposeIfDetached: true);
  }

  /// 账号切换或登出时强制退出画中画并释放已托管的旧账号视频控制器。
  Future<void> invalidateForAccountChange() async {
    if (_disposed) return;
    _autoEnterCandidate = null;
    unawaited(_backend.setAutoEnterConfig(enabled: false));
    await stopPipIfActive(pauseVideo: true);
    if (_disposed || !ref.mounted) return;
    final pending = state.pendingDetachedRestore;
    if (pending != null) {
      if (pending.isDetachedFromOwner && !pending.controller.isDisposed) {
        unawaited(pending.controller.dispose());
      }
      _setState(state.copyWith(clearPendingDetachedRestore: true));
    }
  }

  bool _isSessionDetached(VideoPipSession session) =>
      session.isDetachedFromOwner ||
      _detachedOwnerTokens.contains(session.ownerToken);

  /// 原楼层 `NgaVideoPlayer` 销毁时调用：若正处于画中画中，接管控制器所有权返回 `true`。
  ///
  /// 仅写内部集合，避免在 Widget `dispose()` 锁定树期间同步触发 Riverpod 监听者重建。
  bool detachOwner(String ownerToken) {
    if (_disposed) return false;
    final session = state.session;
    if (session == null ||
        session.ownerToken != ownerToken ||
        (!state.isActive && !state.isEntering)) {
      return false;
    }
    if (_autoEnterCandidate?.ownerToken == ownerToken) {
      _autoEnterCandidate = null;
    }
    _detachedOwnerTokens.add(ownerToken);
    return true;
  }

  /// 由 `MyApp` 消费独立全屏还原请求并接管托管控制器所有权。
  VideoPipSession? consumePendingDetachedRestore() {
    final pending = state.pendingDetachedRestore;
    if (pending == null) return null;
    _setState(state.copyWith(clearPendingDetachedRestore: true));
    return pending;
  }

  void _attachControllerObserver(NgaVideoController controller) {
    if (identical(_observedController, controller)) return;
    _detachControllerObserver();
    _observedController = controller;
    _lastSyncedPlaying = null;
    _lastSyncedWidth = 0;
    _lastSyncedHeight = 0;
    controller.addListener(_onObservedControllerChanged);
  }

  void _detachControllerObserver() {
    _observedController?.removeListener(_onObservedControllerChanged);
    _observedController = null;
    _lastSyncedPlaying = null;
    _lastSyncedWidth = 0;
    _lastSyncedHeight = 0;
  }

  void _onObservedControllerChanged() {
    if (_disposed) return;
    final session = state.session;
    final controller = _observedController;
    if (session == null ||
        controller == null ||
        controller.isDisposed ||
        !identical(session.controller, controller)) {
      return;
    }

    final val = controller.value;
    final isPlaying = val.isPlaying;
    final width = val.size.width > 0 ? val.size.width.round() : 0;
    final height = val.size.height > 0 ? val.size.height.round() : 0;
    if (_lastSyncedPlaying != isPlaying ||
        _lastSyncedWidth != width ||
        _lastSyncedHeight != height) {
      _lastSyncedPlaying = isPlaying;
      _lastSyncedWidth = width;
      _lastSyncedHeight = height;
      unawaited(
        _backend.updatePlaybackState(
          playerId: session.playerId,
          isPlaying: isPlaying,
          width: width > 0 ? width : null,
          height: height > 0 ? height : null,
        ),
      );
    }

    if (val.size.width > 0 && val.size.height > 0) {
      final nextRatio = val.aspectRatio;
      if ((nextRatio - session.aspectRatio).abs() > 0.01) {
        _setState(
          state.copyWith(session: session.copyWith(aspectRatio: nextRatio)),
        );
      }
    }
  }

  void _handleNativeEvent(VideoPipNativeEvent event) {
    if (_disposed || !ref.mounted) return;
    switch (event) {
      case VideoPipModeChangedEvent():
        _handleModeChanged(event);
      case VideoPipRestoreRequestedEvent():
        _handleRestoreRequested(event.playerId);
      case VideoPipRemoteActionEvent():
        unawaited(_handleRemoteAction(event));
    }
  }

  void _handleModeChanged(VideoPipModeChangedEvent event) {
    if (event.active) {
      // 可能是退后台自动进入画中画：如果尚无 session，从自动进入候选提升为活跃会话。
      var session = state.session;
      if (session == null) {
        final candidate = _autoEnterCandidate;
        if (candidate != null &&
            !candidate.controller.isDisposed &&
            (event.playerId == null || candidate.playerId == event.playerId)) {
          session = VideoPipSession(
            ownerToken: candidate.ownerToken,
            url: candidate.url,
            title: candidate.title,
            playerId: candidate.playerId,
            aspectRatio: candidate.aspectRatio,
            controller: candidate.controller,
            onDownload: candidate.onDownload,
            onOpenExternal: candidate.onOpenExternal,
          );
          _attachControllerObserver(candidate.controller);
        }
      }
      if (session == null) return;
      _setState(
        state.copyWith(
          isActive: true,
          isEntering: false,
          isAndroidOverlayActive: _isAndroidOverlayPlatform,
          session: session,
        ),
      );
      return;
    }

    // 退出或启动失败
    final session = state.session;
    if (session == null) {
      if (event.reason == VideoPipModeReason.closed) {
        final candidate = _autoEnterCandidate;
        if (candidate != null &&
            !candidate.controller.isDisposed &&
            (event.playerId == null || candidate.playerId == event.playerId)) {
          unawaited(candidate.controller.pause());
        }
      }
      _setState(
        state.copyWith(
          isActive: false,
          isEntering: false,
          isAndroidOverlayActive: false,
        ),
      );
      return;
    }

    if (event.reason == VideoPipModeReason.closed) {
      // 用户主动关闭小窗：暂停视频；若原楼层已销毁，由全局状态机释放控制器。
      if (!session.controller.isDisposed) {
        unawaited(session.controller.pause());
      }
      _finalizeSession(disposeIfDetached: true);
      return;
    }

    if (event.reason == VideoPipModeReason.failed) {
      _finalizeSession(disposeIfDetached: true);
      return;
    }

    // restored：若原楼层已卸载且尚未触发独立全屏还原（如 macOS 直接 DidStop），在此兜底触发。
    final alreadyTriggeredRestore = _pendingRestorePlayerId == session.playerId;
    _pendingRestorePlayerId = null;
    if (_isSessionDetached(session) &&
        !alreadyTriggeredRestore &&
        !session.controller.isDisposed) {
      _detachedOwnerTokens.remove(session.ownerToken);
      _detachControllerObserver();
      _setState(
        state.copyWith(
          isActive: false,
          isEntering: false,
          isAndroidOverlayActive: false,
          clearSession: true,
          restoreRequestEpoch: state.restoreRequestEpoch + 1,
          pendingDetachedRestore: session.copyWith(isDetachedFromOwner: true),
        ),
      );
      return;
    }

    _finalizeSession(disposeIfDetached: false);
  }

  void _handleRestoreRequested(int playerId) {
    final session = state.session;
    if (session == null || session.playerId != playerId) {
      unawaited(_backend.completeRestore(playerId: playerId, restored: false));
      return;
    }

    if (_isSessionDetached(session) && !session.controller.isDisposed) {
      _pendingRestorePlayerId = playerId;
      _detachedOwnerTokens.remove(session.ownerToken);
      _detachControllerObserver();
      _setState(
        state.copyWith(
          restoreRequestEpoch: state.restoreRequestEpoch + 1,
          pendingDetachedRestore: session.copyWith(isDetachedFromOwner: true),
        ),
      );
    }

    unawaited(_backend.completeRestore(playerId: playerId, restored: true));
  }

  Future<void> _handleRemoteAction(VideoPipRemoteActionEvent event) async {
    final session = state.session;
    if (session == null || session.controller.isDisposed) return;
    if (event.playerId != null && event.playerId != session.playerId) return;

    final controller = session.controller;
    if (!controller.value.isInitialized) return;

    switch (event.action) {
      case VideoPipRemoteAction.togglePlayPause:
        if (controller.value.isPlaying) {
          await controller.pause();
        } else {
          await controller.play();
        }
      case VideoPipRemoteAction.seekBackward:
        final duration = controller.value.duration;
        if (duration <= Duration.zero) return;
        final targetMs = (controller.value.position - _remoteSeekDelta)
            .inMilliseconds
            .clamp(0, duration.inMilliseconds);
        await controller.seekFromControls(Duration(milliseconds: targetMs));
      case VideoPipRemoteAction.seekForward:
        final duration = controller.value.duration;
        if (duration <= Duration.zero) return;
        final targetMs = (controller.value.position + _remoteSeekDelta)
            .inMilliseconds
            .clamp(0, duration.inMilliseconds);
        await controller.seekFromControls(Duration(milliseconds: targetMs));
    }

    if (_disposed) return;
    final currentSession = state.session;
    final currentController = currentSession?.controller;
    if (currentSession == null ||
        currentController == null ||
        currentController.isDisposed) {
      return;
    }
    final nextPlaying =
        currentController.wantsPlay || currentController.value.isPlaying;
    _lastSyncedPlaying = nextPlaying;
    await _backend.updatePlaybackState(
      playerId: currentSession.playerId,
      isPlaying: nextPlaying,
    );
  }

  void _finalizeSession({required bool disposeIfDetached}) {
    final session = state.session;
    final wasDetached = session != null && _isSessionDetached(session);
    if (session != null) {
      _detachedOwnerTokens.remove(session.ownerToken);
    }
    _pendingRestorePlayerId = null;
    _detachControllerObserver();
    _setState(
      state.copyWith(
        isActive: false,
        isEntering: false,
        isAndroidOverlayActive: false,
        clearSession: true,
      ),
    );
    if (disposeIfDetached &&
        session != null &&
        wasDetached &&
        !session.controller.isDisposed) {
      unawaited(session.controller.dispose());
    }
    if (_autoEnterCandidate == null) {
      unawaited(_backend.setAutoEnterConfig(enabled: false));
    }
  }
}
