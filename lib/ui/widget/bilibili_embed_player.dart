import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/media/video_pip_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/route_observer.dart';

/// 外链播放器只应停留在播放页：电脑版是 player.bilibili.com，手机版会跳到
/// www.bilibili.com/blackboard/webplayer/。其余跳转（B 站首页、唤起 App 等）
/// 一律拦截，由用户点「在 B 站打开」。
bool isBilibiliEmbedUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.isScheme('https')) return false;
  return switch (uri.host) {
    'player.bilibili.com' => uri.path == '/player.html',
    'www.bilibili.com' => uri.path.startsWith('/blackboard/webplayer/'),
    _ => false,
  };
}

/// B 站官方外链播放器（WebView），内置播放器取不到地址时的兜底。
class BilibiliEmbedPlayer extends StatefulWidget {
  const BilibiliEmbedPlayer({
    super.key,
    required this.video,
    required this.repository,
    required this.aspectRatio,
    required this.onRetry,
  });

  final BilibiliVideoRef video;
  final BilibiliRepository repository;
  final double aspectRatio;

  /// 加载失败后点「重试」，回到内置播放器重新来过。
  final VoidCallback onRetry;

  @override
  State<BilibiliEmbedPlayer> createState() => _BilibiliEmbedPlayerState();
}

