import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/media/video_pip_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/apple_video_controls.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_video_controls.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/picture_utils.dart';
import 'package:flutter_nga/utils/route_observer.dart';

const double _defaultVideoAspectRatio = 16 / 9;
const double _minVideoAspectRatio = 0.35;
const double _maxVideoAspectRatio = 3.0;
const double _maxInlineVideoHeight = 420.0;
const double _enterViewportThreshold = 0.4;
const double _exitViewportThreshold = 0.15;
const Duration _loopPauseButtonAutoHideDelay = Duration(milliseconds: 2500);

/// 构建内联视频与独立画中画还原页共用的 [ChewieController]。
ChewieController buildNgaChewieController({
  required VideoPlayerController controller,
  required double aspectRatio,
  required bool isApple,
  required bool looping,
  required bool allowFullScreen,
  required Future<void> Function()? onDownload,
  required Future<void> Function() onOpenExternal,
  Future<void> Function()? onEnterPip,
  ChewieRoutePageBuilder? routePageBuilder,
  Widget Function(BuildContext context, String errorMessage)? errorBuilder,
}) {
  return ChewieController(
    videoPlayerController: controller,
    aspectRatio: aspectRatio,
    autoPlay: false,
    looping: looping,
    showControls: true,
    showControlsOnInitialize: true,
    customControls: isApple
        ? AppleVideoControls(onEnterPip: onEnterPip)
        : MaterialExpressiveVideoControls(onEnterPip: onEnterPip),
    overlay: const DarkMediaDimOverlay(),
    allowFullScreen: allowFullScreen,
    allowMuting: true,
    allowPlaybackSpeedChanging: true,
    allowedScreenSleep: false,
    routePageBuilder: routePageBuilder,
    optionsTranslation: OptionsTranslation(
      playbackSpeedButtonText: '倍速播放',
      subtitlesButtonText: '字幕',
      cancelButtonText: '取消',
    ),
    additionalOptions: (context) => [
      if (onDownload != null)
        OptionItem(
          onTap: (optionContext) {
            Navigator.of(optionContext).pop();
            unawaited(onDownload());
          },
          iconData: AppIcons.download(context),
          title: '下载视频',
        ),
      OptionItem(
        onTap: (optionContext) {
          Navigator.of(optionContext).pop();
          unawaited(onOpenExternal());
        },
        iconData: AppIcons.openInNew(context),
        title: '使用外部浏览器打开',
      ),
    ],
    errorBuilder: errorBuilder,
  );
}

/// 父容器不限制宽度时（如测量表格列宽）视频的宽度。
const double ngaVideoUnboundedWidth = 320;

/// 根据父容器可用宽度与视频原始比例计算受限后的有限尺寸，避免：
/// 1. 竖屏长视频占满整个阅读视口；
/// 2. `Chewie` 在无限高度的列表容器中因无界约束抛出布局异常。
@visibleForTesting
Size resolveNgaVideoBoxSize({
  required double maxWidth,
  double? aspectRatio,
  double maxHeight = _maxInlineVideoHeight,
}) {
  final safeMaxWidth = maxWidth.isFinite && maxWidth > 0
      ? maxWidth
      : ngaVideoUnboundedWidth;
  final rawRatio =
      (aspectRatio != null && aspectRatio.isFinite && aspectRatio > 0)
      ? aspectRatio
      : _defaultVideoAspectRatio;
  final clampedRatio = rawRatio.clamp(
    _minVideoAspectRatio,
    _maxVideoAspectRatio,
  );

  var width = safeMaxWidth;
  var height = width / clampedRatio;
  if (height > maxHeight) {
    height = maxHeight;
    width = (height * clampedRatio).clamp(160.0, safeMaxWidth);
  }
  return Size(width, height);
}

/// 播放前换取实际地址；[refresh] 表示上次的地址已不可用，需要重新获取。
typedef NgaVideoSourceResolver = Future<Uri> Function({required bool refresh});

/// 从视频 URL 提取展示名称。
String extractVideoDisplayTitle(String url, {required bool isExternal}) {
  final extracted = extractAttachmentFileNameFromUrl(url);
  if (extracted.isNotEmpty) return extracted;
  return isExternal ? '站外视频' : '视频';
}

/// 帖子楼层内联视频播放组件，对齐 NGA 网页端两类显示形态：
/// 1. **无控制条、滚入视口自动播**：
///    - [NgaVideoPlayMode.autoplayLoop]（`*.gif.mp4`）：静音循环播放，点击画面呼出轻量暂停/继续按钮（2.5 秒无操作自动收起）；
///    - [NgaVideoPlayMode.autoplayOnce]（`*.mp.mp4` 或 `<1MB` 短视频）：静音自动播放一次，点击后升级为常驻 Chewie 控制栏。
/// 2. **标准带控制条播放器**（[NgaVideoPlayMode.standardPlayer]）：先以封面占位，
///    点击后初始化 `video_player` + `Chewie` 标准播放器（支持进度条、音量、倍速、全屏）。
///
/// Linux 端（无 `video_player` 原生后端）自动降级为封面/卡片 + 外部打开。
class NgaVideoPlayer extends StatefulWidget {
  const NgaVideoPlayer({
    super.key,
    required this.url,
    this.mode = NgaVideoPlayMode.standardPlayer,
    this.isExternal = false,
    this.posterUrl,
    this.initialWidth,
    this.initialHeight,
    this.title,
    this.badgeLabel,
    this.resolveSource,
    this.onSourceUnavailable,
    this.autoStart = false,
    this.onDownload,
    this.onOpenExternal,
    @visibleForTesting this.platformSupportedOverride,
  });

  final String url;
  final NgaVideoPlayMode mode;
  final bool isExternal;
  final String? posterUrl;
  final int? initialWidth;
  final int? initialHeight;

  /// 展示名称，不传时从 [url] 提取。
  final String? title;

  /// 封面左上角的来源标签，不传时按播放模式显示。
  final String? badgeLabel;

  /// 用于 [url] 是网页而不是视频文件的来源：每次创建播放器前调用。
  /// 设置后不提供下载，因为 [url] 本身下载不到视频。
  final NgaVideoSourceResolver? resolveSource;

  /// [resolveSource] 失败时调用，由外层换用其他播放方式；不传则显示错误界面。
  final VoidCallback? onSourceUnavailable;

  /// 用户已经在别处点过播放时，显示后立即有声播放，不用再点封面。
  final bool autoStart;

  /// 自定义下载处理（默认走 `ResourceRepository.downloadAttachment`，测试可注入）。
  final AttachmentDownloadHandler? onDownload;

  /// 自定义外部打开处理（默认走 [openInExternalBrowser]，测试可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  /// 仅用于测试覆盖平台是否支持内联视频播放。
  final bool? platformSupportedOverride;

  @override
  State<NgaVideoPlayer> createState() => _NgaVideoPlayerState();
}

enum _VideoLoadState { idle, initializing, ready, error }

enum _ChromelessOverlayMode { none, loopPause, loopPlay, replay }

