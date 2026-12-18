import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/apple_video_controls.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_video_controls.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/picture_utils.dart';

const double _defaultVideoAspectRatio = 16 / 9;
const double _minVideoAspectRatio = 0.35;
const double _maxVideoAspectRatio = 3.0;
const double _maxInlineVideoHeight = 420.0;
const double _enterViewportThreshold = 0.4;
const double _exitViewportThreshold = 0.15;
const Duration _loopPauseButtonAutoHideDelay = Duration(milliseconds: 2500);

/// 根据父容器可用宽度与视频原始比例计算受限后的有限尺寸，避免：
/// 1. 竖屏长视频占满整个阅读视口；
/// 2. `Chewie` 在无限高度的列表容器中因无界约束抛出布局异常。
@visibleForTesting
Size resolveNgaVideoBoxSize({
  required double maxWidth,
  double? aspectRatio,
  double maxHeight = _maxInlineVideoHeight,
}) {
  final safeMaxWidth = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 320.0;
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

/// 从视频 URL 提取展示名称。
String extractVideoDisplayTitle(String url, {required bool isExternal}) {
  final extracted = extractAttachmentFileNameFromUrl(url);
  if (extracted.isNotEmpty) return extracted;
  return isExternal ? '站外视频' : '视频';
}

bool _hasProviderScope(BuildContext context) {
  try {
    ProviderScope.containerOf(context, listen: false);
    return true;
  } on StateError {
    return false;
  }
}

/// 帖子楼层内联视频播放组件，对齐 NGA 网页端两类显示形态：
/// 1. **无控制条、滚入视口自动播**（[NgaVideoPlayMode.autoplayLoop] /
///    [NgaVideoPlayMode.autoplayOnce]）：静音加载、滚入视口自动播放、滚出自动暂停；
///    点击画面临时呼出 Chewie 控制条，暂停或播完 2 秒后自动隐藏。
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

class _NgaVideoPlayerState extends State<NgaVideoPlayer>
    with WidgetsBindingObserver {
  static int _instanceCounter = 0;

  late final String _token;
  late String _title;
  String? _resolvedPosterUrl;
  double? _aspectRatio;

  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  _VideoLoadState _loadState = _VideoLoadState.idle;
  String? _errorMessage;

  ScrollPosition? _scrollPosition;
  bool _inViewport = false;
  bool _visibilityScheduled = false;
  bool _hasAutoPlayedOnce = false;
  bool _pausedByViewport = false;
  bool _pausedByUser = false;
  bool _showLoopPauseButton = false;
  bool _showChewieControls = false;
  bool _disposed = false;
  int _initEpoch = 0;
  Timer? _loopPauseHideTimer;
  bool? _lastIsAppleStyle;
  int? _lastPrimaryColorValue;

  ProviderSubscription<InlineVideoPlaybackState>? _coordinatorSub;

  bool get _isPlatformSupported =>
      widget.platformSupportedOverride ?? isInlineVideoSupportedPlatform();

  bool get _isAutoplayMode => widget.mode.isAutoplay;

  @override
  void initState() {
    super.initState();
    _token = 'nga_video_${++_instanceCounter}';
    WidgetsBinding.instance.addObserver(this);
    _syncMetadata();
    _scheduleVisibilityCheck();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachScrollPosition();
    _attachCoordinator();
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
    }
    if (urlChanged || modeChanged || platformChanged) {
      _resetPlaybackState();
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _pauseSilently();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    _scrollPosition?.removeListener(_onScrollChanged);
    _scrollPosition = null;
    _coordinatorSub?.close();
    _coordinatorSub = null;
    WidgetsBinding.instance.removeObserver(this);
    _disposeControllers();
    super.dispose();
  }

  void _syncMetadata() {
    final trimmedUrl = widget.url.trim();
    _title = extractVideoDisplayTitle(
      trimmedUrl,
      isExternal: widget.isExternal,
    );
    _resolvedPosterUrl = _normalizePosterUrl(widget.posterUrl, trimmedUrl);
    if (widget.initialWidth != null &&
        widget.initialHeight != null &&
        widget.initialWidth! > 0 &&
        widget.initialHeight! > 0) {
      _aspectRatio = widget.initialWidth! / widget.initialHeight!;
    } else {
      final meta = widget.isExternal
          ? null
          : parseNgaAttachmentMeta(trimmedUrl);
      if (meta?.width != null &&
          meta?.height != null &&
          meta!.width! > 0 &&
          meta.height! > 0) {
        _aspectRatio = meta.width! / meta.height!;
      } else {
        _aspectRatio = null;
      }
    }
  }

  String? _normalizePosterUrl(String? explicitPoster, String videoUrl) {
    final trimmed = explicitPoster?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    if (widget.isExternal) return null;
    return resolveNgaVideoPosterUrl(videoUrl);
  }

  void _attachScrollPosition() {
    final nextPosition = Scrollable.maybeOf(context)?.position;
    if (identical(nextPosition, _scrollPosition)) return;
    _scrollPosition?.removeListener(_onScrollChanged);
    _scrollPosition = nextPosition;
    _scrollPosition?.addListener(_onScrollChanged);
  }

  void _attachCoordinator() {
    if (!_hasProviderScope(context)) {
      _coordinatorSub?.close();
      _coordinatorSub = null;
      return;
    }
    if (_coordinatorSub != null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    _coordinatorSub = container.listen<InlineVideoPlaybackState>(
      inlineVideoPlaybackProvider,
      (previous, next) {
        if (_disposed) return;
        if (previous != null && next.pauseAllEpoch != previous.pauseAllEpoch) {
          _pauseSilently();
          return;
        }
        final activeToken = next.activeAudibleToken;
        if (activeToken != null && activeToken != _token) {
          final controller = _videoController;
          if (controller != null &&
              controller.value.isInitialized &&
              controller.value.isPlaying &&
              (controller.value.volume > 0 || !widget.mode.isAutoplay)) {
            _pauseSilently();
          }
        }
      },
    );
  }

  InlineVideoPlaybackNotifier? _readCoordinatorNotifier() {
    if (!_hasProviderScope(context)) return null;
    return ProviderScope.containerOf(
      context,
      listen: false,
    ).read(inlineVideoPlaybackProvider.notifier);
  }

  void _syncChewieStyleIfNeeded() {
    final isApple = context.isAppleStyle;
    final primaryValue = Theme.of(context).colorScheme.primary.toARGB32();
    final changed =
        _lastIsAppleStyle != null &&
        (_lastIsAppleStyle != isApple ||
            _lastPrimaryColorValue != primaryValue);
    _lastIsAppleStyle = isApple;
    _lastPrimaryColorValue = primaryValue;

    if (!changed) return;
    final existingChewie = _chewieController;
    final video = _videoController;
    if (existingChewie == null ||
        video == null ||
        !video.value.isInitialized ||
        existingChewie.isFullScreen) {
      return;
    }
    // 设计风格或主题色切换时仅重建 ChewieController，复用同一 VideoPlayerController 不断播。
    existingChewie.dispose();
    _chewieController = null;
    _ensureChewieController(video);
  }

  void _resetPlaybackState() {
    _initEpoch++;
    _loopPauseHideTimer?.cancel();
    _disposeControllers();
    _loadState = _VideoLoadState.idle;
    _errorMessage = null;
    _hasAutoPlayedOnce = false;
    _pausedByViewport = false;
    _pausedByUser = false;
    _showLoopPauseButton = false;
    _showChewieControls = false;
  }

  void _disposeControllers() {
    final chewie = _chewieController;
    final video = _videoController;
    _chewieController = null;
    _videoController = null;
    video?.removeListener(_onVideoValueChanged);
    chewie?.dispose();
    if (video != null) {
      unawaited(video.dispose());
    }
  }

  void _onScrollChanged() {
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_disposed || !_isPlatformSupported || !_isAutoplayMode) return;
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (_disposed || !mounted) return;
      _evaluateViewportVisibility();
    });
  }

  void _evaluateViewportVisibility() {
    if (!_isPlatformSupported || !_isAutoplayMode) return;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return;
    }
    final size = renderObject.size;
    if (size.height <= 0 || size.width <= 0) return;

    final topLeft = renderObject.localToGlobal(Offset.zero);
    final itemRect = topLeft & size;

    Rect viewportRect;
    final scrollableRender = Scrollable.maybeOf(context)?.context
        .findRenderObject();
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

    if (!_inViewport && visibleFraction >= _enterViewportThreshold) {
      _inViewport = true;
      _onEnterViewport();
    } else if (_inViewport && visibleFraction < _exitViewportThreshold) {
      _inViewport = false;
      _onExitViewport();
    }
  }

  void _onEnterViewport() {
    if (!_isAutoplayMode || _disposed) return;
    if (_loadState == _VideoLoadState.idle) {
      if (widget.mode == NgaVideoPlayMode.autoplayLoop) {
        unawaited(_initializeAndPlay(muted: true, showControls: false));
      } else if (!_hasAutoPlayedOnce) {
        _hasAutoPlayedOnce = true;
        unawaited(_initializeAndPlay(muted: true, showControls: false));
      }
      return;
    }
    final controller = _videoController;
    if (_loadState == _VideoLoadState.ready &&
        controller != null &&
        _pausedByViewport &&
        !_pausedByUser &&
        !controller.value.isPlaying) {
      _pausedByViewport = false;
      final isEnded = _isAtEnd(controller.value);
      if (widget.mode == NgaVideoPlayMode.autoplayLoop || !isEnded) {
        unawaited(controller.play());
      }
    }
  }

  void _onExitViewport() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    if (_chewieController?.isFullScreen == true) return;
    if (controller.value.isPlaying) {
      _pausedByViewport = true;
      unawaited(controller.pause());
    }
  }

  bool _isAtEnd(VideoPlayerValue value) {
    final duration = value.duration;
    if (duration <= Duration.zero) return false;
    return value.position >= duration - const Duration(milliseconds: 120);
  }

  void _pauseSilently() {
    final controller = _videoController;
    if (controller != null &&
        controller.value.isInitialized &&
        controller.value.isPlaying) {
      unawaited(controller.pause());
    }
    _readCoordinatorNotifier()?.releaseAudibleVideo(_token);
  }

  Future<void> _initializeAndPlay({
    required bool muted,
    required bool showControls,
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
      return;
    }

    final epoch = ++_initEpoch;
    _disposeControllers();
    setState(() {
      _loadState = _VideoLoadState.initializing;
      _errorMessage = null;
      _showChewieControls = showControls;
    });

    if (!muted || !widget.mode.isAutoplay) {
      _readCoordinatorNotifier()?.activateAudibleVideo(_token);
    }

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.networkUrl(uri);
      await controller.initialize();
      if (_disposed || !mounted || epoch != _initEpoch) {
        await controller.dispose();
        return;
      }

      await controller.setLooping(widget.mode.isLooping);
      await controller.setVolume(muted ? 0.0 : 1.0);

      if (_disposed || !mounted || epoch != _initEpoch) {
        await controller.dispose();
        return;
      }

      final videoSize = controller.value.size;
      if (videoSize.width > 0 && videoSize.height > 0) {
        _aspectRatio = controller.value.aspectRatio;
      }

      controller.addListener(_onVideoValueChanged);
      _videoController = controller;

      if (showControls) {
        _ensureChewieController(controller);
      }

      setState(() {
        _loadState = _VideoLoadState.ready;
      });

      final shouldPlayNow =
          !widget.mode.isAutoplay || _inViewport || showControls;
      if (shouldPlayNow) {
        await controller.play();
      } else {
        _pausedByViewport = true;
      }
    } catch (err) {
      if (controller != null && !identical(controller, _videoController)) {
        unawaited(controller.dispose());
      }
      if (_disposed || !mounted || epoch != _initEpoch) return;
      setState(() {
        _loadState = _VideoLoadState.error;
        _errorMessage = '视频加载失败，可重试或使用外部浏览器打开';
      });
    }
  }

  Widget _buildChewieControls(BuildContext context) {
    if (context.isAppleStyle) {
      return const AppleVideoControls();
    }
    return const MaterialExpressiveVideoControls();
  }

  ChewieController _ensureChewieController(VideoPlayerController controller) {
    final existing = _chewieController;
    if (existing != null) return existing;

    final ratio =
        controller.value.size.width > 0 && controller.value.size.height > 0
        ? controller.value.aspectRatio
        : (_aspectRatio ?? _defaultVideoAspectRatio);
    final colorScheme = Theme.of(context).colorScheme;
    final primary = colorScheme.primary;
    final progressColors = ChewieProgressColors(
      playedColor: primary,
      handleColor: primary,
      bufferedColor: Colors.white.withValues(alpha: 0.45),
      backgroundColor: Colors.white.withValues(alpha: 0.24),
    );
    final cupertinoProgressColors = ChewieProgressColors(
      playedColor: Colors.white,
      handleColor: Colors.white,
      bufferedColor: Colors.white.withValues(alpha: 0.45),
      backgroundColor: Colors.white.withValues(alpha: 0.22),
    );

    final chewie = ChewieController(
      videoPlayerController: controller,
      aspectRatio: ratio,
      autoPlay: false,
      looping: widget.mode.isLooping,
      showControls: true,
      showControlsOnInitialize: true,
      customControls: _buildChewieControls(context),
      materialProgressColors: progressColors,
      cupertinoProgressColors: cupertinoProgressColors,
      allowFullScreen: true,
      allowMuting: true,
      allowPlaybackSpeedChanging: true,
      allowedScreenSleep: false,
      optionsTranslation: OptionsTranslation(
        playbackSpeedButtonText: '倍速播放',
        subtitlesButtonText: '字幕',
        cancelButtonText: '取消',
      ),
      additionalOptions: (context) => [
        OptionItem(
          onTap: (optionContext) {
            Navigator.of(optionContext).pop();
            unawaited(_handleDownload());
          },
          iconData: AppIcons.download(context),
          title: '下载视频',
        ),
        OptionItem(
          onTap: (optionContext) {
            Navigator.of(optionContext).pop();
            unawaited(_handleOpenExternal());
          },
          iconData: AppIcons.openInNew(context),
          title: '使用外部浏览器打开',
        ),
      ],
      errorBuilder: (context, errorMessage) =>
          _buildErrorSurface(context, message: '视频播放失败'),
    );
    _chewieController = chewie;
    return chewie;
  }

  void _onVideoValueChanged() {
    if (_disposed || !mounted) return;
    final controller = _videoController;
    if (controller == null) return;
    final value = controller.value;

    if (value.hasError && _loadState != _VideoLoadState.error) {
      setState(() {
        _loadState = _VideoLoadState.error;
        _errorMessage = '视频播放出错，请重试或外部打开';
      });
      return;
    }

    if (value.isPlaying && (value.volume > 0 || !widget.mode.isAutoplay)) {
      _readCoordinatorNotifier()?.activateAudibleVideo(_token);
    }
  }

  void _scheduleHideLoopPauseButton() {
    _loopPauseHideTimer?.cancel();
    _loopPauseHideTimer = Timer(_loopPauseButtonAutoHideDelay, () {
      if (_disposed || !mounted) return;
      setState(() {
        _showLoopPauseButton = false;
      });
    });
  }

  void _handleLoopPauseButtonTap() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      unawaited(_initializeAndPlay(muted: true, showControls: false));
      return;
    }
    _loopPauseHideTimer?.cancel();
    if (controller.value.isPlaying) {
      _pausedByUser = true;
      _pausedByViewport = false;
      setState(() {
        _showLoopPauseButton = false;
      });
      unawaited(controller.pause());
    } else {
      _pausedByUser = false;
      _pausedByViewport = false;
      setState(() {
        _showLoopPauseButton = false;
      });
      if (_isAtEnd(controller.value)) {
        unawaited(
          controller.seekTo(Duration.zero).then((_) {
            if (!_disposed && mounted) {
              unawaited(controller.play());
            }
          }),
        );
      } else {
        unawaited(controller.play());
      }
    }
  }

  void _handleAutoplaySurfaceTap() {
    final controller = _videoController;
    if (widget.mode == NgaVideoPlayMode.autoplayLoop) {
      if (controller == null || !controller.value.isInitialized) {
        unawaited(_initializeAndPlay(muted: true, showControls: false));
        return;
      }
      if (!controller.value.isPlaying) {
        _handleLoopPauseButtonTap();
        return;
      }
      // 循环播放中点击画面：切换显示暂停按钮，2.5 秒无操作自动收起。
      if (_showLoopPauseButton) {
        _loopPauseHideTimer?.cancel();
        setState(() => _showLoopPauseButton = false);
      } else {
        setState(() => _showLoopPauseButton = true);
        _scheduleHideLoopPauseButton();
      }
      return;
    }

    if (controller == null || !controller.value.isInitialized) {
      unawaited(_initializeAndPlay(muted: true, showControls: true));
      return;
    }
    _ensureChewieController(controller);
    setState(() {
      _showChewieControls = true;
    });

    if (!controller.value.isPlaying) {
      if (_isAtEnd(controller.value)) {
        unawaited(
          controller.seekTo(Duration.zero).then((_) {
            if (!_disposed && mounted) {
              unawaited(controller.play());
            }
          }),
        );
      } else {
        unawaited(controller.play());
      }
    }
  }

  void _handleStandardPlayTap() {
    unawaited(_initializeAndPlay(muted: false, showControls: true));
  }

  Future<void> _handleDownload() async {
    try {
      final downloader =
          widget.onDownload ??
          (String url, {String? fileName}) => Data().resourceRepository
              .downloadAttachment(url, fileName: fileName);
      final message = await downloader(widget.url.trim(), fileName: _title);
      if (!mounted) return;
      if (message != null && message.trim().isNotEmpty) {
        AppToast.success(message);
      }
    } catch (err) {
      if (!mounted) return;
      AppToast.error(err);
    }
  }

  Future<void> _handleOpenExternal() async {
    final uri = Uri.tryParse(widget.url.trim());
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || (scheme != 'http' && scheme != 'https')) {
      AppToast.error('无法打开外部链接');
      return;
    }
    try {
      final opened = await (widget.onOpenExternal ?? openInExternalBrowser)(
        uri,
      );
      if (!opened) {
        AppToast.error('无法打开外部链接');
      }
    } catch (_) {
      AppToast.error('无法打开外部链接');
    }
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

    final radius = context.isAppleStyle ? 16.0 : 12.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxSize = resolveNgaVideoBoxSize(
            maxWidth: constraints.maxWidth,
            aspectRatio: _aspectRatio,
          );
          return Align(
            alignment: Alignment.centerLeft,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: SizedBox(
                width: boxSize.width,
                height: boxSize.height,
                child: _buildPlayerBody(context),
              ),
            ),
          );
        },
      ),
    );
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
              child: AppActivityIndicator(
                radius: 14,
                strokeWidth: 2.6,
                color: Colors.white,
              ),
            ),
            _buildTopRightMoreMenu(),
          ],
        );
      case _VideoLoadState.error:
        return _buildErrorSurface(context, message: _errorMessage ?? '视频加载失败');
      case _VideoLoadState.ready:
        final controller = _videoController;
        if (controller == null || !controller.value.isInitialized) {
          return _buildPosterPlaceholder(
            context,
            showPlayButton: true,
            onTap: _handleStandardPlayTap,
          );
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
              child: VideoPlayer(controller),
            ),
          ),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final isLoopPlayingPauseVisible =
                  widget.mode.isLooping &&
                  value.isInitialized &&
                  value.isPlaying &&
                  _showLoopPauseButton;
              final showLoopPlayHint =
                  widget.mode.isLooping &&
                  value.isInitialized &&
                  !value.isPlaying;
              final showReplayHint =
                  !widget.mode.isLooping &&
                  value.isInitialized &&
                  !value.isPlaying &&
                  _isAtEnd(value);
              if (!isLoopPlayingPauseVisible &&
                  !showLoopPlayHint &&
                  !showReplayHint) {
                return const SizedBox.shrink();
              }

              final colorScheme = Theme.of(context).colorScheme;
              final isPauseAction = isLoopPlayingPauseVisible;
              final IconData icon;
              final String tooltip;
              if (isPauseAction) {
                icon = isApple
                    ? CupertinoIcons.pause_fill
                    : Icons.pause_rounded;
                tooltip = '暂停循环播放';
              } else if (showLoopPlayHint) {
                icon = isApple
                    ? CupertinoIcons.play_fill
                    : Icons.play_arrow_rounded;
                tooltip = '继续循环播放';
              } else {
                icon = isApple
                    ? CupertinoIcons.arrow_counterclockwise
                    : Icons.replay_rounded;
                tooltip = '重播';
              }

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
                return Center(
                  child: MaterialExpressiveMorphButton(
                    key: buttonKey,
                    surfaceKey: widget.mode.isLooping
                        ? const Key('nga_video_loop_toggle_button_surface')
                        : null,
                    tooltip: tooltip,
                    size: 48,
                    borderRadius: isPauseAction ? 14 : 24,
                    backgroundColor: colorScheme.primaryContainer.withValues(
                      alpha: 0.92,
                    ),
                    foregroundColor: colorScheme.onPrimaryContainer,
                    boxShadow: shadows,
                    onTap: onButtonTap,
                    child: Icon(
                      icon,
                      color: colorScheme.onPrimaryContainer,
                      size: 24,
                    ),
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
    final badgeLabel = switch (widget.mode) {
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
                  child: Container(
                    width: isApple ? 54 : 56,
                    height: isApple ? 54 : 56,
                    decoration: BoxDecoration(
                      color: isApple
                          ? const Color(0x88242428)
                          : Theme.of(context).colorScheme.primaryContainer
                                .withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isApple
                            ? Colors.white.withValues(alpha: 0.72)
                            : Theme.of(context).colorScheme.onPrimaryContainer
                                  .withValues(alpha: 0.18),
                        width: isApple ? 1.2 : 1.5,
                      ),
                    ),
                    child: Icon(
                      isApple
                          ? CupertinoIcons.play_fill
                          : Icons.play_arrow_rounded,
                      color: isApple
                          ? Colors.white
                          : Theme.of(context).colorScheme.onPrimaryContainer,
                      size: isApple ? 26 : 32,
                    ),
                  ),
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
    final poster = _resolvedPosterUrl;
    if (poster == null || poster.isEmpty) {
      return ColoredBox(
        color: const Color(0xFF1E1E22),
        child: Center(
          child: Icon(
            AppIcons.video(context),
            size: 40,
            color: Colors.white.withValues(alpha: 0.25),
          ),
        ),
      );
    }
    return ColoredBox(
      color: const Color(0xFF1E1E22),
      child: CachedNetworkImage(
        imageUrl: poster,
        fit: BoxFit.contain,
        fadeInDuration: const Duration(milliseconds: 120),
        placeholder: (_, _) => const SizedBox.expand(),
        errorWidget: (_, _, _) => Center(
          child: Icon(
            AppIcons.video(context),
            size: 40,
            color: Colors.white.withValues(alpha: 0.25),
          ),
        ),
      ),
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
          onDownload: widget.onDownload,
          onOpenExternal: widget.onOpenExternal,
          iconColor: Colors.white,
          iconSize: 18,
          buttonSize: 32,
        ),
      ),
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
                      onPressed: () => unawaited(
                        _initializeAndPlay(
                          muted: _isAutoplayMode,
                          showControls: !_isAutoplayMode,
                        ),
                      ),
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
    final isApple = context.isAppleStyle;
    final hasPoster =
        _resolvedPosterUrl != null && _resolvedPosterUrl!.isNotEmpty;
    if (hasPoster) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final boxSize = resolveNgaVideoBoxSize(
              maxWidth: constraints.maxWidth,
              aspectRatio: _aspectRatio,
            );
            return Align(
              alignment: Alignment.centerLeft,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(isApple ? 16 : 12),
                child: SizedBox(
                  width: boxSize.width,
                  height: boxSize.height,
                  child: _buildPosterPlaceholder(
                    context,
                    showPlayButton: true,
                    onTap: () => unawaited(_handleOpenExternal()),
                    bottomHint: '$_title · 点击使用外部播放器打开',
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (isApple) {
      final highContrast = MediaQuery.highContrastOf(context);
      final primaryLabel = isDark ? Colors.white : const Color(0xFF1C1C1E);
      final secondaryLabel = isDark
          ? Colors.white.withValues(alpha: 0.56)
          : const Color(0xFF3C3C43).withValues(alpha: 0.62);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _AppleFallbackCard(
            key: const Key('nga_video_linux_fallback_card'),
            title: _title,
            subtitle: '点击使用外部浏览器打开视频',
            url: widget.url.trim(),
            isDark: isDark,
            highContrast: highContrast,
            primaryLabel: primaryLabel,
            secondaryLabel: secondaryLabel,
            accentColor: colorScheme.primary,
            outlineColor: colorScheme.outline,
            onTap: () => unawaited(_handleOpenExternal()),
            onDownload: widget.onDownload,
            onOpenExternal: widget.onOpenExternal,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colorScheme.outlineVariant, width: 1),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('nga_video_linux_fallback_card'),
              borderRadius: BorderRadius.circular(14),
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
    required this.subtitle,
    required this.url,
    required this.isDark,
    required this.highContrast,
    required this.primaryLabel,
    required this.secondaryLabel,
    required this.accentColor,
    required this.outlineColor,
    required this.onTap,
    required this.onDownload,
    required this.onOpenExternal,
  });

  final String title;
  final String subtitle;
  final String url;
  final bool isDark;
  final bool highContrast;
  final Color primaryLabel;
  final Color secondaryLabel;
  final Color accentColor;
  final Color outlineColor;
  final VoidCallback onTap;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  State<_AppleFallbackCard> createState() => _AppleFallbackCardState();
}

class _AppleFallbackCardState extends State<_AppleFallbackCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final surfaceColor = widget.isDark
        ? (_pressed ? const Color(0xFF2E2E32) : const Color(0xFF242426))
        : (_pressed ? const Color(0xFFE5E5EA) : const Color(0xFFF2F2F7));
    final borderColor = widget.highContrast
        ? widget.outlineColor
        : widget.isDark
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
            width: widget.highContrast ? 1.0 : 0.5,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(
                  alpha: widget.isDark ? 0.22 : 0.13,
                ),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.accentColor.withValues(
                    alpha: widget.isDark ? 0.24 : 0.16,
                  ),
                  width: 0.5,
                ),
              ),
              child: SizedBox.square(
                dimension: 38,
                child: Icon(
                  CupertinoIcons.play_rectangle_fill,
                  size: 19,
                  color: widget.accentColor,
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
                      color: widget.primaryLabel,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      letterSpacing: -0.1,
                      color: widget.secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: (widget.isDark ? Colors.white : Colors.black).withValues(
                  alpha: widget.isDark ? 0.10 : 0.055,
                ),
                shape: BoxShape.circle,
              ),
              child: AttachmentMoreMenuButton(
                url: widget.url,
                fileName: widget.title,
                onDownload: widget.onDownload,
                onOpenExternal: widget.onOpenExternal,
                iconColor: widget.secondaryLabel,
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
