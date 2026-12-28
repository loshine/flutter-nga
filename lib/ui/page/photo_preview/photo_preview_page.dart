import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

/// 图片预览页，[urls] 多于一张时可左右翻看，每页占满屏幕。
class PhotoPreviewPage extends HookConsumerWidget {
  const PhotoPreviewPage({
    super.key,
    required this.urls,
    this.initialIndex = 0,
    @visibleForTesting this.imageProviderBuilder,
  });

  /// 要显示的图片，至少一张，从 [initialIndex] 开始。
  final List<String> urls;
  final int initialIndex;

  /// 仅用于测试注入本地图片，避免发起真实网络请求。
  final ImageProvider Function(String url)? imageProviderBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showChrome = useValueNotifier(true);
    final saving = useValueNotifier(false);
    final photos = useMemoized(
      () => [for (final url in urls) picture_utils.getOriginalUrl(url.trim())],
      [urls],
    );
    final isGallery = photos.length > 1;
    final startIndex = initialIndex.clamp(0, photos.length - 1);
    final index = useState(startIndex);
    final pageController = usePageController(initialPage: startIndex);
    final currentUrl = photos[index.value];
    final hasUrl = currentUrl.isNotEmpty;
    // 图片放大或双指操作期间锁定翻页，拖动只作用于图片。
    final zoomed = useValueNotifier(false);
    final pinching = useValueNotifier(false);
    final pointerCount = useRef(0);

    final mediaPadding = MediaQuery.paddingOf(context);
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final leftInset = mediaPadding.left + context.macTitlebarInset;
    final barHeight = isMacDesktop ? 52.0 : kToolbarHeight;

    void toggleChrome() => showChrome.value = !showChrome.value;

    Future<void> saveImage() async {
      if (!hasUrl || saving.value) return;
      saving.value = true;
      try {
        final message = await ref
            .read(resourceRepositoryProvider)
            .saveImageToGallery(currentUrl);
        if (message != null) AppToast.success(message);
      } catch (e) {
        AppToast.error(e);
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    void turnPage(int delta) {
      final target = index.value + delta;
      if (target < 0 || target >= photos.length) return;
      final duration = Motion.resolveDuration(context, Motion.durationMedium2);
      if (duration == Duration.zero) {
        pageController.jumpToPage(target);
      } else {
        pageController.animateToPage(
          target,
          duration: duration,
          curve: Motion.emphasized,
        );
      }
    }

    void trackPointers(int delta) {
      pointerCount.value = math.max(0, pointerCount.value + delta);
      if (pointerCount.value < 2) {
        // 等手指全部抬起再解锁，避免松开一指后剩下的一指误翻页。
        if (pointerCount.value == 0) pinching.value = false;
        return;
      }
      // 已经翻到一半时不锁定，否则页面会停在两张图片之间。
      final page = pageController.page ?? 0;
      if ((page - page.round()).abs() < 0.001) pinching.value = true;
    }

    final materialActionStyle = isApple
        ? null
        : IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: 0.45),
            foregroundColor: Colors.white,
          );

