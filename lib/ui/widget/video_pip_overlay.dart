import 'dart:async';
import 'dart:math' as math;

import 'package:chewie/chewie.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:flutter_nga/providers/media/video_pip_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/nga_video_controller.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';

/// 挂载在 `MyApp` 根部的视频小窗与系统画中画宿主组件：
/// 1. 应用在前台时渲染可拖拽贴边吸附的应用内浮窗（`_InAppFloatingVideoWindow`）；
/// 2. Android 退后台进入 Activity 级系统 PiP 时，在最顶层无缝切换为无控件纯视频画面；
/// 3. 原楼层已卸载或不可见时点「展开」或系统 PiP 点「还原」，经根 `Navigator` 推出独立全屏续播页。
class VideoPipRootHost extends ConsumerStatefulWidget {
  const VideoPipRootHost({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<VideoPipRootHost> createState() => _VideoPipRootHostState();
}

class _VideoPipRootHostState extends ConsumerState<VideoPipRootHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(videoPipProvider.notifier).handleAppLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<VideoPipSession?>(
      videoPipProvider.select((s) => s.pendingDetachedRestore),
      (previous, next) {
        if (next == null || identical(previous, next)) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final session = ref
              .read(videoPipProvider.notifier)
              .consumePendingDetachedRestore();
          if (session == null || session.controller.isDisposed) return;
          final navigator = widget.navigatorKey.currentState;
          if (navigator == null || !navigator.mounted) {
            unawaited(session.controller.dispose());
            return;
          }
          unawaited(
            navigator.push<void>(
              MaterialPageRoute<void>(
                builder: (_) => _DetachedPipRestorePage(session: session),
              ),
            ),
          );
        });
      },
    );

    final overlay = ref.watch(
      videoPipProvider.select(
        (s) => (
          showInAppFloating: s.showInAppFloatingWindow,
          androidOverlay: s.isAndroidOverlayActive,
          session: s.session,
        ),
      ),
    );
    final session = overlay.session;
    final hasReadySession =
        session != null &&
        !session.controller.isDisposed &&
        session.controller.value.isInitialized;
    final showAndroidOverlay =
        usesAndroidFullscreenPipOverlay() &&
        overlay.androidOverlay &&
        hasReadySession;
    final showInAppFloating =
        !showAndroidOverlay && overlay.showInAppFloating && hasReadySession;

    final ratio = hasReadySession
        ? resolveVideoAspectRatio(
            session.controller.value,
            fallback: session.aspectRatio,
          )
        : (16 / 9);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showInAppFloating)
          _InAppFloatingVideoWindow(
            key: const Key('in_app_floating_video_window'),
            session: session,
            aspectRatio: ratio,
          ),
        if (showAndroidOverlay)
          Positioned.fill(
            key: const Key('android_video_pip_fullscreen_overlay'),
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: AspectRatio(
                  aspectRatio: ratio,
                  child: DarkMediaDimmer(
                    child: VideoPlayer(session.controller),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 应用内可拖拽、贴边吸附的悬浮视频小窗（挂载在 `MaterialApp.builder` 顶层，不依赖 `Navigator` 的 `Overlay`）。
class _InAppFloatingVideoWindow extends ConsumerStatefulWidget {
  const _InAppFloatingVideoWindow({
    super.key,
    required this.session,
    required this.aspectRatio,
  });

  final VideoPipSession session;
  final double aspectRatio;

  @override
  ConsumerState<_InAppFloatingVideoWindow> createState() =>
      _InAppFloatingVideoWindowState();
}

/// 浮窗正在进行的位移动画。
enum _FloatingFlight { none, enter, exit }

class _InAppFloatingVideoWindowState
    extends ConsumerState<_InAppFloatingVideoWindow>
    with SingleTickerProviderStateMixin {
  static const Duration _flightDuration = Duration(milliseconds: 320);
  static const Duration _closeDuration = Duration(milliseconds: 160);
  static const double _edgeMargin = 12.0;
  static const double _defaultBottomOffset = 72.0;
  static const Duration _controlsHideDelay = Duration(seconds: 3);

  Offset? _position;
  bool _isDragging = false;
  bool _controlsVisible = true;
  bool _lastIsPlaying = false;
  bool _lastIsEnded = false;
  Timer? _hideTimer;

  late final VideoPipNotifier _notifier;
  late final AnimationController _flight;
  _FloatingFlight _flightKind = _FloatingFlight.none;

  /// 起飞时的位置。
  Rect? _flightFrom;

  /// 还原时原楼层视频的位置，页面滚动时跟着更新。
  Rect? _flightTo;
  Rect _lastRect = Rect.zero;
  bool _closing = false;

  NgaVideoController get _controller => widget.session.controller;

  @override
  void initState() {
    super.initState();
    _flight = AnimationController(vsync: this, duration: _flightDuration)
      ..addListener(_onFlightTick)
      ..addStatusListener(_onFlightStatusChanged);
    _notifier = ref.read(videoPipProvider.notifier)
      ..attachReturnAnimation(_startReturn);
    _syncCachedPlaybackFlags();
    _controller.addListener(_onVideoChanged);
    _restartHideTimerIfPlaying();
    _startEntry();
  }

  @override
  void didUpdateWidget(covariant _InAppFloatingVideoWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.ownerToken != widget.session.ownerToken) {
      _closing = false;
      _startEntry();
    }
    if (!identical(oldWidget.session.controller, _controller)) {
      oldWidget.session.controller.removeListener(_onVideoChanged);
      _syncCachedPlaybackFlags();
      _controller.addListener(_onVideoChanged);
      _controlsVisible = true;
      _restartHideTimerIfPlaying();
    }
  }

  void _syncCachedPlaybackFlags() {
    final val = _controller.value;
    _lastIsPlaying = val.isPlaying;
    _lastIsEnded = isVideoPositionAtEnd(val);
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _notifier.detachReturnAnimation(_startReturn);
    _flight.dispose();
    _controller.removeListener(_onVideoChanged);
    super.dispose();
  }

  void _startEntry() {
    _flight.stop();
    _flightKind = _FloatingFlight.none;
    final from = _notifier.consumeFloatingEntryRect();
    if (from == null || _isReducedMotion) return;
    _flightKind = _FloatingFlight.enter;
    _flightFrom = from;
    unawaited(_flight.forward(from: 0));
  }

  /// 飞回原楼层；拿不到原楼层位置或系统要求减少动画时返回 false，由调用方直接切换。
  bool _startReturn() {
    if (!mounted || _closing) return false;
    if (_flightKind == _FloatingFlight.exit) return true;
    final target = _notifier.activeOwnerRect;
    if (target == null || _isReducedMotion) return false;
    _hideTimer?.cancel();
    setState(() {
      _flightKind = _FloatingFlight.exit;
      _flightFrom = _lastRect;
      _flightTo = target;
      _isDragging = false;
    });
    unawaited(_flight.forward(from: 0));
    return true;
  }

  // initState 里也要用，不能依赖 MediaQuery。
  bool get _isReducedMotion {
    final features =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    return features.disableAnimations || features.reduceMotion;
  }

  void _onFlightTick() {
    if (_flightKind == _FloatingFlight.exit) {
      _flightTo = _notifier.activeOwnerRect ?? _flightTo;
    }
    setState(() {});
  }

  void _onFlightStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (_flightKind == _FloatingFlight.exit) {
      _notifier.completeReturnToInline(widget.session.ownerToken);
    } else {
      // 最后一帧仍要直接落到终点；提前结束会让 AnimatedPositioned 再补一段平移。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _flightKind == _FloatingFlight.enter &&
            _flight.isCompleted) {
          setState(() => _flightKind = _FloatingFlight.none);
        }
      });
    }
  }

  void _close() {
    if (_closing) return;
    if (_isReducedMotion || _controller.isDisposed) {
      unawaited(_notifier.closeInAppFloating());
      return;
    }
    _hideTimer?.cancel();
    // 先停止出声，再淡出。
    unawaited(_controller.pause());
    setState(() => _closing = true);
  }

  void _onVideoChanged() {
    if (!mounted || _closing) return;
    final val = _controller.value;
    final isPlaying = val.isPlaying;
    final isEnded = isVideoPositionAtEnd(val);
    final shouldRevealControls = !isPlaying && !_controlsVisible;
    final stateChanged = isPlaying != _lastIsPlaying || isEnded != _lastIsEnded;
    if (!shouldRevealControls && !stateChanged) return;
    _lastIsPlaying = isPlaying;
    _lastIsEnded = isEnded;
    if (shouldRevealControls) {
      _hideTimer?.cancel();
      setState(() => _controlsVisible = true);
      return;
    }
    setState(() {});
  }

  void _restartHideTimerIfPlaying() {
    _hideTimer?.cancel();
    if (!_controller.isDisposed && _controller.value.isPlaying) {
      _hideTimer = Timer(_controlsHideDelay, () {
        if (!mounted || _isDragging) return;
        if (!_controller.isDisposed && _controller.value.isPlaying) {
          setState(() => _controlsVisible = false);
        }
      });
    }
  }

  void _toggleControls() {
    final next = !_controlsVisible;
    setState(() => _controlsVisible = next);
    if (next) {
      _restartHideTimerIfPlaying();
    } else {
      _hideTimer?.cancel();
    }
  }

  Future<void> _togglePlayPause() async {
    if (_controller.isDisposed) return;
    final val = _controller.value;
    if (val.isPlaying) {
      _hideTimer?.cancel();
      await _controller.pause();
      if (mounted) setState(() => _controlsVisible = true);
      return;
    }
    // 直接调用 NgaVideoController.play()：已播完时自动在 Android 走 Exynos 重建、
    // 在 Darwin 走 seekTo(0) + play，避免先调 seekTo(0) 触发 autoPlay: false 导致重播失效。
    await _controller.play();
    if (mounted) {
      setState(() => _controlsVisible = true);
      _restartHideTimerIfPlaying();
    }
  }

  Size _computeCardSize(Size viewport) {
    final safeRatio = widget.aspectRatio.isFinite && widget.aspectRatio > 0
        ? widget.aspectRatio.clamp(0.5, 2.2)
        : (16 / 9);
    if (safeRatio >= 1.0) {
      final width = (viewport.width * 0.56).clamp(184.0, 260.0);
      final maxWidth = math.max(140.0, viewport.width - _edgeMargin * 2);
      final finalWidth = math.min(width, maxWidth);
      final height = math.max(104.0, finalWidth / safeRatio);
      return Size(finalWidth, height);
    }
    final height = (viewport.height * 0.30).clamp(190.0, 250.0);
    final maxHeight = math.max(140.0, viewport.height - _edgeMargin * 2);
    final finalHeight = math.min(height, maxHeight);
    final width = (finalHeight * safeRatio).clamp(118.0, 180.0);
    return Size(width, finalHeight);
  }

  (String label, IconData icon) _resolvePlayPauseAction({
    required bool isApple,
    required bool isPlaying,
    required bool isEnded,
  }) {
    if (isPlaying) {
      return ('暂停', isApple ? CupertinoIcons.pause_fill : Icons.pause_rounded);
    }
    if (isEnded) {
      return (
        '重播',
        isApple ? CupertinoIcons.arrow_counterclockwise : Icons.replay_rounded,
      );
    }
    return (
      '播放',
      isApple ? CupertinoIcons.play_fill : Icons.play_arrow_rounded,
    );
  }

  Widget _buildControlsOverlay({
    required bool isApple,
    required bool isPlaying,
    required bool isEnded,
  }) {
    final (actionLabel, actionIcon) = _resolvePlayPauseAction(
      isApple: isApple,
      isPlaying: isPlaying,
      isEnded: isEnded,
    );
    return IgnorePointer(
      ignoring: !_controlsVisible,
      child: AnimatedOpacity(
        opacity: _controlsVisible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 160),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x88000000), Color(0x22000000), Color(0x77000000)],
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                top: 6,
                left: 6,
                child: _FloatingCircleAction(
                  key: const Key('in_app_floating_video_close_button'),
                  label: '关闭小窗',
                  icon: isApple ? CupertinoIcons.xmark : Icons.close_rounded,
                  size: 28,
                  iconSize: 15,
                  onTap: _close,
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: _FloatingCircleAction(
                  key: const Key('in_app_floating_video_expand_button'),
                  label: '展开播放',
                  icon: isApple
                      ? CupertinoIcons.arrow_up_left_arrow_down_right
                      : Icons.open_in_full_rounded,
                  size: 28,
                  iconSize: 14,
                  onTap: _notifier.expandInAppFloating,
                ),
              ),
              Center(
                child: _FloatingCircleAction(
                  key: const Key('in_app_floating_video_play_pause_button'),
                  label: actionLabel,
                  icon: actionIcon,
                  size: 40,
                  iconSize: 22,
                  onTap: () => unawaited(_togglePlayPause()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final padding = MediaQuery.paddingOf(context);
    final colorScheme = Theme.of(context).colorScheme;
    final val = _controller.value;
    final isEnded = isVideoPositionAtEnd(val);

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final cardSize = _computeCardSize(viewport);
        final minX = padding.left + _edgeMargin;
        final maxX = math.max(
          minX,
          viewport.width - padding.right - _edgeMargin - cardSize.width,
        );
        final minY = padding.top + _edgeMargin;
        final maxY = math.max(
          minY,
          viewport.height - padding.bottom - _edgeMargin - cardSize.height,
        );

        final raw =
            _position ??
            Offset(maxX, (maxY - _defaultBottomOffset).clamp(minY, maxY));
        final clamped = Offset(
          raw.dx.clamp(minX, maxX),
          raw.dy.clamp(minY, maxY),
        );

        final docked = clamped & cardSize;
        final flying = _flightKind != _FloatingFlight.none;
        final progress = flying
            ? Curves.easeInOutCubic.transform(_flight.value)
            : 1.0;
        final rect = switch (_flightKind) {
          _FloatingFlight.none => docked,
          _FloatingFlight.enter => Rect.lerp(_flightFrom, docked, progress)!,
          _FloatingFlight.exit => Rect.lerp(_flightFrom, _flightTo, progress)!,
        };
        _lastRect = rect;
        // 离原楼层越近，浮窗自己的控件、边框和阴影越淡。
        final chrome = _flightKind == _FloatingFlight.exit
            ? 1 - progress
            : progress;

        final radius = BorderRadius.circular(isApple ? 14 : 16);

        return Stack(
          fit: StackFit.expand,
          children: [
            AnimatedPositioned(
              duration: _isDragging || flying
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: IgnorePointer(
                ignoring: _closing || _flightKind == _FloatingFlight.exit,
                child: AnimatedOpacity(
                  opacity: _closing ? 0 : 1,
                  duration: _closing ? _closeDuration : Duration.zero,
                  onEnd: () {
                    if (_closing) unawaited(_notifier.closeInAppFloating());
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    onPanStart: (_) {
                      _hideTimer?.cancel();
                      _flight.stop();
                      setState(() {
                        _flightKind = _FloatingFlight.none;
                        _isDragging = true;
                        _position = clamped;
                      });
                    },
                    onPanUpdate: (details) {
                      final base = _position ?? clamped;
                      final next = Offset(
                        (base.dx + details.delta.dx).clamp(minX, maxX),
                        (base.dy + details.delta.dy).clamp(minY, maxY),
                      );
                      setState(() => _position = next);
                    },
                    onPanEnd: (_) {
                      final current = _position ?? clamped;
                      final midX = (minX + maxX) * 0.5;
                      final snappedX = current.dx <= midX ? minX : maxX;
                      setState(() {
                        _isDragging = false;
                        _position = Offset(
                          snappedX,
                          current.dy.clamp(minY, maxY),
                        );
                      });
                      _restartHideTimerIfPlaying();
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: radius,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18 * chrome),
                          width: 0.8,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: 0.42 * chrome,
                            ),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: radius,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Center(
                              child: AspectRatio(
                                aspectRatio: widget.aspectRatio,
                                child: DarkMediaDimmer(
                                  child: VideoPlayer(_controller),
                                ),
                              ),
                            ),
                            // 悬浮控制层：点击视频切换显隐，播放 3 秒后自动隐藏。
                            Opacity(
                              opacity: chrome,
                              child: _buildControlsOverlay(
                                isApple: isApple,
                                isPlaying: val.isPlaying,
                                isEnded: isEnded,
                              ),
                            ),
                            // 底部常驻细进度条：局部监听控制器进度，避免每帧触发整张浮窗重建。
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 2.5,
                              child: Opacity(
                                opacity: chrome,
                                child: ValueListenableBuilder<VideoPlayerValue>(
                                  valueListenable: _controller,
                                  builder: (context, value, _) {
                                    final durationMs =
                                        value.duration.inMilliseconds;
                                    final progress = durationMs > 0
                                        ? (value.position.inMilliseconds /
                                                  durationMs)
                                              .clamp(0.0, 1.0)
                                        : 0.0;
                                    return ColoredBox(
                                      color: Colors.white.withValues(
                                        alpha: 0.22,
                                      ),
                                      child: FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: progress,
                                        child: ColoredBox(
                                          color: isApple
                                              ? Colors.white
                                              : colorScheme.primary,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FloatingCircleAction extends StatelessWidget {
  const _FloatingCircleAction({
    super.key,
    required this.label,
    required this.icon,
    required this.size,
    required this.iconSize,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(
            color: Color(0x8A141418),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: Colors.white, size: iconSize),
        ),
      ),
    );
  }
}

/// iOS / macOS 在原视频楼层已销毁后，从系统画中画点击「还原」推出的独立全屏续播页。
class _DetachedPipRestorePage extends ConsumerStatefulWidget {
  const _DetachedPipRestorePage({required this.session});

  final VideoPipSession session;

  @override
  ConsumerState<_DetachedPipRestorePage> createState() =>
      _DetachedPipRestorePageState();
}

class _DetachedPipRestorePageState
    extends ConsumerState<_DetachedPipRestorePage>
    with WidgetsBindingObserver {
  static int _restoreTokenSeq = 0;

  final GlobalKey _videoAreaKey = GlobalKey();
  late final String _restoreToken;
  late NgaVideoController _controller;
  VideoPipNotifier? _pipNotifier;
  ChewieController? _chewieController;
  bool? _lastIsApple;
  bool _reloadingAndroid = false;
  int _reloadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _restoreToken = 'nga_pip_restore_${++_restoreTokenSeq}';
    _controller = widget.session.controller;
    _bindAndroidReload(_controller);
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncAutoEnterCandidate();
    });
  }

  void _bindAndroidReload(NgaVideoController target) {
    target.onAndroidReload = ({initialPosition, required autoPlay}) =>
        _reloadOnAndroid(
          target,
          initialPosition: initialPosition,
          autoPlay: autoPlay,
        );
  }

  Future<void> _reloadOnAndroid(
    NgaVideoController source, {
    Duration? initialPosition,
    required bool autoPlay,
  }) async {
    if (!mounted || _reloadingAndroid || !identical(_controller, source)) {
      return;
    }
    final uri = Uri.tryParse(widget.session.url);
    if (uri == null) return;
    _reloadingAndroid = true;
    final reloadGeneration = ++_reloadGeneration;
    final initialPauseEpoch = source.pauseEpoch;
    try {
      final fresh = await createReloadedAndroidVideoController(
        videoUri: uri,
        source: source,
        initialPosition: initialPosition,
        bindReload: (next) =>
            ({initialPosition, required autoPlay}) => _reloadOnAndroid(
              next,
              initialPosition: initialPosition,
              autoPlay: autoPlay,
            ),
        isStillValid: () =>
            mounted &&
            reloadGeneration == _reloadGeneration &&
            identical(_controller, source),
      );
      if (fresh == null || !mounted) return;

      final pausedDuringReload = source.pauseEpoch != initialPauseEpoch;
      source.removeListener(_onControllerChanged);
      final oldChewie = _chewieController;
      _controller = fresh;
      fresh.addListener(_onControllerChanged);
      _chewieController = _buildChewieController(
        isApple: _lastIsApple ?? context.isAppleStyle,
      );
      setState(() {});
      oldChewie?.dispose();
      unawaited(source.dispose());

      if (autoPlay && !pausedDuringReload) {
        await fresh.play();
      }
      _syncAutoEnterCandidate();
    } finally {
      _reloadingAndroid = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause =
        _pipNotifier?.shouldPauseOnAppLifecycle(_restoreToken, state) ??
        isBackgroundAppLifecycleState(state);
    if (shouldPause &&
        !_controller.isDisposed &&
        (_controller.wantsPlay || _controller.value.isPlaying)) {
      unawaited(_controller.pause());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pipNotifier = ref.read(videoPipProvider.notifier);
    final isApple = context.isAppleStyle;
    if (_lastIsApple != isApple) {
      _lastIsApple = isApple;
      _chewieController?.dispose();
      _chewieController = _buildChewieController(isApple: isApple);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    final pipNotifier = _pipNotifier;
    pipNotifier?.clearAutoEnterCandidate(_restoreToken);
    final transferredToPip =
        pipNotifier?.detachOwner(_restoreToken, controller: _controller) ==
        true;
    _chewieController?.dispose();
    _chewieController = null;
    if (!transferredToPip && !_controller.isDisposed) {
      unawaited(_controller.pause());
      unawaited(_controller.dispose());
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncAutoEnterCandidate();
  }

  VideoPipCandidate _buildCandidate() => VideoPipCandidate(
    ownerToken: _restoreToken,
    url: widget.session.url,
    title: widget.session.title,
    controller: _controller,
    aspectRatio: resolveVideoAspectRatio(
      _controller.value,
      fallback: widget.session.aspectRatio,
    ),
    onDownload: widget.session.onDownload,
    onOpenExternal: widget.session.onOpenExternal,
    resolveOwnerRect: () => globalRectOf(_videoAreaKey),
  );

  void _syncAutoEnterCandidate() {
    if (_controller.isDisposed || !_controller.value.isInitialized) return;
    final pipNotifier = ref.read(videoPipProvider.notifier);
    if (_controller.wantsPlay || _controller.value.isPlaying) {
      pipNotifier.syncAutoEnterCandidate(_buildCandidate());
    } else {
      pipNotifier.clearAutoEnterCandidate(_restoreToken);
    }
  }

  Future<void> _handleReenterFloating() async {
    if (_controller.isDisposed || !_controller.value.isInitialized) return;
    // 交接控制器所有权前立即作废进行中的 Android EOS 重建，避免完成后错换已移交控制器。
    ++_reloadGeneration;
    final entered = await ref
        .read(videoPipProvider.notifier)
        .enterInAppFloating(_buildCandidate());
    if (entered && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  ChewieController _buildChewieController({required bool isApple}) {
    final ratio = resolveVideoAspectRatio(
      _controller.value,
      fallback: widget.session.aspectRatio,
    );
    return buildNgaChewieController(
      controller: _controller,
      aspectRatio: ratio,
      isApple: isApple,
      looping: _controller.value.isLooping,
      allowFullScreen: false,
      onEnterPip: _handleReenterFloating,
      // B 站视频的地址是网页，下载不到视频文件。
      onDownload: BilibiliVideoRef.tryParse(widget.session.url) != null
          ? null
          : () => downloadAttachmentWithToast(
              url: widget.session.url,
              fileName: widget.session.title,
              onDownload: widget.session.onDownload,
              isMounted: () => mounted,
            ),
      onOpenExternal: () => openExternalAttachmentUrl(
        url: widget.session.url,
        onOpenExternal: widget.session.onOpenExternal,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chewie = _chewieController;
    final isApple = context.isAppleStyle;
    return Scaffold(
      key: const Key('detached_video_pip_restore_page'),
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('detached_pip_restore_close_button'),
                    tooltip: '关闭',
                    color: Colors.white,
                    icon: Icon(
                      isApple ? CupertinoIcons.xmark : Icons.close_rounded,
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      widget.session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              key: _videoAreaKey,
              child: chewie != null
                  ? Center(
                      child: Chewie(key: ObjectKey(chewie), controller: chewie),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