class _NgaVideoPlayerState extends State<NgaVideoPlayer>
    with WidgetsBindingObserver, RouteAwareSubscription<NgaVideoPlayer> {
  static int _instanceCounter = 0;

  late final String _token;
  final GlobalKey _videoBoxKey = GlobalKey();
  Size? _viewSizeBeforeFullScreen;
  late String _title;
  String? _resolvedPosterUrl;
  double? _aspectRatio;

  NgaVideoController? _videoController;
  NgaVideoController? _initializingController;
  bool _tickerEnabled = true;
  bool _coveredByRoute = false;
  ModalRoute<dynamic>? _fullScreenRoute;
  ChewieController? _chewieController;
  _VideoLoadState _loadState = _VideoLoadState.idle;
  String? _errorMessage;

  ScrollableState? _scrollableState;
  ScrollPosition? _scrollPosition;
  bool _inViewport = false;
  bool _visibilityScheduled = false;
  bool _hasAutoPlayedOnce = false;
  bool _pausedByViewport = false;
  bool _pausedByUser = false;
  bool _showLoopPauseButton = false;
  bool _showChewieControls = false;
  bool _wasAudiblePlaying = false;
  bool _pauseRequestedDuringInit = false;
  int _initEpoch = 0;
  Timer? _loopPauseHideTimer;

  /// 最近一次正常播放的进度。出错后控制器的进度会归零，重试时据此恢复。
  Duration _lastPosition = Duration.zero;
  bool? _lastIsAppleStyle;

  final ValueNotifier<_ChromelessOverlayMode> _overlayMode = ValueNotifier(
    _ChromelessOverlayMode.none,
  );

  InlineVideoPlaybackNotifier? _coordinator;
  ProviderSubscription<InlineVideoPlaybackState>? _coordinatorSub;
  VideoPipNotifier? _pipNotifier;
  ProviderSubscription<VideoPipState>? _pipSub;
  bool _isInInlinePipPlaceholder = false;
  bool _isInSystemPipPlaceholder = false;

  bool get _isPlatformSupported =>
      widget.platformSupportedOverride ?? isInlineVideoSupportedPlatform();

  bool get _isAutoplayMode => widget.mode.isAutoplay;

  bool get _isInPipOrEntering =>
      _pipNotifier?.isTokenInPipOrEntering(_token) == true;

  bool get _isPageVisible =>
      _chewieController?.isFullScreen == true ||
      _isInPipOrEntering ||
      (_tickerEnabled && !_coveredByRoute);

  bool get _needsViewportTracking =>
      _isPlatformSupported &&
      (_isAutoplayMode ||
          _loadState == _VideoLoadState.initializing ||
          _loadState == _VideoLoadState.ready);

  @override
  void initState() {
    super.initState();
    _token = 'nga_video_${++_instanceCounter}';
    WidgetsBinding.instance.addObserver(this);
    _syncMetadata();
    _scheduleVisibilityCheck();
    if (widget.autoStart && _isPlatformSupported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _loadState == _VideoLoadState.idle) {
          _handleStandardPlayTap();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _attachScrollPosition();
    _attachCoordinator();
    _attachPip();
    _syncChewieStyleIfNeeded();
    _scheduleVisibilityCheck();
  }

  @override
  void didUpdateWidget(covariant NgaVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final urlChanged = oldWidget.url.trim() != widget.url.trim();
    final modeChanged = oldWidget.mode != widget.mode;
    final platformChanged =
        oldWidget.platformSupportedOverride != widget.platformSupportedOverride;
    if (urlChanged ||
        oldWidget.isExternal != widget.isExternal ||
        oldWidget.posterUrl != widget.posterUrl ||
        oldWidget.initialWidth != widget.initialWidth ||
        oldWidget.initialHeight != widget.initialHeight) {
      _syncMetadata();
    } else if (oldWidget.title != widget.title) {
      _title = _resolveTitle();
    }
    if (urlChanged || modeChanged || platformChanged) {
      _resetPlaybackState();
      _attachScrollPosition();
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didPushNext() {
    if (_chewieController?.isFullScreen == true) return;
    _coveredByRoute = true;
    if (_isInPipOrEntering) return;
    _pauseForPageHidden();
  }

  @override
  void didPopNext() {
    if (_chewieController?.isFullScreen == true) return;
    _coveredByRoute = false;
    _scheduleVisibilityCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause =
        _pipNotifier?.shouldPauseOnAppLifecycle(_token, state) ??
        isBackgroundAppLifecycleState(state);
    if (shouldPause) {
      _pauseSilently();
    }
  }

  @override
  void dispose() {
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    _detachScrollPosition();
    _pipNotifier?.clearAutoEnterCandidate(_token);
    _coordinator?.unregisterVideo(_token);
    _coordinatorSub?.close();
    _coordinatorSub = null;
    _pipSub?.close();
    _pipSub = null;
    WidgetsBinding.instance.removeObserver(this);
    _disposeControllers();
    _coordinator = null;
    _pipNotifier = null;
    _overlayMode.dispose();
    super.dispose();
  }

  String _resolveTitle() {
    final title = widget.title?.trim() ?? '';
    return title.isNotEmpty
        ? title
        : extractVideoDisplayTitle(
            widget.url.trim(),
            isExternal: widget.isExternal,
          );
  }

  void _syncMetadata() {
    final trimmedUrl = widget.url.trim();
    _title = _resolveTitle();
    final meta = widget.isExternal ? null : parseNgaAttachmentMeta(trimmedUrl);
    final explicitPoster = widget.posterUrl?.trim();
    _resolvedPosterUrl = explicitPoster != null && explicitPoster.isNotEmpty
        ? explicitPoster
        : (widget.isExternal
              ? null
              : resolveNgaVideoPosterUrl(trimmedUrl, meta: meta));

    if (widget.initialWidth != null &&
        widget.initialHeight != null &&
        widget.initialWidth! > 0 &&
        widget.initialHeight! > 0) {
      _aspectRatio = widget.initialWidth! / widget.initialHeight!;
    } else if (meta?.width != null &&
        meta?.height != null &&
        meta!.width! > 0 &&
        meta.height! > 0) {
      _aspectRatio = meta.width! / meta.height!;
    } else {
      _aspectRatio = null;
    }
  }

  void _detachScrollPosition() {
    _scrollPosition?.removeListener(_onScrollChanged);
    _scrollPosition = null;
    _scrollableState = null;
  }

  void _attachScrollPosition() {
    if (!_needsViewportTracking) {
      _detachScrollPosition();
      return;
    }
    final nextScrollable = Scrollable.maybeOf(context);
    final nextPosition = nextScrollable?.position;
    if (identical(nextPosition, _scrollPosition) &&
        identical(nextScrollable, _scrollableState)) {
      return;
    }
    _scrollPosition?.removeListener(_onScrollChanged);
    _scrollableState = nextScrollable;
    _scrollPosition = nextPosition;
    _scrollPosition?.addListener(_onScrollChanged);
  }

  void _attachCoordinator() {
    final container = maybeProviderContainerOf(context);
    if (container == null) {
      _coordinatorSub?.close();
      _coordinatorSub = null;
      _coordinator = null;
      return;
    }
    _coordinator = container.read(inlineVideoPlaybackProvider.notifier);
    if (_coordinatorSub != null) return;
    _coordinatorSub = container.listen<InlineVideoPlaybackState>(
      inlineVideoPlaybackProvider,
      (previous, next) {
        if (!mounted) return;
        if (previous != null && next.pauseAllEpoch != previous.pauseAllEpoch) {
          _pauseSilently();
          return;
        }
        final activeToken = next.activeAudibleToken;
        if (activeToken != null && activeToken != _token) {
          final controller = _videoController;
          final isAudible =
              controller != null &&
              controller.value.isInitialized &&
              (controller.value.volume > 0 || !widget.mode.isAutoplay);
          final isInitializingAudible =
              _loadState == _VideoLoadState.initializing && _wasAudiblePlaying;
          if (isAudible || isInitializingAudible) {
            _pauseSilently();
          }
        }
      },
    );
  }

  bool _updatePipPlaceholderFlags(VideoPipState s) {
    final ownsSession = s.session?.ownerToken == _token;
    final nextPlaceholder =
        (s.isInAppFloating || s.isActive) &&
        !s.isAndroidOverlayActive &&
        ownsSession;
    final nextSystemPip =
        s.isActive && !s.isAndroidOverlayActive && ownsSession;
    final changed =
        _isInInlinePipPlaceholder != nextPlaceholder ||
        _isInSystemPipPlaceholder != nextSystemPip;
    _isInInlinePipPlaceholder = nextPlaceholder;
    _isInSystemPipPlaceholder = nextSystemPip;
    return changed;
  }

  void _attachPip() {
    final container = maybeProviderContainerOf(context);
    if (container == null) {
      _pipSub?.close();
      _pipSub = null;
      _pipNotifier = null;
      _isInInlinePipPlaceholder = false;
      _isInSystemPipPlaceholder = false;
      return;
    }
    _pipNotifier = container.read(videoPipProvider.notifier);
    _updatePipPlaceholderFlags(container.read(videoPipProvider));
    if (_pipSub != null) return;
    _pipSub = container.listen<VideoPipState>(videoPipProvider, (
      previous,
      next,
    ) {
      if (!mounted) return;
      final wasHosting =
          previous?.isInFloatingOrPip == true &&
          previous?.session?.ownerToken == _token;
      final isHosting =
          next.isInFloatingOrPip && next.session?.ownerToken == _token;
      final placeholderChanged = _updatePipPlaceholderFlags(next);

      if (previous?.isSupported != next.isSupported) {
        _syncPipAutoEnterCandidate();
      }
      if (wasHosting && !isHosting) {
        _scheduleVisibilityCheck();
      }
      if (placeholderChanged) {
        _scheduleSafeSetState();
      }
    });
  }

  void _relinquishControllerToFloating() {
    if (!mounted) return;
    final detached = _detachPlayingControllers();
    detached.chewie?.dispose();
    // 控制器所有权已移交给独立全屏续播页，此处仅重置当前楼层为待播放海报，不销毁 video。
    _resetPlaybackFields(resetViewport: false, resetUserPause: true);
    _isInInlinePipPlaceholder = false;
    _isInSystemPipPlaceholder = false;
    _scheduleSafeSetState();
  }

  VideoPipCandidate? _buildPipCandidate() {
    final controller = _videoController;
    if (controller == null ||
        controller.isDisposed ||
        !controller.value.isInitialized ||
        controller.nativePlayerId < 0) {
      return null;
    }
    final ratio = resolveVideoAspectRatio(
      controller.value,
      fallback: _aspectRatio ?? _defaultVideoAspectRatio,
    );
    return VideoPipCandidate(
      ownerToken: _token,
      url: widget.url.trim(),
      title: _title,
      controller: controller,
      aspectRatio: ratio,
      onDownload: widget.onDownload,
      onOpenExternal: widget.onOpenExternal,
      isOwnerVisible: () =>
          mounted &&
          !_coveredByRoute &&
          _tickerEnabled &&
          (_computeCurrentViewportVisibility() ?? false),
      resolveOwnerRect: () => globalRectOf(_videoBoxKey.currentContext),
      onRelinquishOwnership: _relinquishControllerToFloating,
    );
  }

  bool get _isStandardPipEligible =>
      !widget.mode.isAutoplay || _showChewieControls;

  void _syncPipAutoEnterCandidate() {
    final pip = _pipNotifier;
    if (pip == null) return;
    if (!_isStandardPipEligible ||
        !_isPageVisible ||
        !isControllerEligibleForAutoEnterPip(_videoController)) {
      pip.clearAutoEnterCandidate(_token);
      return;
    }
    final candidate = _buildPipCandidate();
    if (candidate != null) {
      pip.syncAutoEnterCandidate(candidate);
    }
  }

  Future<void> _handleEnterFloating() async {
    final pip = _pipNotifier;
    if (pip == null) return;
    if (_chewieController?.isFullScreen == true) {
      // 先回到楼层再进小窗：转屏途中起飞，全屏画面和小窗会同时出现。
      if (!await _exitFullScreenIfNeeded()) return;
      await _waitForRotationBack();
      if (!mounted) return;
    }
    final candidate = _buildPipCandidate();
    if (candidate == null) return;
    await pip.enterInAppFloating(candidate);
  }

  /// 等窗口恢复成进入全屏前的尺寸，再等系统的转屏动画放完。
  /// 用户一直横着拿手机时不会转回来，到时限就不再等。
  Future<void> _waitForRotationBack() async {
    final before = _viewSizeBeforeFullScreen;
    if (before == null || View.of(context).physicalSize == before) return;
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;
      if (View.of(context).physicalSize == before) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        return;
      }
    }
  }

  void _syncChewieStyleIfNeeded() {
    final isApple = context.isAppleStyle;
    final changed = _lastIsAppleStyle != null && _lastIsAppleStyle != isApple;
    _lastIsAppleStyle = isApple;

    if (!changed) return;
    final existingChewie = _chewieController;
    final video = _videoController;
    if (existingChewie == null ||
        video == null ||
        !video.value.isInitialized ||
        existingChewie.isFullScreen) {
      return;
    }
    // 设计风格切换时仅重建 ChewieController，复用同一 VideoPlayerController 不断播。
    existingChewie.dispose();
    _chewieController = null;
    _ensureChewieController(video);
  }

  void _resetPlaybackFields({
    bool resetViewport = false,
    bool resetUserPause = false,
    bool resetAutoPlayedOnce = false,
  }) {
    _loadState = _VideoLoadState.idle;
    _errorMessage = null;
    if (resetViewport) _inViewport = false;
    if (resetAutoPlayedOnce) _hasAutoPlayedOnce = false;
    _pausedByViewport = false;
    if (resetUserPause) _pausedByUser = false;
    _showLoopPauseButton = false;
    _showChewieControls = false;
    _pauseRequestedDuringInit = false;
    _lastPosition = Duration.zero;
    _overlayMode.value = _ChromelessOverlayMode.none;
  }

  ({ChewieController? chewie, NgaVideoController? video})
  _detachPlayingControllers() {
    final chewie = _chewieController;
    final video = _videoController;
    _chewieController = null;
    _fullScreenRoute = null;
    _videoController = null;
    if (_wasAudiblePlaying) {
      _wasAudiblePlaying = false;
      // dispose / didUpdateWidget 不能同步写 Provider，且不能清掉新播放的标记。
      final coordinator = _coordinator;
      scheduleMicrotask(() {
        if (!_wasAudiblePlaying) coordinator?.releaseAudibleVideo(_token);
      });
    }
    unawaited(_initializingController?.dispose());
    _initializingController = null;
    video?.removeListener(_onVideoValueChanged);
    return (chewie: chewie, video: video);
  }

  void _resetPlaybackState() {
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    _coordinator?.unregisterVideo(_token);
    _disposeControllers();
    _resetPlaybackFields(
      resetViewport: true,
      resetUserPause: true,
      resetAutoPlayedOnce: true,
    );
  }

  void _scheduleSafeSetState() {
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  bool _canEvictToIdle() =>
      mounted &&
      !_inViewport &&
      !_isInPipOrEntering &&
      _loadState == _VideoLoadState.ready &&
      _videoController != null &&
      _chewieController?.isFullScreen != true;

  void _registerOffscreenPausedIfEligible() {
    if (!_canEvictToIdle()) return;
    _coordinator?.markOffscreenPaused(
      _token,
      canEvict: _canEvictToIdle,
      onEvict: _evictToIdle,
    );
  }

  void _evictToIdle() {
    if (!mounted ||
        _chewieController?.isFullScreen == true ||
        _loadState == _VideoLoadState.initializing ||
        _loadState == _VideoLoadState.idle) {
      return;
    }
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    _disposeControllers();
    _coordinator?.unregisterVideo(_token);
    _resetPlaybackFields();
    _attachScrollPosition();
    _scheduleSafeSetState();
  }

  void _handleAccountInvalidated() {
    if (!mounted) return;
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    final fullScreenRoute = _fullScreenRoute;
    if (fullScreenRoute != null && fullScreenRoute.isActive) {
      final detached = _detachPlayingControllers();
      final chewie = detached.chewie;
      final video = detached.video;
      if (video != null && video.value.isInitialized) {
        if (video.wantsPlay ||
            video.value.isPlaying ||
            video.value.isBuffering) {
          unawaited(video.pause());
        } else {
          video.cancelPendingPlay();
        }
      }
      fullScreenRoute.navigator?.removeRoute(fullScreenRoute);
      // 等待 ChewieState._pushFullScreenWidget 完成 exitFullScreen() 再释放控制器。
      unawaited(
        fullScreenRoute.completed.whenComplete(() {
          scheduleMicrotask(() {
            chewie?.dispose();
            if (video != null) {
              unawaited(video.dispose());
            }
          });
        }),
      );
    } else {
      _disposeControllers();
    }
    _resetPlaybackFields(resetViewport: true, resetUserPause: true);
    _attachScrollPosition();
    _scheduleSafeSetState();
  }

  void _onAutoplaySlotAvailable() {
    if (!mounted || !_inViewport || !_isPageVisible || !_isAutoplayMode) {
      return;
    }
    if (_loadState == _VideoLoadState.idle ||
        (_loadState == _VideoLoadState.ready &&
            _pausedByViewport &&
            !_pausedByUser)) {
      _onEnterViewport();
    }
  }

  void _disposeControllers() {
    final detached = _detachPlayingControllers();
    detached.chewie?.dispose();
    final transferredToPip =
        _pipNotifier?.detachOwner(_token, controller: detached.video) == true;
    final video = detached.video;
    if (video != null && !transferredToPip) {
      unawaited(video.dispose());
    }
  }

  void _onScrollChanged() {
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (!mounted || !_needsViewportTracking) return;
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (!mounted) return;
      _evaluateViewportVisibility();
    });
  }

  bool? _computeCurrentViewportVisibility() {
    if (!mounted) return false;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    final size = renderObject.size;
    if (size.height <= 0 || size.width <= 0) return null;

    final topLeft = renderObject.localToGlobal(Offset.zero);
    final itemRect = topLeft & size;

    Rect viewportRect;
    final scrollableRender = _scrollableState?.mounted == true
        ? _scrollableState!.context.findRenderObject()
        : null;
    if (scrollableRender is RenderBox &&
        scrollableRender.attached &&
        scrollableRender.hasSize) {
      viewportRect =
          scrollableRender.localToGlobal(Offset.zero) & scrollableRender.size;
    } else {
      viewportRect = Offset.zero & MediaQuery.sizeOf(context);
    }

    final intersection = itemRect.intersect(viewportRect);
    final visibleFraction = (intersection.isEmpty || intersection.height <= 0)
        ? 0.0
        : (intersection.height / itemRect.height).clamp(0.0, 1.0);
    final threshold = !_inViewport && _isAutoplayMode
        ? _enterViewportThreshold
        : _exitViewportThreshold;
    return visibleFraction >= threshold;
  }

  void _evaluateViewportVisibility() {
    if (!_needsViewportTracking ||
        _chewieController?.isFullScreen == true ||
        _isInPipOrEntering) {
      return;
    }
    // 被新页面覆盖时原路由可能仍保留布局；弹窗和播放器自己的全屏不暂停。
    if (!_isPageVisible) {
      _pauseForPageHidden();
      return;
    }
    final liveVisible = _computeCurrentViewportVisibility();
    if (liveVisible == null) return;

    if (!_inViewport && liveVisible) {
      _inViewport = true;
      _onEnterViewport();
    } else if (!liveVisible &&
        (_inViewport ||
            _videoController?.wantsPlay == true ||
            _videoController?.value.isPlaying == true ||
            _videoController?.value.isBuffering == true)) {
      _inViewport = false;
      _onExitViewport();
    }
  }

  void _onEnterViewport() {
    if (!mounted) return;
    _coordinator?.markInViewport(_token);
    if (_loadState == _VideoLoadState.idle) {
      if (!_isAutoplayMode) return;
      if (widget.mode == NgaVideoPlayMode.autoplayLoop) {
        if (_coordinator != null &&
            !_coordinator!.tryAcquireVisibleAutoplay(
              _token,
              onSlotAvailable: _onAutoplaySlotAvailable,
            )) {
          return;
        }
        unawaited(_initializeAndPlay(volume: 0.0, showControls: false));
      } else if (!_hasAutoPlayedOnce) {
        if (_coordinator != null &&
            !_coordinator!.tryAcquireVisibleAutoplay(
              _token,
              onSlotAvailable: _onAutoplaySlotAvailable,
            )) {
          return;
        }
        _hasAutoPlayedOnce = true;
        unawaited(_initializeAndPlay(volume: 0.0, showControls: false));
      }
      return;
    }
    final controller = _videoController;
    if (_loadState == _VideoLoadState.ready &&
        controller != null &&
        _pausedByViewport &&
        !_pausedByUser &&
        !controller.value.isPlaying) {
      if (widget.mode == NgaVideoPlayMode.autoplayLoop ||
          !isVideoPositionAtEnd(controller.value)) {
        if (_isAutoplayMode &&
            controller.value.volume <= 0 &&
            !_showChewieControls &&
            _coordinator != null &&
            !_coordinator!.tryAcquireVisibleAutoplay(
              _token,
              onSlotAvailable: _onAutoplaySlotAvailable,
            )) {
          return;
        }
        _pausedByViewport = false;
        unawaited(controller.play());
      }
    }
  }

  void _onExitViewport() {
    _coordinator?.releaseVisibleAutoplay(_token);
    final controller = _videoController;
    if (controller != null) {
      final wantedPlayback = controller.wantsPlay || controller.value.isPlaying;
      if (wantedPlayback || controller.value.isBuffering) {
        if (wantedPlayback) {
          _pausedByViewport = true;
        }
        unawaited(controller.pause());
      }
    }
    _registerOffscreenPausedIfEligible();
  }

  void _pauseForPageHidden() {
    final resumeLoopOnReturn =
        widget.mode == NgaVideoPlayMode.autoplayLoop &&
        !_pausedByUser &&
        (_pausedByViewport ||
            _videoController?.wantsPlay == true ||
            _videoController?.value.isPlaying == true);
    _inViewport = false;
    _pauseSilently();
    if (resumeLoopOnReturn) {
      _pausedByViewport = true;
    }
  }

  void _pauseSilently() {
    _pausedByViewport = false;
    _coordinator?.releaseVisibleAutoplay(_token);
    if (_loadState == _VideoLoadState.initializing) {
      _pauseRequestedDuringInit = true;
    }
    // 即使当前处于拖拽暂停或等待重播 seek，也要撤销后续的播放意图。
    final controller = _videoController;
    if (controller != null && controller.value.isInitialized) {
      if (controller.wantsPlay ||
          controller.value.isPlaying ||
          controller.value.isBuffering) {
        unawaited(controller.pause());
      } else {
        controller.cancelPendingPlay();
      }
    }
    _wasAudiblePlaying = false;
    _coordinator?.releaseAudibleVideo(_token);
    _pipNotifier?.clearAutoEnterCandidate(_token);
  }

  void _syncChromelessOverlayMode() {
    final controller = _videoController;
    final value = controller?.value;
    final _ChromelessOverlayMode next;
    if (value == null || !value.isInitialized || _showChewieControls) {
      next = _ChromelessOverlayMode.none;
    } else if (widget.mode.isLooping) {
      if (value.isPlaying) {
        next = _showLoopPauseButton
            ? _ChromelessOverlayMode.loopPause
            : _ChromelessOverlayMode.none;
      } else {
        next = _ChromelessOverlayMode.loopPlay;
      }
    } else if (!value.isPlaying && isVideoPositionAtEnd(value)) {
      next = _ChromelessOverlayMode.replay;
    } else {
      next = _ChromelessOverlayMode.none;
    }
    if (_overlayMode.value != next) {
      _overlayMode.value = next;
    }
  }

  void _setShowLoopPauseButton(bool visible) {
    if (_showLoopPauseButton == visible) return;
    _showLoopPauseButton = visible;
    _syncChromelessOverlayMode();
  }

  Future<bool> _exitFullScreenIfNeeded() async {
    if (_chewieController?.isFullScreen != true) return true;
    final route = _fullScreenRoute;
    if (route == null || !route.isCurrent) return false;
    route.navigator?.pop();
    // 等待 Chewie 完成 exitFullScreen 和路由退场，再释放旧控制器。
    await route.completed;
    if (identical(_fullScreenRoute, route)) {
      _fullScreenRoute = null;
    }
    return mounted;
  }

  Future<void> _reloadCompletedOnAndroid(
    NgaVideoController source, {
    Duration? initialPosition,
    required bool autoPlay,
  }) async {
    if (!mounted || !identical(_videoController, source)) return;
    final volume = source.value.volume;
    final speed = source.value.playbackSpeed;
    final pauseEpoch = source.pauseEpoch;
    final epoch = _initEpoch;
    if (!await _exitFullScreenIfNeeded()) return;
    if (!mounted ||
        epoch != _initEpoch ||
        !identical(_videoController, source)) {
      return;
    }
    await _initializeAndPlay(
      volume: volume,
      playbackSpeed: speed,
      showControls: _showChewieControls || !_isAutoplayMode,
      initialPosition: initialPosition,
      autoPlay: autoPlay,
      replacingForPip: _isInPipOrEntering,
      sourcePauseEpoch: pauseEpoch,
    );
  }

  Future<void> _initializeAndPlay({
    required double volume,
    required bool showControls,
    double playbackSpeed = 1.0,
    Duration? initialPosition,
    bool autoPlay = true,
    bool replacingForPip = false,
    int? sourcePauseEpoch,
    bool refreshSource = false,
  }) async {
    final trimmedUrl = widget.url.trim();
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      setState(() {
        _loadState = _VideoLoadState.error;
        _errorMessage = '视频地址无效';
      });
      _attachScrollPosition();
      return;
    }

    final muted = volume <= 0;

    final epoch = ++_initEpoch;
    final replacedChewie = replacingForPip ? _chewieController : null;
    final replacedVideo = replacingForPip ? _videoController : null;
    if (replacingForPip) {
      unawaited(_initializingController?.dispose());
      _initializingController = null;
    } else {
      _disposeControllers();
    }
    _pauseRequestedDuringInit = false;
    _coordinator?.markInViewport(_token);
    _coordinator?.registerActiveVideo(
      _token,
      onAccountInvalidated: _handleAccountInvalidated,
    );
    if (!replacingForPip) {
      setState(() {
        _loadState = _VideoLoadState.initializing;
        _errorMessage = null;
        _showChewieControls = showControls;
      });
    } else {
      _showChewieControls = showControls;
    }
    _attachScrollPosition();
    _scheduleVisibilityCheck();

    if (autoPlay && (!muted || !widget.mode.isAutoplay)) {
      _wasAudiblePlaying = true;
      _coordinator?.activateAudibleVideo(_token);
    }

    var playbackUri = uri;
    final resolveSource = widget.resolveSource;
    if (resolveSource != null) {
      try {
        playbackUri = await resolveSource(refresh: refreshSource);
      } catch (_) {
        if (!mounted || epoch != _initEpoch) return;
        final onSourceUnavailable = widget.onSourceUnavailable;
        if (onSourceUnavailable == null) {
          _showInitializeError('获取播放地址失败，可重试或使用外部浏览器打开');
        } else {
          final canceled = _pauseRequestedDuringInit;
          _resetPlaybackState();
          setState(() {});
          // 期间已改看其他视频或离开页面时停在封面，再点才播，不抢回播放。
          if (!canceled) onSourceUnavailable();
        }
        return;
      }
      if (!mounted || epoch != _initEpoch) return;
    }

    late final NgaVideoController controller;
    controller = NgaVideoController(
      videoUri: playbackUri,
      muted: muted,
      mixWithOthers: widget.mode.isLooping,
      onAndroidReload: ({initialPosition, required autoPlay}) =>
          _reloadCompletedOnAndroid(
            controller,
            initialPosition: initialPosition,
            autoPlay: autoPlay,
          ),
    );
    _initializingController = controller;
    try {
      await controller.initialize().timeout(const Duration(seconds: 20));
      if (!mounted || epoch != _initEpoch) return;

      await applyNgaVideoControllerSettings(
        controller,
        looping: widget.mode.isLooping,
        volume: volume,
        playbackSpeed: playbackSpeed,
        initialPosition: initialPosition,
      );

      if (!mounted || epoch != _initEpoch) return;
      _initializingController = null;

      final videoSize = controller.value.size;
      if (videoSize.width > 0 && videoSize.height > 0) {
        _aspectRatio = controller.value.aspectRatio;
      }

      controller.addListener(_onVideoValueChanged);
      if (replacingForPip) {
        replacedVideo?.removeListener(_onVideoValueChanged);
        _chewieController = null;
      }
      _videoController = controller;

      if (showControls) {
        _ensureChewieController(controller);
      }

      final sourcePausedDuringReload =
          replacedVideo != null &&
          sourcePauseEpoch != null &&
          replacedVideo.pauseEpoch != sourcePauseEpoch;
      final pipStillHostingReplaced =
          replacingForPip &&
          _pipNotifier?.isHostingController(_token, replacedVideo) == true;
      final pipClosedOrSwitched = replacingForPip && !pipStillHostingReplaced;

      if (pipStillHostingReplaced) {
        final replacement = _buildPipCandidate();
        if (replacement != null) {
          _pipNotifier?.replaceSessionController(
            replacement,
            isDetached: false,
          );
        }
      }

      setState(() {
        _loadState = _VideoLoadState.ready;
      });
      _syncChromelessOverlayMode();

      if (replacingForPip) {
        replacedChewie?.dispose();
        if (replacedVideo != null && !identical(replacedVideo, controller)) {
          unawaited(replacedVideo.dispose());
        }
      }

      final pausedDuringInit =
          _pauseRequestedDuringInit ||
          sourcePausedDuringReload ||
          pipClosedOrSwitched;
      _pauseRequestedDuringInit = false;
      final shouldPlayNow =
          autoPlay &&
          !pausedDuringInit &&
          (pipStillHostingReplaced ||
              (_isPageVisible && (_inViewport || showControls)));
      if (shouldPlayNow) {
        await controller.play();
        _syncPipAutoEnterCandidate();
      } else {
        _coordinator?.releaseVisibleAutoplay(_token);
        if (autoPlay && !pausedDuringInit) {
          _pausedByViewport = true;
        }
        if (_wasAudiblePlaying) {
          _wasAudiblePlaying = false;
          _coordinator?.releaseAudibleVideo(_token);
        }
        if (!_inViewport) {
          _registerOffscreenPausedIfEligible();
        }
      }
    } catch (err) {
      if (!mounted || epoch != _initEpoch) return;
      _showInitializeError(
        err is PlatformException && err.message?.trim().isNotEmpty == true
            ? err.message!.trim()
            : '视频加载失败，可重试或使用外部浏览器打开',
      );
    }
  }

  void _showInitializeError(String message) {
    _coordinator?.unregisterVideo(_token);
    _disposeControllers();
    setState(() {
      _loadState = _VideoLoadState.error;
      _errorMessage = message;
    });
    _attachScrollPosition();
  }

  ChewieController _ensureChewieController(VideoPlayerController controller) {
    final existing = _chewieController;
    if (existing != null) return existing;

    final ratio = resolveVideoAspectRatio(
      controller.value,
      fallback: _aspectRatio ?? _defaultVideoAspectRatio,
    );

    late final ChewieController chewie;
    chewie = buildNgaChewieController(
      controller: controller,
      aspectRatio: ratio,
      isApple: context.isAppleStyle,
      looping: widget.mode.isLooping,
      allowFullScreen: true,
      onEnterPip:
          _pipNotifier != null &&
              controller is NgaVideoController &&
              controller.nativePlayerId >= 0
          ? _handleEnterFloating
          : null,
      onDownload: _canDownload ? _handleDownload : null,
      onOpenExternal: _handleOpenExternal,
      routePageBuilder:
          (routeContext, animation, secondaryAnimation, controllerProvider) {
            final route = ModalRoute.of(routeContext);
            if (!identical(_fullScreenRoute, route)) {
              _fullScreenRoute = route;
              // 此时系统还没开始转屏。
              _viewSizeBeforeFullScreen = View.of(routeContext).physicalSize;
              _coordinator?.markInViewport(_token);
              _coordinator?.releaseVisibleAutoplay(_token);
              if (route != null) {
                unawaited(
                  route.completed.whenComplete(() {
                    if (identical(_fullScreenRoute, route)) {
                      _fullScreenRoute = null;
                      if (mounted) _scheduleVisibilityCheck();
                    }
                  }),
                );
              }
            }
            return Scaffold(
              resizeToAvoidBottomInset: false,
              body: GestureDetector(
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > chewie.swipeThreshold) {
                    chewie.exitFullScreen();
                  }
                },
                child: Container(
                  alignment: Alignment.center,
                  color: Colors.black,
                  child: controllerProvider,
                ),
              ),
            );
          },
      errorBuilder: (context, errorMessage) => _buildErrorSurface(
        context,
        message: errorMessage.trim().isNotEmpty
            ? errorMessage.trim()
            : '视频播放失败',
      ),
    );
    _chewieController = chewie;
    return chewie;
  }

  void _onVideoValueChanged() {
    if (!mounted) return;
    final controller = _videoController;
    if (controller == null) return;
    final value = controller.value;

    if (value.hasError) {
      _coordinator?.releaseVisibleAutoplay(_token);
      if (_wasAudiblePlaying) {
        _wasAudiblePlaying = false;
        _coordinator?.releaseAudibleVideo(_token);
      }
      // 全屏路由仍依赖内联 Chewie，保留它并由自定义控制栏展示错误。
      if (_chewieController != null || _loadState == _VideoLoadState.error) {
        return;
      }
      _coordinator?.unregisterVideo(_token);
      final message = value.errorDescription?.trim().isNotEmpty == true
          ? value.errorDescription!.trim()
          : '视频播放出错，请重试或外部打开';
      setState(() {
        _loadState = _VideoLoadState.error;
        _errorMessage = message;
      });
      _attachScrollPosition();
      return;
    }
    if (value.isInitialized) _lastPosition = value.position;

    if (widget.mode.isAutoplay &&
        !_showChewieControls &&
        !value.isPlaying &&
        !value.isBuffering &&
        !controller.wantsPlay) {
      _coordinator?.releaseVisibleAutoplay(_token);
    }

    final isAudiblePlaying =
        value.isPlaying && (value.volume > 0 || !widget.mode.isAutoplay);
    if (isAudiblePlaying && !_wasAudiblePlaying) {
      _wasAudiblePlaying = true;
      _coordinator?.activateAudibleVideo(_token);
    } else if (!isAudiblePlaying && _wasAudiblePlaying) {
      _wasAudiblePlaying = false;
      _coordinator?.releaseAudibleVideo(_token);
    }

    if (!_showChewieControls) {
      _syncChromelessOverlayMode();
    }
    _syncPipAutoEnterCandidate();
  }

  void _scheduleHideLoopPauseButton() {
    _loopPauseHideTimer?.cancel();
    _loopPauseHideTimer = Timer(_loopPauseButtonAutoHideDelay, () {
      if (!mounted) return;
      _setShowLoopPauseButton(false);
    });
  }

  void _handleLoopPauseButtonTap() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      unawaited(_initializeAndPlay(volume: 0.0, showControls: false));
      return;
    }
    _loopPauseHideTimer?.cancel();
    if (controller.value.isPlaying) {
      _pausedByUser = true;
      _pausedByViewport = false;
      _coordinator?.releaseVisibleAutoplay(_token);
      _setShowLoopPauseButton(false);
      unawaited(controller.pause());
    } else {
      _pausedByUser = false;
      _pausedByViewport = false;
      if (_inViewport) {
        _coordinator?.tryAcquireVisibleAutoplay(_token);
      }
      _setShowLoopPauseButton(false);
      unawaited(controller.play());
    }
  }

  void _handleAutoplaySurfaceTap() {
    final controller = _videoController;
    if (widget.mode == NgaVideoPlayMode.autoplayLoop) {
      if (controller == null || !controller.value.isInitialized) {
        unawaited(_initializeAndPlay(volume: 0.0, showControls: false));
        return;
      }
      if (!controller.value.isPlaying) {
        _handleLoopPauseButtonTap();
        return;
      }
      // 循环播放中点击画面：切换显示暂停按钮，2.5 秒无操作自动收起。
      if (_showLoopPauseButton) {
        _loopPauseHideTimer?.cancel();
        _setShowLoopPauseButton(false);
      } else {
        _setShowLoopPauseButton(true);
        _scheduleHideLoopPauseButton();
      }
      return;
    }

    if (controller == null || !controller.value.isInitialized) {
      unawaited(_initializeAndPlay(volume: 0.0, showControls: true));
      return;
    }
    _coordinator?.releaseVisibleAutoplay(_token);
    setState(() {
      _showChewieControls = true;
    });
    _syncChromelessOverlayMode();

    if (!controller.value.isPlaying) {
      unawaited(controller.play());
    }
  }

  void _handleStandardPlayTap() {
    unawaited(_initializeAndPlay(volume: 1.0, showControls: true));
  }

  bool get _canDownload => widget.resolveSource == null;

  Future<void> _handleDownload() => downloadAttachmentWithToast(
    url: widget.url,
    fileName: _title,
    onDownload: widget.onDownload,
    isMounted: () => mounted,
  );

  Future<void> _handleOpenExternal() => openExternalAttachmentUrl(
    url: widget.url,
    onOpenExternal: widget.onOpenExternal,
  );

  Widget _buildSizedVideoBox(BuildContext context, {required Widget child}) {
    final radius = context.isAppleStyle ? 16.0 : 12.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: NgaVideoBox(
            key: _videoBoxKey,
            aspectRatio: _aspectRatio,
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = widget.url.trim();
    if (trimmedUrl.isEmpty) {
      return Text(widget.isExternal ? '[站外视频]' : '[视频]');
    }

    if (!_isPlatformSupported) {
      return _buildLinuxFallback(context);
    }

    return _buildSizedVideoBox(context, child: _buildPlayerBody(context));
  }

  Widget _buildPlayerBody(BuildContext context) {
    switch (_loadState) {
      case _VideoLoadState.idle:
        return _buildPosterPlaceholder(
          context,
          showPlayButton: !_isAutoplayMode,
          onTap: _isAutoplayMode
              ? _handleAutoplaySurfaceTap
              : _handleStandardPlayTap,
        );
      case _VideoLoadState.initializing:
        return Stack(
          fit: StackFit.expand,
          children: [
            _buildPosterBackground(context),
            const ColoredBox(color: Color(0x52000000)),
            const Center(
              child: AppActivityIndicator(radius: 14, color: Colors.white),
            ),
            _buildTopRightMoreMenu(),
          ],
        );
      case _VideoLoadState.error:
        return _buildErrorSurface(context, message: _errorMessage ?? '视频加载失败');
      case _VideoLoadState.ready:
        final controller = _videoController;
        if (controller == null ||
            (!controller.value.isInitialized && _chewieController == null)) {
          return _buildPosterPlaceholder(
            context,
            showPlayButton: true,
            onTap: _handleStandardPlayTap,
          );
        }
        if (_isInInlinePipPlaceholder) {
          return _buildInlinePipPlaceholder(context);
        }
        if (_showChewieControls) {
          final chewie = _ensureChewieController(controller);
          return ColoredBox(
            color: Colors.black,
            child: Chewie(key: ObjectKey(chewie), controller: chewie),
          );
        }
        return _buildChromelessAutoplayView(context, controller);
    }
  }

  Widget _buildInlinePipPlaceholder(BuildContext context) {
    final isApple = context.isAppleStyle;
    return Stack(
      key: const Key('nga_video_inline_pip_placeholder'),
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF141418)),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isApple
                      ? CupertinoIcons.rectangle_on_rectangle
                      : Icons.picture_in_picture_alt_rounded,
                  color: Colors.white70,
                  size: 30,
                ),
                const SizedBox(height: 8),
                Text(
                  _isInSystemPipPlaceholder ? '正在画中画中播放' : '正在小窗播放',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.tonal(
                  key: const Key('nga_video_inline_pip_reclaim_button'),
                  onPressed: () => unawaited(_pipNotifier?.reclaimToInline()),
                  child: const Text('收回'),
                ),
              ],
            ),
          ),
        ),
        _buildTopRightMoreMenu(),
      ],
    );
  }

  Widget _buildChromelessAutoplayView(
    BuildContext context,
    VideoPlayerController controller,
  ) {
    final badgeText = widget.mode.isLooping ? 'GIF' : '静音';
    final isApple = context.isAppleStyle;
    return GestureDetector(
      key: const Key('nga_video_chromeless_surface'),
      behavior: HitTestBehavior.opaque,
      onTap: _handleAutoplaySurfaceTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          Center(
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio,
              child: DarkMediaDimmer(child: VideoPlayer(controller)),
            ),
          ),
          ValueListenableBuilder<_ChromelessOverlayMode>(
            valueListenable: _overlayMode,
            builder: (context, overlayMode, _) {
              if (overlayMode == _ChromelessOverlayMode.none) {
                return const SizedBox.shrink();
              }

              final colorScheme = Theme.of(context).colorScheme;
              final isPauseAction =
                  overlayMode == _ChromelessOverlayMode.loopPause;
              final (IconData icon, String tooltip) = switch (overlayMode) {
                _ChromelessOverlayMode.loopPause => (
                  isApple ? CupertinoIcons.pause_fill : Icons.pause_rounded,
                  '暂停循环播放',
                ),
                _ChromelessOverlayMode.loopPlay => (
                  isApple ? CupertinoIcons.play_fill : Icons.play_arrow_rounded,
                  '继续循环播放',
                ),
                _ChromelessOverlayMode.replay => (
                  isApple
                      ? CupertinoIcons.arrow_counterclockwise
                      : Icons.replay_rounded,
                  '重播',
                ),
                _ChromelessOverlayMode.none => (Icons.play_arrow_rounded, ''),
              };

              final buttonKey = widget.mode.isLooping
                  ? const Key('nga_video_loop_toggle_button')
                  : const Key('nga_video_replay_button');
              final onButtonTap = widget.mode.isLooping
                  ? _handleLoopPauseButtonTap
                  : _handleAutoplaySurfaceTap;
              final shadows = [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ];

              if (!isApple) {
                final colors = resolveMaterialVideoButtonColors(colorScheme);
                return Center(
                  child: MaterialExpressiveMorphButton(
                    key: buttonKey,
                    surfaceKey: widget.mode.isLooping
                        ? const Key('nga_video_loop_toggle_button_surface')
                        : null,
                    tooltip: tooltip,
                    size: 48,
                    borderRadius: isPauseAction ? 14 : 24,
                    backgroundColor: colors.background,
                    foregroundColor: colors.foreground,
                    boxShadow: shadows,
                    onTap: onButtonTap,
                    child: Icon(icon, color: colors.foreground, size: 24),
                  ),
                );
              }

              return Center(
                child: Tooltip(
                  message: tooltip,
                  child: GestureDetector(
                    key: buttonKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: onButtonTap,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xA6000000),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.65),
                          width: 1.2,
                        ),
                        boxShadow: shadows,
                      ),
                      child: Icon(icon, color: Colors.white, size: 24),
                    ),
                  ),
                ),
              );
            },
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: IgnorePointer(
              child: _VideoBadge(
                icon: widget.mode.isLooping
                    ? null
                    : (isApple
                          ? CupertinoIcons.volume_off
                          : Icons.volume_off_rounded),
                label: badgeText,
              ),
            ),
          ),
          _buildTopRightMoreMenu(),
        ],
      ),
    );
  }

  Widget _buildPosterPlaceholder(
    BuildContext context, {
    required bool showPlayButton,
    required VoidCallback onTap,
    String? bottomHint,
  }) {
    final isApple = context.isAppleStyle;
    final badgeLabel =
        widget.badgeLabel ??
        switch (widget.mode) {
          NgaVideoPlayMode.autoplayLoop => 'GIF',
          NgaVideoPlayMode.autoplayOnce => '短视频',
          NgaVideoPlayMode.standardPlayer => widget.isExternal ? '站外视频' : '视频',
        };
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          key: const Key('nga_video_poster_surface'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildPosterBackground(context),
              const ColoredBox(color: Color(0x38000000)),
              if (showPlayButton)
                Center(
                  child: isApple
                      ? Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: const Color(0x88242428),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.72),
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            CupertinoIcons.play_fill,
                            color: Colors.white,
                            size: 26,
                          ),
                        )
                      : () {
                          final colors = resolveMaterialVideoButtonColors(
                            Theme.of(context).colorScheme,
                          );
                          return Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: colors.background,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.foreground.withValues(
                                  alpha: 0.18,
                                ),
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              Icons.play_arrow_rounded,
                              color: colors.foreground,
                              size: 32,
                            ),
                          );
                        }(),
                ),
              Positioned(
                left: 8,
                top: 8,
                child: _VideoBadge(label: badgeLabel),
              ),
              if (bottomHint != null || !widget.mode.isAutoplay)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 18, 10, 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xB8000000)],
                      ),
                    ),
                    child: Text(
                      bottomHint ?? _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        _buildTopRightMoreMenu(),
      ],
    );
  }

  Widget _buildPosterBackground(BuildContext context) {
    final fallbackIcon = Center(
      child: Icon(
        AppIcons.video(context),
        size: 40,
        color: Colors.white.withValues(alpha: 0.25),
      ),
    );
    final poster = _resolvedPosterUrl;
    return ColoredBox(
      color: const Color(0xFF1E1E22),
      child: poster == null || poster.isEmpty
          ? fallbackIcon
          : _VideoPosterImage(posterUrl: poster, fallbackIcon: fallbackIcon),
    );
  }

  Widget _buildTopRightMoreMenu() {
    return Positioned(
      top: 6,
      right: 6,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0x8A000000),
          borderRadius: BorderRadius.circular(18),
        ),
        child: AttachmentMoreMenuButton(
          url: widget.url.trim(),
          fileName: _title,
          canDownload: _canDownload,
          onDownload: widget.onDownload,
          onOpenExternal: widget.onOpenExternal,
          iconColor: Colors.white,
          iconSize: 18,
          buttonSize: 32,
        ),
      ),
    );
  }

  Future<void> _retry() async {
    final epoch = _initEpoch;
    // 地址过期的来源重试后接着播放，普通视频仍从头开始。
    final initialPosition = widget.resolveSource == null ? null : _lastPosition;
    if (!await _exitFullScreenIfNeeded()) return;
    if (!mounted || epoch != _initEpoch) return;
    await _initializeAndPlay(
      volume: _isAutoplayMode ? 0.0 : 1.0,
      showControls: _showChewieControls || !_isAutoplayMode,
      initialPosition: initialPosition,
      refreshSource: true,
    );
  }

  Widget _buildErrorSurface(BuildContext context, {required String message}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF1B1B1F)),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  context.isAppleStyle
                      ? CupertinoIcons.exclamationmark_triangle
                      : Icons.error_outline_rounded,
                  color: Colors.white70,
                  size: 30,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => unawaited(_retry()),
                      child: const Text('重试'),
                    ),
                    OutlinedButton(
                      onPressed: () => unawaited(_handleOpenExternal()),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white38),
                      ),
                      child: const Text('外部打开'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        _buildTopRightMoreMenu(),
      ],
    );
  }

  Widget _buildLinuxFallback(BuildContext context) {
    final hasPoster =
        _resolvedPosterUrl != null && _resolvedPosterUrl!.isNotEmpty;
    if (hasPoster) {
      return _buildSizedVideoBox(
        context,
        child: _buildPosterPlaceholder(
          context,
          showPlayButton: true,
          onTap: () => unawaited(_handleOpenExternal()),
          bottomHint: '$_title · 点击使用外部播放器打开',
        ),
      );
    }

    if (context.isAppleStyle) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _AppleFallbackCard(
            key: const Key('nga_video_linux_fallback_card'),
            title: _title,
            url: widget.url.trim(),
            onTap: () => unawaited(_handleOpenExternal()),
            canDownload: _canDownload,
            onDownload: widget.onDownload,
            onOpenExternal: widget.onOpenExternal,
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(Dimen.radiusM),
            border: Border.all(color: colorScheme.outlineVariant, width: 1),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('nga_video_linux_fallback_card'),
              borderRadius: BorderRadius.circular(Dimen.radiusM),
              onTap: () => unawaited(_handleOpenExternal()),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        AppIcons.video(context),
                        size: 20,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '点击使用外部浏览器打开视频',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AttachmentMoreMenuButton(
                      url: widget.url.trim(),
                      fileName: _title,
                      canDownload: _canDownload,
                      onDownload: widget.onDownload,
                      onOpenExternal: widget.onOpenExternal,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppleFallbackCard extends StatefulWidget {
  const _AppleFallbackCard({
    super.key,
    required this.title,
    required this.url,
    required this.onTap,
    required this.canDownload,
    required this.onDownload,
    required this.onOpenExternal,
  });

  final String title;
  final String url;
  final VoidCallback onTap;
  final bool canDownload;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  State<_AppleFallbackCard> createState() => _AppleFallbackCardState();
}

class _AppleFallbackCardState extends State<_AppleFallbackCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final primaryLabel = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final secondaryLabel = isDark
        ? Colors.white.withValues(alpha: 0.56)
        : const Color(0xFF3C3C43).withValues(alpha: 0.62);
    final accentColor = colorScheme.primary;
    final surfaceColor = isDark
        ? (_pressed ? const Color(0xFF2E2E32) : const Color(0xFF242426))
        : (_pressed ? const Color(0xFFE5E5EA) : const Color(0xFFF2F2F7));
    final borderColor = highContrast
        ? colorScheme.outline
        : isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: borderColor,
            width: highContrast ? 1.0 : 0.5,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: isDark ? 0.22 : 0.13),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: accentColor.withValues(alpha: isDark ? 0.24 : 0.16),
                  width: 0.5,
                ),
              ),
              child: SizedBox.square(
                dimension: 38,
                child: Icon(
                  CupertinoIcons.play_rectangle_fill,
                  size: 19,
                  color: accentColor,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: primaryLabel,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '点击使用外部浏览器打开视频',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      letterSpacing: -0.1,
                      color: secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: (isDark ? Colors.white : Colors.black).withValues(
                  alpha: isDark ? 0.10 : 0.055,
                ),
                shape: BoxShape.circle,
              ),
              child: AttachmentMoreMenuButton(
                url: widget.url,
                fileName: widget.title,
                canDownload: widget.canDownload,
                onDownload: widget.onDownload,
                onOpenExternal: widget.onOpenExternal,
                iconColor: secondaryLabel,
                iconSize: 15,
                buttonSize: 28,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoPosterImage extends StatelessWidget {
  const _VideoPosterImage({
    required this.posterUrl,
    required this.fallbackIcon,
  });

  final String posterUrl;
  final Widget fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return DarkMediaDimmer(
      child: CachedNetworkImage(
        imageUrl: posterUrl,
        fit: BoxFit.contain,
        memCacheWidth: resolveContentImageDecodeWidthOf(
          context,
          url: posterUrl,
        ),
        fadeInDuration: Motion.resolveDuration(
          context,
          const Duration(milliseconds: 120),
        ),
        placeholder: (_, _) => const SizedBox.expand(),
        errorWidget: (_, _, _) => fallbackIcon,
      ),
    );
  }
}

class _VideoBadge extends StatelessWidget {
  const _VideoBadge({required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// [context] 对应组件在屏幕上的位置，尚未布局时为空。
Rect? globalRectOf(BuildContext? context) {
  final box = context?.findRenderObject();
  return box is RenderBox && box.attached && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
}

/// 按 [resolveNgaVideoBoxSize] 决定视频的显示尺寸。
///
/// 不用 `LayoutBuilder`：它不支持固有尺寸查询，放进表格里的折叠块、引用等容器
/// 时，测量列宽会抛异常。
class NgaVideoBox extends SingleChildRenderObjectWidget {
  const NgaVideoBox({super.key, required this.aspectRatio, super.child});

  final double? aspectRatio;

  @override
  RenderNgaVideoBox createRenderObject(BuildContext context) =>
      RenderNgaVideoBox(aspectRatio);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderNgaVideoBox renderObject,
  ) {
    renderObject.aspectRatio = aspectRatio;
  }
}

class RenderNgaVideoBox extends RenderProxyBox {
  RenderNgaVideoBox(this._aspectRatio);

  double? _aspectRatio;
  set aspectRatio(double? value) {
    if (_aspectRatio == value) return;
    _aspectRatio = value;
    markNeedsLayout();
  }

  Size _sizeFor(double maxWidth) =>
      resolveNgaVideoBoxSize(maxWidth: maxWidth, aspectRatio: _aspectRatio);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_sizeFor(constraints.maxWidth));

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
    child?.layout(BoxConstraints.tight(size));
  }

  @override
  double computeMinIntrinsicWidth(double height) => 160;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _sizeFor(double.infinity).width;

  @override
  double computeMinIntrinsicHeight(double width) => _sizeFor(width).height;

  @override
  double computeMaxIntrinsicHeight(double width) => _sizeFor(width).height;
}
