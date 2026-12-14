import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

class PhotoPreviewPage extends HookConsumerWidget {
  const PhotoPreviewPage({
    super.key,
    this.url,
    @visibleForTesting this.imageProvider,
  });

  final String? url;

  /// 仅用于测试注入本地图片，避免发起真实网络请求。
  final ImageProvider? imageProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showChrome = useState(true);
    final saving = useState(false);
    final reloadTick = useState(0);
    final rawUrl = url?.trim() ?? '';
    final hasUrl = rawUrl.isNotEmpty;
    final originalUrl = hasUrl ? picture_utils.getOriginalUrl(rawUrl) : '';
    final effectiveImageProvider = hasUrl
        ? (imageProvider ?? CachedNetworkImageProvider(originalUrl))
        : null;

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
        await Data().resourceRepository.saveImageToGallery(originalUrl);
        AppToast.success("保存到相册成功");
      } catch (e) {
        AppToast.error(e);
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    Widget buildErrorView({bool allowRetry = true}) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: toggleChrome,
        child: Center(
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
                if (allowRetry) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: () {
                      effectiveImageProvider?.evict();
                      reloadTick.value++;
                    },
                    child: const Text('重试'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          ),
          child: Scaffold(
            backgroundColor: Colors.black,
            extendBodyBehindAppBar: true,
            body: Stack(
              fit: StackFit.expand,
              children: [
                if (!hasUrl)
                  buildErrorView(allowRetry: false)
                else
                  _ZoomablePhoto(
                    key: ValueKey('$originalUrl-${reloadTick.value}'),
                    imageProvider: effectiveImageProvider!,
                    onToggleChrome: toggleChrome,
                    errorBuilder: (_) => buildErrorView(),
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: !showChrome.value,
                    child: AnimatedOpacity(
                      opacity: showChrome.value ? 1.0 : 0.0,
                      duration: Motion.resolveDuration(
                        context,
                        Motion.durationShort4,
                      ),
                      curve: Motion.emphasized,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x99000000), Color(0x00000000)],
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            leftInset,
                            mediaPadding.top,
                            mediaPadding.right,
                            0,
                          ),
                          child: SizedBox(
                            height: barHeight,
                            child: Row(
                              children: [
                                IconButton(
                                  icon: Icon(
                                    AppIcons.back(context),
                                    color: Colors.white,
                                    size: isMacDesktop ? 18 : 22,
                                  ),
                                  tooltip: '返回',
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                ),
                                Expanded(
                                  child: Text(
                                    '查看图片',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: isApple ? 16 : 20,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (hasUrl)
                                  IconButton(
                                    icon: saving.value
                                        ? const AppActivityIndicator(
                                            radius: 9,
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          )
                                        : Icon(
                                            AppIcons.download(context),
                                            color: Colors.white,
                                          ),
                                    onPressed: saving.value ? null : saveImage,
                                    tooltip: '保存图片',
                                  ),
                                const SizedBox(width: 4),
                              ],
                            ),
                          ),
                        ),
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

class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({
    super.key,
    required this.imageProvider,
    required this.onToggleChrome,
    required this.errorBuilder,
  });

  final ImageProvider imageProvider;
  final VoidCallback onToggleChrome;
  final WidgetBuilder errorBuilder;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto>
    with SingleTickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _maxScale = 5.0;
  static const double _doubleTapScale = 2.5;

  final TransformationController _transformationController =
      TransformationController();
  late final AnimationController _zoomController;
  Animation<Matrix4>? _zoomAnimation;
  Offset? _doubleTapLocalPosition;

  @override
  void initState() {
    super.initState();
    _zoomController = AnimationController(vsync: this)
      ..addListener(_handleZoomTick);
  }

  @override
  void dispose() {
    _zoomController.removeListener(_handleZoomTick);
    _zoomController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  void _handleZoomTick() {
    final animation = _zoomAnimation;
    if (animation != null) {
      _transformationController.value = animation.value;
    }
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _doubleTapLocalPosition = details.localPosition;
  }

  void _handleDoubleTap() {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final Matrix4 target;
    if (currentScale > _minScale + 0.05) {
      target = Matrix4.identity();
    } else {
      final box = context.findRenderObject() as RenderBox?;
      final size = (box != null && box.hasSize) ? box.size : null;
      final focal =
          _doubleTapLocalPosition ??
          (size != null ? size.center(Offset.zero) : Offset.zero);
      var tx = focal.dx * (1 - _doubleTapScale);
      var ty = focal.dy * (1 - _doubleTapScale);
      if (size != null) {
        tx = tx.clamp(size.width * (1 - _doubleTapScale), 0.0);
        ty = ty.clamp(size.height * (1 - _doubleTapScale), 0.0);
      }
      target = Matrix4.diagonal3Values(_doubleTapScale, _doubleTapScale, 1.0)
        ..setTranslationRaw(tx, ty, 0.0);
    }

    final duration = Motion.resolveDuration(context, Motion.durationShort4);
    if (duration == Duration.zero) {
      _zoomController.stop();
      _transformationController.value = target;
      return;
    }

    _zoomAnimation =
        Matrix4Tween(
          begin: _transformationController.value.clone(),
          end: target,
        ).animate(
          CurvedAnimation(parent: _zoomController, curve: Motion.emphasized),
        );
    _zoomController
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return Image(
      image: widget.imageProvider,
      fit: BoxFit.contain,
      alignment: Alignment.center,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (!wasSynchronouslyLoaded && frame == null) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onToggleChrome,
            child: const Center(
              child: AppActivityIndicator(color: Colors.white),
            ),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggleChrome,
          onDoubleTapDown: _handleDoubleTapDown,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _transformationController,
            minScale: _minScale,
            maxScale: _maxScale,
            onInteractionStart: (_) => _zoomController.stop(),
            child: SizedBox.expand(child: child),
          ),
        );
      },
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggleChrome,
          child: const Center(child: AppActivityIndicator(color: Colors.white)),
        );
      },
      errorBuilder: (context, _, _) => widget.errorBuilder(context),
    );
  }
}
