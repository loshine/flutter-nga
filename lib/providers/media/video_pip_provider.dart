import 'dart:async';
import 'dart:ui' show AppLifecycleState, Rect;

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

/// 判断应用是否处于非活跃/隐藏/后台生命周期态。
bool isBackgroundAppLifecycleState(AppLifecycleState state) =>
    state == AppLifecycleState.paused ||
    state == AppLifecycleState.inactive ||
    state == AppLifecycleState.hidden;

/// 判断视频控制器是否满足退后台自动进入系统画中画的就绪与播放条件。
bool isControllerEligibleForAutoEnterPip(NgaVideoController? controller) {
  if (controller == null || controller.isDisposed) return false;
  final value = controller.value;
  if (!value.isInitialized || value.hasError || isVideoPositionAtEnd(value)) {
    return false;
  }
  return controller.wantsPlay || value.isPlaying;
}

/// 可进入应用内小窗或系统画中画的标准视频候选上下文。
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
    this.isOwnerVisible,
    this.resolveOwnerRect,
    this.onRelinquishOwnership,
  });

  final String ownerToken;
  final String url;
  final String title;
  final NgaVideoController controller;
  final double aspectRatio;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  /// 原楼层是否仍在当前可见路由且位于视口内；用于决定浮窗点「展开」是直接回内联还是推全屏页。
  final bool Function()? isOwnerVisible;

  /// 原楼层视频在屏幕上的位置，作为浮窗进入和还原动画的起点、终点。
  final Rect? Function()? resolveOwnerRect;

  /// 当原楼层虽未销毁但已被其他路由覆盖或滚出视口，浮窗展开到独立全屏页前通知原楼层交出控制器所有权。
  final VoidCallback? onRelinquishOwnership;

  int get playerId => controller.nativePlayerId;

  (int width, int height) resolvePixelDimensions() =>
      resolveVideoPixelDimensions(
        controller.value,
        fallbackAspectRatio: aspectRatio,
      );

  VideoPipSession toSession() => VideoPipSession(
    ownerToken: ownerToken,
    url: url,
    title: title,
    playerId: playerId,
    aspectRatio: aspectRatio,
    controller: controller,
    onDownload: onDownload,
    onOpenExternal: onOpenExternal,
  );
}

/// 正在应用内浮窗或系统画中画中播放（或等待独立全屏还原）的视频会话。
@immutable
class VideoPipSession {
  const VideoPipSession({
    required this.ownerToken,
    required this.url,
    required this.title,
    required this.playerId,
    required this.aspectRatio,
    required this.controller,
    this.onDownload,
    this.onOpenExternal,
  });

  final String ownerToken;
  final String url;
  final String title;
  final int playerId;
  final double aspectRatio;
  final NgaVideoController controller;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  VideoPipSession copyWith({double? aspectRatio}) {
    return VideoPipSession(
      ownerToken: ownerToken,
      url: url,
      title: title,
      playerId: playerId,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      controller: controller,
      onDownload: onDownload,
      onOpenExternal: onOpenExternal,
    );
  }

  (int width, int height) resolvePixelDimensions() =>
      resolveVideoPixelDimensions(
        controller.value,
        fallbackAspectRatio: aspectRatio,
      );

  VideoPipCandidate toCandidate({NgaVideoController? controller}) =>
      VideoPipCandidate(
        ownerToken: ownerToken,
        url: url,
        title: title,
        controller: controller ?? this.controller,
        aspectRatio: aspectRatio,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
      );
}

@immutable
class VideoPipState {
  const VideoPipState({
    this.isSupported = false,
    this.isInAppFloating = false,
    this.isActive = false,
    this.isEntering = false,
    this.isAndroidOverlayActive = false,
    this.session,
    this.pendingDetachedRestore,
  });

  final bool isSupported;

  /// 是否处于应用内浮窗模式（App 在前台时显示可拖拽浮窗；切后台自动转系统 PiP，返回前台后无缝还原回应用内浮窗）。
  final bool isInAppFloating;

  /// 系统级画中画是否活跃。
  final bool isActive;
  final bool isEntering;
  final bool isAndroidOverlayActive;
  final VideoPipSession? session;

  /// 原楼层已卸载或不可见时，等待推出独立全屏续播页的托管会话。
  final VideoPipSession? pendingDetachedRestore;

  /// 是否处于应用内浮窗或系统级画中画托管状态。
  bool get isInFloatingOrPip => isInAppFloating || isActive || isEntering;

  /// 前台是否应展示应用内可拖拽浮窗。
  bool get showInAppFloatingWindow =>
      isInAppFloating &&
      !isActive &&
      !isEntering &&
      !isAndroidOverlayActive &&
      session != null;