    final toolbarContent = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          leftInset + (isApple ? 0 : 4),
          mediaPadding.top,
          mediaPadding.right,
          0,
        ),
        child: SizedBox(
          height: barHeight,
          child: Row(
            children: [
              IconButton(
                style: materialActionStyle,
                icon: Icon(
                  AppIcons.back(context),
                  color: Colors.white,
                  size: isMacDesktop ? 18 : 22,
                ),
                tooltip: '返回',
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              if (!isApple) const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isGallery ? '${index.value + 1} / ${photos.length}' : '查看图片',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: isApple
                      ? const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        )
                      : Theme.of(context).textTheme.titleLargeEmphasizedOrMedium
                            ?.copyWith(color: Colors.white),
                ),
              ),
              if (hasUrl)
                ValueListenableBuilder<bool>(
                  valueListenable: saving,
                  builder: (context, isSaving, _) => IconButton(
                    style: materialActionStyle,
                    icon: isSaving
                        ? const AppActivityIndicator(
                            radius: 9,
                            strokeWidth: 2,
                            color: Colors.white,
                          )
                        : Icon(AppIcons.download(context), color: Colors.white),
                    onPressed: isSaving ? null : saveImage,
                    tooltip: '保存图片',
                  ),
                ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        if (isGallery) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              turnPage(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              turnPage(1),
        },
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: isApple ? null : false,
          ),
          child: Scaffold(
            backgroundColor: Colors.black,
            extendBodyBehindAppBar: true,
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: toggleChrome,
                  child: Listener(
                    onPointerDown: (_) => trackPointers(1),
                    onPointerUp: (_) => trackPointers(-1),
                    onPointerCancel: (_) => trackPointers(-1),
                    child: ScrollConfiguration(
                      // 桌面端也可以用鼠标拖动翻页。
                      behavior: ScrollConfiguration.of(context).copyWith(
                        scrollbars: false,
                        dragDevices: PointerDeviceKind.values.toSet(),
                      ),
                      child: ListenableBuilder(
                        listenable: Listenable.merge([zoomed, pinching]),
                        builder: (context, _) => PageView.builder(
                          controller: pageController,
                          physics: !isGallery || zoomed.value || pinching.value
                              ? const NeverScrollableScrollPhysics()
                              : const PageScrollPhysics(),
                          itemCount: photos.length,
                          onPageChanged: (page) {
                            index.value = page;
                            zoomed.value = false;
                          },
                          itemBuilder: (context, page) => _PhotoPage(
                            key: ValueKey(page),
                            url: photos[page],
                            imageProviderBuilder: imageProviderBuilder,
                            onZoomChanged: (value) {
                              if (page == index.value) zoomed.value = value;
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: showChrome,
                    child: toolbarContent,
                    builder: (context, visible, child) => IgnorePointer(
                      ignoring: !visible,
                      child: AnimatedOpacity(
                        opacity: visible ? 1.0 : 0.0,
                        duration: Motion.resolveDuration(
                          context,
                          Motion.expressiveFastEffectsDuration,
                        ),
                        curve: Motion.expressiveFastEffectsCurve,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 预览页中的一张图片，加载失败时可单独重试。
class _PhotoPage extends HookWidget {
  const _PhotoPage({
    super.key,
    required this.url,
    required this.onZoomChanged,
    this.imageProviderBuilder,
  });

  final String url;
  final ValueChanged<bool> onZoomChanged;
  final ImageProvider Function(String url)? imageProviderBuilder;

  @override
  Widget build(BuildContext context) {
    final reloadTick = useState(0);
    final imageProvider = useMemoized<ImageProvider?>(
      () => url.isEmpty
          ? null
          : imageProviderBuilder?.call(url) ?? CachedNetworkImageProvider(url),
      [url],
    );
    if (imageProvider == null) return const _PhotoErrorView();
    return _ZoomablePhoto(
      key: ValueKey(reloadTick.value),
      imageProvider: imageProvider,
      onZoomChanged: onZoomChanged,
      onRetry: () {
        imageProvider.evict();
        reloadTick.value++;
      },
    );
  }
}

class _PhotoErrorView extends StatelessWidget {
  const _PhotoErrorView({this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.resolve(context, Icons.broken_image_outlined),
              size: 40,
              color: Colors.white70,
            ),
            const SizedBox(height: 12),
            const Text(
              '图片加载失败',
              style: TextStyle(color: Colors.white70, fontSize: 15),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              if (context.isAppleStyle)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: onRetry,
                  child: const Text('重试'),
                )
              else
                FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
            ],
          ],
        ),
      ),
    );
  }
}

class _ZoomablePhoto extends StatelessWidget {
  const _ZoomablePhoto({
    super.key,
    required this.imageProvider,
    required this.onZoomChanged,
    required this.onRetry,
  });

  final ImageProvider imageProvider;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Image(
      image: imageProvider,
      fit: BoxFit.contain,
      // 直接从已解码的帧获取尺寸，图片语义由下方的 Semantics 提供。
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == null) {
          return const Center(child: AppActivityIndicator(color: Colors.white));
        }
        final image = child is RawImage ? child.image : null;
        return LayoutBuilder(
          builder: (context, constraints) {
            final viewport = constraints.biggest;
            if (viewport.isEmpty) return const SizedBox.shrink();
            final fitted = image == null
                ? viewport
                : applyBoxFit(
                    BoxFit.contain,
                    Size(image.width.toDouble(), image.height.toDouble()),
                    viewport,
                  ).destination;
            return _PhotoViewer(
              key: ValueKey((viewport, fitted)),
              viewport: viewport,
              fitted: fitted,
              onZoomChanged: onZoomChanged,
              child: DarkMediaDimmer(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 透明图片直接放在黑底上会看不见（如黑色线稿的表情），垫上与
                    // 网页版相册页相同的灰底；略小于图片，避免不透明图片露出灰边。
                    Center(
                      child: SizedBox(
                        width: math.max(0, fitted.width - 1),
                        height: math.max(0, fitted.height - 1),
                        child: const ColoredBox(color: Color(0xFF888888)),
                      ),
                    ),
                    Semantics(image: true, child: child),
                  ],
                ),
              ),
            );
          },
        );
      },
      errorBuilder: (_, _, _) => _PhotoErrorView(onRetry: onRetry),
    );
  }
}