class _BilibiliEmbedPlayerState extends State<BilibiliEmbedPlayer>
    with WidgetsBindingObserver, RouteAwareSubscription<BilibiliEmbedPlayer> {
  static int _instanceCounter = 0;
  static const _pauseScript =
      "document.querySelectorAll('video').forEach(function(v){v.pause()});";

  /// 网页里的播放器开始播放时通知应用，用来暂停其他正在出声的音视频。
  static const _watchPlayScript =
      "document.addEventListener('play',function(){"
      "FngaEmbed.postMessage('play')},true);";

  final String _token = 'bilibili_embed_${++_instanceCounter}';
  WebViewController? _controller;
  bool _failed = false;
  bool _pageLoaded = false;
  bool _fullScreen = false;
  ScrollPosition? _scrollPosition;
  InlineVideoPlaybackNotifier? _coordinator;
  ProviderSubscription<InlineVideoPlaybackState>? _coordinatorSub;

  /// Windows 的 WebView 插件只能开独立窗口，不能嵌在楼层里。
  static bool get _isSupported =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (!identical(position, _scrollPosition)) {
      _scrollPosition?.isScrollingNotifier.removeListener(
        _onScrollStateChanged,
      );
      _scrollPosition = position;
      position?.isScrollingNotifier.addListener(_onScrollStateChanged);
    }
    if (_coordinatorSub != null) return;
    final container = maybeProviderContainerOf(context);
    if (container == null) return;
    _coordinator = container.read(inlineVideoPlaybackProvider.notifier);
    _coordinatorSub = container.listen(inlineVideoPlaybackProvider, (
      previous,
      next,
    ) {
      final active = next.activeAudibleToken;
      if (previous?.pauseAllEpoch != next.pauseAllEpoch ||
          (active != null && active != _token)) {
        _pause();
      }
    });
  }

  @override
  void didPushNext() {
    // Android 网页全屏也是压入新页面，此时不能暂停。
    if (!_fullScreen) _pause();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isBackgroundAppLifecycleState(state)) _pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollPosition?.isScrollingNotifier.removeListener(_onScrollStateChanged);
    _coordinatorSub?.close();
    final coordinator = _coordinator;
    scheduleMicrotask(() => coordinator?.releaseAudibleVideo(_token));
    // WebView 要等控制器被回收才销毁，先换成空白页，避免移出屏幕后继续出声。
    final controller = _controller;
    if (controller != null) {
      unawaited(
        controller
            .setNavigationDelegate(NavigationDelegate())
            .then((_) => controller.loadHtmlString(''))
            .catchError((_) {}),
      );
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!_isSupported) {
      _failed = true;
      return;
    }
    try {
      final target = await widget.repository.resolveRef(widget.video);
      final uri = target.embedUri;
      if (!mounted) return;
      if (uri == null) return _fail();

      final controller = WebViewController.fromPlatformCreationParams(
        defaultTargetPlatform == TargetPlatform.android
            ? const PlatformWebViewControllerCreationParams()
            : WebKitWebViewControllerCreationParams(
                allowsInlineMediaPlayback: true,
                mediaTypesRequiringUserAction: const {},
              ),
      );
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        await platform.setMediaPlaybackRequiresUserGesture(false);
        await platform.setCustomWidgetCallbacks(
          onShowCustomWidget: _enterFullScreen,
          onHideCustomWidget: _exitFullScreen,
        );
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      // macOS 的 WebView 不支持设置背景色，调用会抛异常。
      if (defaultTargetPlatform != TargetPlatform.macOS) {
        await controller.setBackgroundColor(Colors.black);
      }
      await controller.addJavaScriptChannel(
        'FngaEmbed',
        onMessageReceived: (_) {
          if (mounted) _coordinator?.activateAudibleVideo(_token);
        },
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) =>
              !request.isMainFrame || isBilibiliEmbedUrl(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) {
            _pageLoaded = true;
            if (mounted) unawaited(_run(controller, _watchPlayScript));
          },
          onWebResourceError: (error) {
            // 电脑版页面跳到手机版时，前一次加载会报告「已取消」；播放中拦截
            // 跳转也会报错，但不影响已经打开的页面。
            if (error.isForMainFrame == true &&
                !_pageLoaded &&
                error.errorCode != _navigationCancelled) {
              _fail();
            }
          },
        ),
      );
      if (!mounted) return;
      _coordinator?.activateAudibleVideo(_token);
      await controller.loadRequest(uri);
      if (mounted) setState(() => _controller = controller);
    } catch (_) {
      _fail();
    }
  }

  /// `NSURLErrorCancelled`。
  static const _navigationCancelled = -999;

  void _fail() {
    if (mounted) setState(() => _failed = true);
  }

  void _pause() {
    final controller = _controller;
    if (controller != null) unawaited(_run(controller, _pauseScript));
  }

  static Future<void> _run(WebViewController controller, String script) async {
    try {
      await controller.runJavaScript(script);
    } catch (_) {
      // 页面正在跳转时执行会失败，此时也没有正在播放的内容。
    }
  }

  /// 滚动停下时如果已经完全离开屏幕就暂停；列表会保留屏幕外一小段的楼层。
  void _onScrollStateChanged() {
    final position = _scrollPosition;
    if (!mounted || position == null || position.isScrollingNotifier.value) {
      return;
    }
    final box = context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.hasSize ||
        !viewport.hasSize) {
      return;
    }
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final visible = viewport.localToGlobal(Offset.zero) & viewport.size;
    if (!rect.overlaps(visible)) _pause();
  }

  void _enterFullScreen(Widget view, OnHideCustomWidgetCallback onHidden) {
    if (!mounted || _fullScreen) return;
    _fullScreen = true;
    unawaited(
      Navigator.of(context, rootNavigator: true)
          .push<void>(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => ColoredBox(color: Colors.black, child: view),
            ),
          )
          .whenComplete(() {
            // 用返回手势离开时，网页还不知道已经退出全屏。
            if (_fullScreen) {
              _fullScreen = false;
              onHidden();
            }
          }),
    );
  }

  void _exitFullScreen() {
    if (!_fullScreen) return;
    _fullScreen = false;
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(context.isAppleStyle ? 16 : 12),
        child: NgaVideoBox(
          aspectRatio: widget.aspectRatio,
          child: ColoredBox(
            color: Colors.black,
            child: _failed
                ? _buildError()
                : controller == null
                ? const Center(
                    child: AppActivityIndicator(
                      radius: 14,
                      color: Colors.white,
                    ),
                  )
                : WebViewWidget(controller: controller),
          ),
        ),
      ),
    );
  }

  Widget _buildError() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          '视频加载失败，可在 B 站打开',
          style: TextStyle(color: Colors.white, fontSize: 13),
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(onPressed: widget.onRetry, child: const Text('重试')),
      ],
    ),
  );
}