  VideoPipState copyWith({
    bool? isSupported,
    bool? isInAppFloating,
    bool? isActive,
    bool? isEntering,
    bool? isAndroidOverlayActive,
    VideoPipSession? session,
    bool clearSession = false,
    VideoPipSession? pendingDetachedRestore,
    bool clearPendingDetachedRestore = false,
  }) {
    return VideoPipState(
      isSupported: isSupported ?? this.isSupported,
      isInAppFloating: isInAppFloating ?? this.isInAppFloating,
      isActive: isActive ?? this.isActive,
      isEntering: isEntering ?? this.isEntering,
      isAndroidOverlayActive:
          isAndroidOverlayActive ?? this.isAndroidOverlayActive,
      session: clearSession ? null : (session ?? this.session),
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
  static const Duration _darwinBackgroundPipGracePeriod = Duration(
    milliseconds: 1200,
  );

  bool _disposed = false;
  late VideoPipBackend _backend;
  StreamSubscription<VideoPipNativeEvent>? _eventSub;

  AppLifecycleState _appLifecycleState = AppLifecycleState.resumed;
  Timer? _darwinBackgroundPipTimer;
  VideoPipCandidate? _autoEnterCandidate;
  bool Function()? _activeOwnerIsVisible;
  Rect? Function()? _activeOwnerRect;
  VoidCallback? _activeOwnerRelinquish;
  Rect? _floatingEntryRect;
  bool Function()? _playReturnAnimation;
  bool _isActiveSessionDetached = false;
  NgaVideoController? _reloadingDetachedSource;
  VideoPipSession? _trackedSession;
  VideoPipSession? _trackedPendingDetachedRestore;
  NgaVideoController? _observedController;
  bool? _lastSyncedPlaying;
  int _lastSyncedWidth = 0;
  int _lastSyncedHeight = 0;
  int _sessionEpoch = 0;
  ({bool enabled, int? playerId, int width, int height, bool isPlaying})?
  _lastAutoEnterConfig;

  void _setState(VideoPipState next) {
    _trackedSession = next.session;
    _trackedPendingDetachedRestore = next.pendingDetachedRestore;
    state = next;
  }

  void _sendAutoEnterConfig({
    required bool enabled,
    int? playerId,
    int width = 0,
    int height = 0,
    bool isPlaying = false,
  }) {
    final next = (
      enabled: enabled,
      playerId: enabled ? playerId : null,
      width: enabled ? width : 0,
      height: enabled ? height : 0,
      isPlaying: enabled && isPlaying,
    );
    if (_lastAutoEnterConfig == next) return;
    _lastAutoEnterConfig = next;
    unawaited(
      _backend.setAutoEnterConfig(
        enabled: next.enabled,
        playerId: next.playerId,
        width: next.width,
        height: next.height,
        isPlaying: next.isPlaying,
      ),
    );
  }

  @override
  VideoPipState build() {
    _disposed = false;
    _backend = ref.watch(videoPipBackendProvider);
    _autoEnterCandidate = null;
    _clearActiveOwnerCallbacks();
    _isActiveSessionDetached = false;
    _trackedSession = null;
    _trackedPendingDetachedRestore = null;
    _lastAutoEnterConfig = null;

    _eventSub?.cancel();
    _eventSub = _backend.events.listen(_handleNativeEvent);

    ref.onDispose(() {
      _disposed = true;
      _cancelDarwinBackgroundPipTimer();
      unawaited(_eventSub?.cancel());
      _eventSub = null;
      _detachControllerObserver();
      _autoEnterCandidate = null;
      _clearActiveOwnerCallbacks();
      _lastAutoEnterConfig = null;
      final session = _trackedSession;
      final pending = _trackedPendingDetachedRestore;
      final sessionDetached = _isActiveSessionDetached;
      _isActiveSessionDetached = false;
      _trackedSession = null;
      _trackedPendingDetachedRestore = null;
      if (session != null &&
          sessionDetached &&
          !session.controller.isDisposed) {
        unawaited(session.controller.dispose());
      }
      if (pending != null &&
          !identical(pending.controller, session?.controller) &&
          !pending.controller.isDisposed) {
        unawaited(pending.controller.dispose());
      }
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

    // 其他视频（含网页外链播放器）开始出声时同样退出：原楼层销毁后，只有这里能收到通知。
    ref.listen<String?>(
      inlineVideoPlaybackProvider.select((s) => s.activeAudibleToken),
      (previous, next) {
        final session = state.session;
        if (next != null && session != null && next != session.ownerToken) {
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
      final session = state.session;
      if (supported && state.isInAppFloating && session != null) {
        _syncSessionAutoEnterConfig(session);
      }
    }
  }

  bool get _isAndroidOverlayPlatform => usesAndroidFullscreenPipOverlay();

  /// 指定楼层视频是否正处于应用内浮窗或系统画中画（含进入过渡期）。
  bool isTokenInPipOrEntering(String ownerToken) {
    final session = state.session;
    if (session == null || session.ownerToken != ownerToken) return false;
    return state.isInFloatingOrPip;
  }

  /// 当前浮窗或系统画中画会话是否仍在托管指定的楼层控制器实例（供热替换完成前校验会话未被关闭或切换）。
  bool isHostingController(String ownerToken, NgaVideoController? controller) {
    final session = state.session;
    if (controller == null || session == null) return false;
    return state.isInFloatingOrPip &&
        session.ownerToken == ownerToken &&
        identical(session.controller, controller);
  }

  /// 指定楼层视频是否被登记为退后台自动进入系统画中画的当前候选。
  bool isTokenAutoEnterCandidate(String ownerToken) {
    if (!state.isSupported) return false;
    final session = state.session;
    final controller =
        state.isInAppFloating &&
            session != null &&
            session.ownerToken == ownerToken
        ? session.controller
        : (_autoEnterCandidate?.ownerToken == ownerToken
              ? _autoEnterCandidate?.controller
              : null);
    return isControllerEligibleForAutoEnterPip(controller);
  }

  /// 应用切入非活跃/后台态时，指定视频是否应暂停播放。
  ///
  /// 统一收口 Android（进 PiP 仅触发 `inactive`，锁屏或禁权才到 `paused`）与
  /// iOS/macOS（需保留播放直至 AVKit 完成自动切窗）的退后台豁免规则；
  /// 纯应用内浮窗尚未进入系统 PiP 时，按自动进入候选规则判断是否保留播放。
  bool shouldPauseOnAppLifecycle(
    String ownerToken,
    AppLifecycleState lifecycleState,
  ) {
    if (!isBackgroundAppLifecycleState(lifecycleState)) {
      return false;
    }
    final session = state.session;
    if (session != null &&
        session.ownerToken == ownerToken &&
        (state.isActive || state.isEntering)) {
      return false;
    }
    if (isTokenAutoEnterCandidate(ownerToken)) {
      if (!_isAndroidOverlayPlatform ||
          lifecycleState == AppLifecycleState.inactive) {
        return false;
      }
    }
    return true;
  }

  bool get _isAppInBackground =>
      _appLifecycleState == AppLifecycleState.paused ||
      _appLifecycleState == AppLifecycleState.hidden;

  void _cancelDarwinBackgroundPipTimer() {
    _darwinBackgroundPipTimer?.cancel();
    _darwinBackgroundPipTimer = null;
  }

  void _pauseActiveOrCandidateForBackground() {
    final session = state.session;
    if (session != null &&
        !session.controller.isDisposed &&
        (session.controller.wantsPlay || session.controller.value.isPlaying)) {
      unawaited(session.controller.pause());
    }
    final candidate = _autoEnterCandidate;
    if (candidate != null &&
        !identical(candidate.controller, session?.controller) &&
        !candidate.controller.isDisposed &&
        (candidate.controller.wantsPlay ||
            candidate.controller.value.isPlaying)) {
      unawaited(candidate.controller.pause());
    }
  }

  void _setActiveOwnerCallbacks(VideoPipCandidate candidate) {
    _activeOwnerIsVisible = candidate.isOwnerVisible;
    _activeOwnerRect = candidate.resolveOwnerRect;
    _activeOwnerRelinquish = candidate.onRelinquishOwnership;
  }

  void _clearActiveOwnerCallbacks() {
    _activeOwnerIsVisible = null;
    _activeOwnerRect = null;
    _activeOwnerRelinquish = null;
  }

  void _clearSystemPipFlags() {
    _setState(
      state.copyWith(
        isActive: false,
        isEntering: false,
        isAndroidOverlayActive: false,
      ),
    );
  }

  void _returnToInAppFloating(VideoPipSession session) {
    _clearSystemPipFlags();
    _syncSessionAutoEnterConfig(session);
  }

  void _scheduleDarwinBackgroundPipGuard() {
    if (_disposed || _isAndroidOverlayPlatform || state.isActive) return;
    _cancelDarwinBackgroundPipTimer();
    _darwinBackgroundPipTimer = Timer(_darwinBackgroundPipGracePeriod, () {
      _darwinBackgroundPipTimer = null;
      if (_disposed || !_isAppInBackground || state.isActive) return;
      _pauseActiveOrCandidateForBackground();
      if (state.isEntering) {
        if (state.isInAppFloating) {
          _clearSystemPipFlags();
        } else {
          _finalizeSession(disposeIfDetached: true);
        }
      }
    });
  }

  /// 供 `VideoPipRootHost` 响应应用生命周期切换：
  /// 1. 托管中的脱离态应用内浮窗若不满足后台自动进 PiP 条件（或 Android 未进 PiP 即进入 paused），负责安全暂停；
  /// 2. macOS 隐藏/最小化窗口（`AppLifecycleState.hidden`）时，若有标准视频正在播放则自动转入系统 PiP；
  /// 3. Darwin 切后台后若系统未在宽限期内进入 PiP（例如用户关闭了系统自动 PiP 或启动失败），自动暂停防止后台出声。
  void handleAppLifecycleState(AppLifecycleState lifecycleState) {
    if (_disposed) return;
    _appLifecycleState = lifecycleState;

    if (lifecycleState == AppLifecycleState.resumed) {
      _cancelDarwinBackgroundPipTimer();
      // iOS / macOS 切回前台时自动退出系统级 PiP（含尚在异步进入中的请求），
      // 无缝还原回应用内浮窗或原楼层，确保系统 PiP 仅在应用位于后台时出现。
      if (!_isAndroidOverlayPlatform && (state.isActive || state.isEntering)) {
        unawaited(exitPip());
      }
      return;
    }

    // macOS 无 iOS 专属 canStartPictureInPictureAutomaticallyFromInline，窗口隐藏时主动切入系统 PiP。
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.macOS &&
        lifecycleState == AppLifecycleState.hidden &&
        state.isSupported &&
        !state.isActive &&
        !state.isEntering) {
      final candidate = _resolveActiveAutoEnterCandidate();
      if (candidate != null) {
        _scheduleDarwinBackgroundPipGuard();
        unawaited(enterPip(candidate));
        return;
      }
    }

    // iOS / macOS 进入后台态后，如果存在自动进 PiP 候选但尚未收到进入系统 PiP 回调，
    // 启动有限宽限期兜底，防止用户禁用自动 PiP 或启动失败后在无小窗状态下持续后台出声。
    if (!_isAndroidOverlayPlatform &&
        _isAppInBackground &&
        !state.isActive &&
        _resolveActiveAutoEnterCandidate() != null) {
      _scheduleDarwinBackgroundPipGuard();
    }

    final session = state.session;
    if (!state.isInAppFloating ||
        state.isActive ||
        state.isEntering ||
        !_isActiveSessionDetached ||
        session == null) {
      return;
    }
    if (shouldPauseOnAppLifecycle(session.ownerToken, lifecycleState) &&
        !session.controller.isDisposed &&
        (session.controller.wantsPlay || session.controller.value.isPlaying)) {
      unawaited(session.controller.pause());
    }
  }

  VideoPipCandidate? _resolveActiveAutoEnterCandidate() {
    final session = state.session;
    if (state.isInAppFloating && session != null) {
      if (isTokenAutoEnterCandidate(session.ownerToken)) {
        return session.toCandidate();
      }
      return null;
    }
    final candidate = _autoEnterCandidate;
    if (candidate != null && isTokenAutoEnterCandidate(candidate.ownerToken)) {
      return candidate;
    }
    return null;
  }

  void _syncSessionAutoEnterConfig(VideoPipSession session) {
    if (_disposed) return;
    if (!state.isSupported ||
        session.playerId < 0 ||
        !isControllerEligibleForAutoEnterPip(session.controller)) {
      _sendAutoEnterConfig(enabled: false);
      return;
    }
    final (w, h) = session.resolvePixelDimensions();
    _sendAutoEnterConfig(
      enabled: true,
      playerId: session.playerId,
      width: w,
      height: h,
      isPlaying: true,
    );
  }

  /// 登记或更新当前正在播放的标准视频，供退后台自动进入系统画中画使用。
  void syncAutoEnterCandidate(VideoPipCandidate candidate) {
    if (_disposed) return;
    if (candidate.controller.isDisposed ||
        !candidate.controller.value.isInitialized ||
        candidate.playerId < 0) {
      return;
    }

    // 如果另一个视频已处于应用内浮窗或系统 PiP，当新标准视频开始播放时自动关闭旧会话。
    final activeSession = state.session;
    if (activeSession != null &&
        activeSession.playerId != candidate.playerId &&
        activeSession.ownerToken != candidate.ownerToken &&
        state.isInFloatingOrPip) {
      unawaited(stopPipIfActive(pauseVideo: true));
    }

    if (!state.isSupported) return;

    _autoEnterCandidate = candidate;
    final (w, h) = candidate.resolvePixelDimensions();
    final isPlaying =
        candidate.controller.wantsPlay || candidate.controller.value.isPlaying;
    _sendAutoEnterConfig(
      enabled: true,
      playerId: candidate.playerId,
      width: w,
      height: h,
      isPlaying: isPlaying,
    );
  }

  /// 取消指定视频的退后台自动进入画中画资格。
  void clearAutoEnterCandidate(String ownerToken) {
    if (_disposed) return;
    if (state.session?.ownerToken == ownerToken && state.isInFloatingOrPip) {
      // 应用内浮窗或系统 PiP 托管期间由会话观察器负责维护自动进入配置，
      // 避免原楼层销毁或滚出视口时误清空退后台 PiP 能力。
      return;
    }
    if (_autoEnterCandidate?.ownerToken != ownerToken) return;
    _autoEnterCandidate = null;
    if (state.isInFloatingOrPip) return;
    _sendAutoEnterConfig(enabled: false);
  }

  Future<bool> _prepareForSessionEntry(VideoPipCandidate candidate) async {
    final controller = candidate.controller;
    if (controller.isDisposed ||
        !controller.value.isInitialized ||
        controller.nativePlayerId < 0) {
      return false;
    }

    final existing = state.session;
    if (existing != null &&
        existing.ownerToken != candidate.ownerToken &&
        state.isInFloatingOrPip) {
      await stopPipIfActive(pauseVideo: true);
      if (_disposed) return false;
    }

    // 互斥停止内联音频与其他有声视频。
    ref
        .read(inlineVideoPlaybackProvider.notifier)
        .activateAudibleVideo(candidate.ownerToken);
    return true;
  }

  /// 前台点击小窗按钮：进入应用内可拖拽浮窗播放（不直接触发系统 PiP，仅退后台时由系统自动接管）。
  Future<bool> enterInAppFloating(VideoPipCandidate candidate) async {
    if (_disposed || !await _prepareForSessionEntry(candidate)) return false;

    final controller = candidate.controller;
    final wasAtEnd = isVideoPositionAtEnd(controller.value);
    final session = candidate.toSession();
    _sessionEpoch++;
    _isActiveSessionDetached = false;
    _autoEnterCandidate = candidate;
    _setActiveOwnerCallbacks(candidate);
    _floatingEntryRect = activeOwnerRect;
    _attachControllerObserver(controller);
    _setState(
      state.copyWith(
        isInAppFloating: true,
        isActive: false,
        isEntering: false,
        isAndroidOverlayActive: false,
        session: session,
        clearPendingDetachedRestore: true,
      ),
    );
    // 先把状态切入浮窗，再在结尾态触发重播：Android Exynos 重建依赖 `_isInPipOrEntering == true`
    // 走热替换分支，避免旧控制器被误当成普通重建同步释放。
    if (wasAtEnd) {
      unawaited(controller.play());
    }
    _syncSessionAutoEnterConfig(session);
    return true;
  }

  /// 取出刚进入浮窗时的动画起点；只取一次，从系统画中画回到浮窗时不会重播动画。
  Rect? consumeFloatingEntryRect() {
    final rect = _floatingEntryRect;
    _floatingEntryRect = null;
    return rect;
  }

  /// 原楼层仍可见时视频所在的位置。
  Rect? get activeOwnerRect =>
      !_isActiveSessionDetached && (_activeOwnerIsVisible?.call() ?? true)
      ? _activeOwnerRect?.call()
      : null;

  /// 浮窗组件登记还原动画。[play] 返回 true 表示已开始播放，结束后由浮窗调用
  /// [completeReturnToInline]；返回 false 则立即切换。
  void attachReturnAnimation(bool Function() play) =>
      _playReturnAnimation = play;

  void detachReturnAnimation(bool Function() play) {
    if (_playReturnAnimation == play) _playReturnAnimation = null;
  }

  /// 还原动画结束，把画面交还原楼层；动画期间原楼层已销毁时改为推出全屏续播页。
  void completeReturnToInline(String ownerToken) {
    if (_disposed ||
        !state.isInAppFloating ||
        state.session?.ownerToken != ownerToken) {
      return;
    }
    if (_isActiveSessionDetached) {
      expandInAppFloating();
    } else {
      _finalizeSession(disposeIfDetached: false);
    }
  }

  /// 从应用内浮窗点「展开/还原」：原楼层仍在当前视口内时无缝回内联，否则推出独立全屏续播页。
  void expandInAppFloating() {
    if (_disposed) return;
    final session = state.session;
    if (!state.isInAppFloating || session == null) return;
    if (session.controller.isDisposed) {
      _finalizeSession(disposeIfDetached: false);
      return;
    }

    final canReturnInline =
        !_isActiveSessionDetached && (_activeOwnerIsVisible?.call() ?? true);
    if (canReturnInline) {
      if (_playReturnAnimation?.call() ?? false) return;
      _finalizeSession(disposeIfDetached: false);
      return;
    }

    if (!_isActiveSessionDetached) {
      // 原楼层虽仍挂载但已被新路由遮挡或滚出视口：先让原楼层释放引用但不销毁控制器，
      // 再由独立全屏续播页独占所有权。
      _activeOwnerRelinquish?.call();
    }
    _clearActiveOwnerCallbacks();
    _sessionEpoch++;
    _isActiveSessionDetached = false;
    if (_autoEnterCandidate?.ownerToken == session.ownerToken) {
      _autoEnterCandidate = null;
    }
    _detachControllerObserver();
    _setState(
      state.copyWith(
        isInAppFloating: false,
        isActive: false,
        isEntering: false,
        isAndroidOverlayActive: false,
        clearSession: true,
        pendingDetachedRestore: session,
      ),
    );
  }

  /// 关闭应用内浮窗（点击浮窗右上/左上角 ×）：暂停视频并在原楼层已卸载时释放控制器。
  Future<void> closeInAppFloating({bool pauseVideo = true}) =>
      stopPipIfActive(pauseVideo: pauseVideo);

  /// 原楼层占位卡片点击「收回」：退出应用内浮窗或系统 PiP，直接回到当前楼层内联播放。
  Future<void> reclaimToInline() async {
    if (_disposed) return;
    if (state.isActive || state.isEntering) {
      if (state.isInAppFloating) {
        _setState(state.copyWith(isInAppFloating: false));
      }
      await _backend.exitPip();
      return;
    }
    if (state.isInAppFloating) {
      if (_playReturnAnimation?.call() ?? false) return;
      _finalizeSession(disposeIfDetached: false);
    }
  }

  /// 手动请求将指定视频切入系统级画中画。
  Future<bool> enterPip(VideoPipCandidate candidate) async {
    if (_disposed ||
        !state.isSupported ||
        !await _prepareForSessionEntry(candidate)) {
      return false;
    }

    final controller = candidate.controller;
    final wasAtEnd = isVideoPositionAtEnd(controller.value);
    final (width, height) = candidate.resolvePixelDimensions();
    final isPlaying =
        wasAtEnd || controller.wantsPlay || controller.value.isPlaying;
    final session = candidate.toSession();

    final sameOwner =
        state.session != null &&
        state.session!.ownerToken == candidate.ownerToken &&
        identical(state.session!.controller, candidate.controller);
    final keepDetached =
        state.isInAppFloating &&
        state.session?.ownerToken == candidate.ownerToken &&
        _isActiveSessionDetached;
    final entryEpoch = ++_sessionEpoch;
    _isActiveSessionDetached = keepDetached;
    if (keepDetached) {
      _clearActiveOwnerCallbacks();
    } else if (!sameOwner ||
        candidate.isOwnerVisible != null ||
        candidate.onRelinquishOwnership != null) {
      _setActiveOwnerCallbacks(candidate);
    }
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
    if (wasAtEnd) {
      unawaited(controller.play());
    }

    final ok = await _backend.enterPip(
      playerId: session.playerId,
      width: width,
      height: height,
      isPlaying: isPlaying,
    );
    if (_disposed || !ref.mounted) return false;
    if (_sessionEpoch != entryEpoch || !identical(state.session, session)) {
      return false;
    }

    if (!ok) {
      _cancelDarwinBackgroundPipTimer();
      if (_isAppInBackground &&
          !controller.isDisposed &&
          (controller.wantsPlay || controller.value.isPlaying)) {
        unawaited(controller.pause());
      }
      if (!state.isActive) {
        if (state.isInAppFloating) {
          _returnToInAppFloating(session);
        } else {
          _finalizeSession(disposeIfDetached: true);
        }
      }
      return false;
    }

    // Android 在 enterPictureInPictureMode 返回 true 时立刻激活纯视频覆盖层，避免过渡闪烁。
    if (_isAndroidOverlayPlatform) {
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

  /// 在应用内浮窗或系统画中画期间平滑热替换底层控制器（如 Android Exynos 播完后重播/快退重建播放器）。
  void replaceSessionController(
    VideoPipCandidate candidate, {
    bool? isDetached,
  }) {
    if (_disposed) return;
    final current = state.session;
    if (current == null || current.ownerToken != candidate.ownerToken) return;
    if (candidate.controller.isDisposed ||
        !candidate.controller.value.isInitialized ||
        candidate.playerId < 0) {
      return;
    }

    if (isDetached != null) {
      _isActiveSessionDetached = isDetached;
    }
    if (_isActiveSessionDetached) {
      _clearActiveOwnerCallbacks();
    } else if (candidate.isOwnerVisible != null ||
        candidate.onRelinquishOwnership != null) {
      _setActiveOwnerCallbacks(candidate);
    }
    _autoEnterCandidate = candidate;
    _attachControllerObserver(candidate.controller);

    final (width, height) = candidate.resolvePixelDimensions();
    final isPlaying =
        candidate.controller.wantsPlay || candidate.controller.value.isPlaying;
    _lastSyncedPlaying = isPlaying;
    _lastSyncedWidth = width;
    _lastSyncedHeight = height;

    final nextSession = candidate.toSession();
    _setState(state.copyWith(session: nextSession));

    if (state.isActive || state.isEntering) {
      unawaited(
        _backend.updatePlaybackState(
          playerId: candidate.playerId,
          isPlaying: isPlaying,
          width: width,
          height: height,
          replaceActivePlayer: true,
        ),
      );
    }
    _syncSessionAutoEnterConfig(nextSession);
  }

  /// 主动退出系统画中画（如测试或外部直接收口）。
  Future<void> exitPip() async {
    if (_disposed || (!state.isActive && !state.isEntering)) return;
    await _backend.exitPip();
  }

  /// 停止并清理当前应用内浮窗或系统画中画会话（供音视频互斥、切新视频、点击关闭调用）。
  Future<void> stopPipIfActive({required bool pauseVideo}) async {
    if (_disposed) return;
    final targetSession = state.session;
    final targetEpoch = _sessionEpoch;
    if (targetSession == null && !state.isInFloatingOrPip) return;

    if (pauseVideo &&
        targetSession != null &&
        !targetSession.controller.isDisposed) {
      unawaited(targetSession.controller.pause());
    }
    if (state.isActive || state.isEntering) {
      await _backend.exitPip();
    }
    if (_disposed || !ref.mounted) return;
    if (_sessionEpoch != targetEpoch ||
        !identical(state.session, targetSession)) {
      return;
    }
    _finalizeSession(disposeIfDetached: true);
  }

  /// 账号切换或登出时强制退出画中画并释放已托管的旧账号视频控制器。
  Future<void> invalidateForAccountChange() async {
    if (_disposed) return;
    _autoEnterCandidate = null;
    _sendAutoEnterConfig(enabled: false);
    await stopPipIfActive(pauseVideo: true);
    if (_disposed || !ref.mounted) return;
    final pending = state.pendingDetachedRestore;
    if (pending != null) {
      if (!pending.controller.isDisposed) {
        unawaited(pending.controller.dispose());
      }
      _setState(state.copyWith(clearPendingDetachedRestore: true));
    }
  }

  /// 原楼层 `NgaVideoPlayer`（或全屏恢复页）销毁时调用：若正处于浮窗或画中画中，接管控制器所有权返回 `true`。
  ///
  /// 仅写内部标记，避免在 Widget `dispose()` 锁定树期间同步触发 Riverpod 监听者重建。
  bool detachOwner(String ownerToken, {NgaVideoController? controller}) {
    if (_disposed) return false;
    final session = state.session;
    if (session == null ||
        session.ownerToken != ownerToken ||
        !state.isInFloatingOrPip) {
      return false;
    }
    if (controller != null && !identical(session.controller, controller)) {
      return false;
    }
    if (_autoEnterCandidate?.ownerToken == ownerToken) {
      _autoEnterCandidate = null;
    }
    _isActiveSessionDetached = true;
    _clearActiveOwnerCallbacks();
    _bindDetachedAndroidReload(session.controller);
    return true;
  }

  void _bindDetachedAndroidReload(NgaVideoController controller) {
    controller.onAndroidReload = ({initialPosition, required autoPlay}) =>
        _reloadDetachedSessionOnAndroid(
          controller,
          initialPosition: initialPosition,
          autoPlay: autoPlay,
        );
  }

  /// 脱离原楼层后的独立 Android Exynos 播完重建（供应用内浮窗重播与系统 PiP 遥控重播/快退使用）。
  Future<void> _reloadDetachedSessionOnAndroid(
    NgaVideoController source, {
    Duration? initialPosition,
    required bool autoPlay,
  }) async {
    if (_disposed || identical(_reloadingDetachedSource, source)) return;
    final currentSession = state.session;
    if (currentSession == null ||
        !identical(currentSession.controller, source)) {
      return;
    }
    final uri = Uri.tryParse(currentSession.url);
    if (uri == null) return;

    _reloadingDetachedSource = source;
    final initialPauseEpoch = source.pauseEpoch;
    try {
      final fresh = await createReloadedAndroidVideoController(
        videoUri: uri,
        source: source,
        initialPosition: initialPosition,
        bindReload: (next) =>
            ({initialPosition, required autoPlay}) =>
                _reloadDetachedSessionOnAndroid(
                  next,
                  initialPosition: initialPosition,
                  autoPlay: autoPlay,
                ),
        isStillValid: () =>
            !_disposed &&
            ref.mounted &&
            identical(state.session?.controller, source),
      );
      if (fresh == null) return;

      final pausedDuringReload = source.pauseEpoch != initialPauseEpoch;
      final latestSession = state.session!;
      replaceSessionController(
        latestSession.toCandidate(controller: fresh),
        isDetached: true,
      );
      unawaited(source.dispose());

      if (autoPlay && !pausedDuringReload) {
        await fresh.play();
      }
      final updated = state.session;
      if (updated != null && identical(updated.controller, fresh)) {
        _syncSessionAutoEnterConfig(updated);
      }
    } finally {
      if (identical(_reloadingDetachedSource, source)) {
        _reloadingDetachedSource = null;
      }
    }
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
    if (val.hasError && state.isInFloatingOrPip) {
      if (!identical(_reloadingDetachedSource, controller)) {
        unawaited(stopPipIfActive(pauseVideo: false));
      }
      return;
    }

    final isPlaying = val.isPlaying;
    final width = val.size.width > 0 ? val.size.width.round() : 0;
    final height = val.size.height > 0 ? val.size.height.round() : 0;
    final dimensionsChanged =
        _lastSyncedWidth != width || _lastSyncedHeight != height;
    if (_lastSyncedPlaying != isPlaying || dimensionsChanged) {
      _lastSyncedPlaying = isPlaying;
      _lastSyncedWidth = width;
      _lastSyncedHeight = height;
      if (state.isActive || state.isEntering) {
        unawaited(
          _backend.updatePlaybackState(
            playerId: session.playerId,
            isPlaying: isPlaying,
            width: width > 0 ? width : null,
            height: height > 0 ? height : null,
          ),
        );
      }
    }

    var currentSession = session;
    if (val.size.width > 0 && val.size.height > 0) {
      final nextRatio = val.aspectRatio;
      if ((nextRatio - session.aspectRatio).abs() > 0.01) {
        currentSession = session.copyWith(aspectRatio: nextRatio);
        _setState(state.copyWith(session: currentSession));
      }
    }

    if (state.isInAppFloating && !state.isActive && !state.isEntering) {
      _syncSessionAutoEnterConfig(currentSession);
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
    final existingSession = state.session;
    if (existingSession != null &&
        event.playerId != null &&
        event.playerId != existingSession.playerId) {
      // 忽略来自旧会话或其他播放器的迟到原生事件，防止误停或误取消当前会话。
      return;
    }

    if (event.active) {
      // 可能是退后台自动进入画中画：如果尚无 session，从自动进入候选提升为活跃会话。
      var session = existingSession;
      if (session == null) {
        final candidate = _autoEnterCandidate;
        if (candidate != null &&
            !candidate.controller.isDisposed &&
            (event.playerId == null || candidate.playerId == event.playerId)) {
          _sessionEpoch++;
          _isActiveSessionDetached = false;
          _setActiveOwnerCallbacks(candidate);
          session = candidate.toSession();
          _attachControllerObserver(candidate.controller);
        }
      }
      if (session == null) return;
      _cancelDarwinBackgroundPipTimer();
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
    final session = existingSession;
    if (session == null) {
      final candidate = _autoEnterCandidate;
      if (event.playerId != null &&
          candidate != null &&
          candidate.playerId != event.playerId) {
        return;
      }
      _cancelDarwinBackgroundPipTimer();
      if (event.reason == VideoPipModeReason.closed ||
          (event.reason == VideoPipModeReason.failed && _isAppInBackground)) {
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
    _cancelDarwinBackgroundPipTimer();

    if (event.reason == VideoPipModeReason.closed) {
      // 用户主动关闭小窗：暂停视频；若原楼层已销毁，由全局状态机释放控制器。
      if (!session.controller.isDisposed) {
        unawaited(session.controller.pause());
      }
      _finalizeSession(disposeIfDetached: true);
      return;
    }

    if (event.reason == VideoPipModeReason.failed &&
        _isAppInBackground &&
        !session.controller.isDisposed) {
      unawaited(session.controller.pause());
    }

    // 若是从应用内浮窗退后台自动转入系统 PiP（或启动失败），返回前台后无缝还原回应用内浮窗。
    if (state.isInAppFloating) {
      _returnToInAppFloating(session);
      return;
    }

    if (event.reason == VideoPipModeReason.failed) {
      _finalizeSession(disposeIfDetached: true);
      return;
    }

    // restored：若原楼层已卸载且尚未触发独立全屏还原（如 macOS 直接 DidStop），在此兜底触发。
    if (_isActiveSessionDetached && !session.controller.isDisposed) {
      _isActiveSessionDetached = false;
      _detachControllerObserver();
      _setState(
        state.copyWith(
          isInAppFloating: false,
          isActive: false,
          isEntering: false,
          isAndroidOverlayActive: false,
          clearSession: true,
          pendingDetachedRestore: session,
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

    // 应用内浮窗作为承接载体时无需推全屏还原页，直接告知系统还原完成并切回应用内浮窗。
    if (!state.isInAppFloating &&
        _isActiveSessionDetached &&
        !session.controller.isDisposed) {
      _isActiveSessionDetached = false;
      _detachControllerObserver();
      _setState(state.copyWith(pendingDetachedRestore: session));
    }

    unawaited(_backend.completeRestore(playerId: playerId, restored: true));
  }

  Future<void> _handleRemoteAction(VideoPipRemoteActionEvent event) async {
    if (!state.isActive) return;
    final session = state.session;
    if (session == null || session.controller.isDisposed) return;
    if (event.playerId == null || event.playerId != session.playerId) return;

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
      case VideoPipRemoteAction.seekForward:
        final duration = controller.value.duration;
        if (duration <= Duration.zero) return;
        final delta = event.action == VideoPipRemoteAction.seekBackward
            ? -_remoteSeekDelta
            : _remoteSeekDelta;
        final targetMs = (controller.value.position + delta).inMilliseconds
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
    _cancelDarwinBackgroundPipTimer();
    _sessionEpoch++;
    final session = state.session;
    final wasDetached = _isActiveSessionDetached;
    _isActiveSessionDetached = false;
    _clearActiveOwnerCallbacks();
    _detachControllerObserver();
    if (disposeIfDetached &&
        session != null &&
        _autoEnterCandidate?.ownerToken == session.ownerToken) {
      _autoEnterCandidate = null;
    }
    _setState(
      state.copyWith(
        isInAppFloating: false,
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
      _sendAutoEnterConfig(enabled: false);
    }
  }
}