// InteractiveViewer 的边界包含留白，所有手势、惯性及动画都需按实际图片范围限位。
class _PhotoController extends TransformationController {
  _PhotoController(this.viewport, this.fitted);

  final Size viewport;
  final Size fitted;

  @override
  set value(Matrix4 matrix) {
    final scale = matrix.getMaxScaleOnAxis();
    double limit(double offset, double view, double image) {
      final center = view * (1 - scale) / 2;
      final travel = math.max(0.0, (image * scale - view) / 2);
      return offset.clamp(center - travel, center + travel);
    }

    final translation = matrix.getTranslation();
    super.value = matrix.clone()
      ..setTranslationRaw(
        limit(translation.x, viewport.width, fitted.width),
        limit(translation.y, viewport.height, fitted.height),
        0,
      );
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    super.key,
    required this.viewport,
    required this.fitted,
    required this.onZoomChanged,
    required this.child,
  });

  final Size viewport;
  final Size fitted;
  final ValueChanged<bool> onZoomChanged;
  final Widget child;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer>
    with SingleTickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _doubleTapScale = 2.5;

  late final _transformationController = _PhotoController(
    widget.viewport,
    widget.fitted,
  );
  late final AnimationController _zoomController;
  late final CurvedAnimation _zoomCurve;
  Matrix4Tween? _zoomTween;
  Offset? _doubleTapLocalPosition;

  @override
  void initState() {
    super.initState();
    _zoomController = AnimationController(vsync: this)
      ..addListener(_handleZoomTick);
    _zoomCurve = CurvedAnimation(
      parent: _zoomController,
      curve: Motion.emphasized,
    );
    _transformationController.addListener(_reportZoom);
    // 屏幕旋转等重新布局会还原缩放，同步给外层以恢复翻页。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportZoom();
    });
  }

  bool get _isZoomed =>
      _transformationController.value.getMaxScaleOnAxis() > _minScale + 0.05;

  void _reportZoom() => widget.onZoomChanged(_isZoomed);

  @override
  void dispose() {
    _zoomController.removeListener(_handleZoomTick);
    _zoomCurve.dispose();
    _zoomController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  void _handleZoomTick() {
    final tween = _zoomTween;
    if (tween != null) {
      _transformationController.value = tween.evaluate(_zoomCurve);
    }
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _doubleTapLocalPosition = details.localPosition;
  }

  void _handleDoubleTap() {
    final Matrix4 target;
    if (_isZoomed) {
      target = Matrix4.identity();
    } else {
      final focal =
          _doubleTapLocalPosition ?? widget.viewport.center(Offset.zero);
      final tx = focal.dx * (1 - _doubleTapScale);
      final ty = focal.dy * (1 - _doubleTapScale);
      target = Matrix4.diagonal3Values(_doubleTapScale, _doubleTapScale, 1.0)
        ..setTranslationRaw(tx, ty, 0.0);
    }

    final duration = Motion.resolveDuration(context, Motion.durationShort4);
    if (duration == Duration.zero) {
      _zoomController.stop();
      _transformationController.value = target;
      return;
    }

    _zoomTween = Matrix4Tween(
      begin: _transformationController.value.clone(),
      end: target,
    );
    _zoomController
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final coverScale = math.max(
      widget.viewport.width / widget.fitted.width,
      widget.viewport.height / widget.fitted.height,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: _handleDoubleTapDown,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformationController,
        minScale: _minScale,
        maxScale: math.max(5.0, coverScale * 4),
        onInteractionStart: (_) => _zoomController.stop(),
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
