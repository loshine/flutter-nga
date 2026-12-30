import 'dart:async';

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

/// 挂载在 `MyApp` 根部的系统级画中画宿主组件：
/// 1. Android 进入 Activity 级 PiP 时，在最顶层渲染无控件纯视频画面（复用同一 `Texture` 零闪烁）；
/// 2. iOS / macOS 在原楼层已卸载时点击小窗「还原」，经根 `Navigator` 推出独立全屏续播页。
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

class _VideoPipRootHostState extends ConsumerState<VideoPipRootHost> {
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

    if (!usesAndroidFullscreenPipOverlay()) {
      return widget.child;
    }

    final overlay = ref.watch(
      videoPipProvider.select(
        (s) => (active: s.isAndroidOverlayActive, session: s.session),
      ),
    );
    final session = overlay.session;
    final showAndroidOverlay =
        overlay.active &&
        session != null &&
        !session.controller.isDisposed &&
        session.controller.value.isInitialized;

    final ratio = showAndroidOverlay
        ? (session.controller.value.size.width > 0 &&
                  session.controller.value.size.height > 0
              ? session.controller.value.aspectRatio
              : (session.aspectRatio.isFinite && session.aspectRatio > 0
                    ? session.aspectRatio
                    : 16 / 9))
        : (16 / 9);

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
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

  late final String _restoreToken;
  late final NgaVideoController _controller;
  VideoPipNotifier? _pipNotifier;
  ChewieController? _chewieController;
  bool? _lastIsApple;

  @override
  void initState() {
    super.initState();
    _restoreToken = 'nga_pip_restore_${++_restoreTokenSeq}';
    _controller = widget.session.controller;
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncAutoEnterCandidate();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause =
        _pipNotifier?.shouldPauseOnAppLifecycle(_restoreToken, state) ??
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden);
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
    final transferredToPip = pipNotifier?.detachOwner(_restoreToken) == true;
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
    aspectRatio:
        _controller.value.size.width > 0 && _controller.value.size.height > 0
        ? _controller.value.aspectRatio
        : widget.session.aspectRatio,
    onDownload: widget.session.onDownload,
    onOpenExternal: widget.session.onOpenExternal,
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

  Future<void> _handleReenterPip() async {
    if (_controller.isDisposed || !_controller.value.isInitialized) return;
    final entered = await ref
        .read(videoPipProvider.notifier)
        .enterPip(_buildCandidate());
    if (entered && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  ChewieController _buildChewieController({required bool isApple}) {
    final ratio =
        _controller.value.size.width > 0 && _controller.value.size.height > 0
        ? _controller.value.aspectRatio
        : widget.session.aspectRatio;
    final supportsPip = ref.read(videoPipProvider).isSupported;
    return buildNgaChewieController(
      controller: _controller,
      aspectRatio: ratio,
      isApple: isApple,
      looping: _controller.value.isLooping,
      allowFullScreen: false,
      onEnterPip: supportsPip ? _handleReenterPip : null,
      onDownload: () => downloadAttachmentWithToast(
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
