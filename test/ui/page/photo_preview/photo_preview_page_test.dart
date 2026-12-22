import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/page/photo_preview/photo_preview_page.dart';
import 'package:flutter_nga/utils/route.dart';

/// 1x1 透明 PNG，供离线图片预览交互测试使用。
final _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// 同步产出已解码的 [ui.Image]，避免在 FakeAsync 测试中停留在加载指示器动画。
class _SyncImageProvider extends ImageProvider<_SyncImageProvider> {
  const _SyncImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_SyncImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_SyncImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _SyncImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
    );
  }
}

void main() {
  Future<ui.Image> decodeTestImage(WidgetTester tester) async {
    final image = await tester.runAsync(
      () => decodeImageFromList(_tinyPngBytes),
    );
    addTearDown(() => image!.dispose());
    return image!;
  }

  testWidgets('图片预览页采用沉浸式暗色背景并提供保存按钮', (tester) async {
    final image = await decodeTestImage(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: PhotoPreviewPage(
            url: 'https://example.com/a.png',
            imageProviderBuilder: (_) => _SyncImageProvider(image),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, Colors.black);
    expect(scaffold.extendBodyBehindAppBar, isTrue);
    expect(find.byTooltip('保存图片'), findsOneWidget);
    expect(find.byIcon(Icons.download_outlined), findsOneWidget);
  });

  testWidgets('透明图片下方垫灰底，四周仍为黑色', (tester) async {
    // 2:1 的全透明图片：表情等透明底的黑色线稿直接放在黑底上看不见。
    final image = await tester.runAsync(() {
      final recorder = ui.PictureRecorder();
      Canvas(recorder);
      return recorder.endRecording().toImage(20, 10);
    });
    addTearDown(() => image!.dispose());
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: RepaintBoundary(
            child: PhotoPreviewPage(
              url: 'https://example.com/a.png',
              imageProviderBuilder: (_) => _SyncImageProvider(image!),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: find.byType(PhotoPreviewPage),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    final data = await tester.runAsync(() async {
      final shot = await boundary.toImage();
      final bytes = await shot.toByteData();
      shot.dispose();
      return bytes!;
    });
    Color pixel(int x, int y) {
      final i = (y * 800 + x) * 4;
      return Color.fromARGB(
        data!.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }

    // 图片在 800x600 的屏幕上占 800x400，上下各留 100。
    expect(pixel(400, 300), const Color(0xFF888888));
    expect(pixel(400, 110), const Color(0xFF888888));
    expect(pixel(400, 90), const Color(0xFF000000));
    expect(pixel(400, 510), const Color(0xFF000000));
  });

  testWidgets('单击图片可切换顶部工具栏显隐，双击图片可缩放并还原', (tester) async {
    final image = await decodeTestImage(tester);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: PhotoPreviewPage(
            url: 'https://example.com/a.png',
            imageProviderBuilder: (_) => _SyncImageProvider(image),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    AnimatedOpacity chromeOpacity() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
    InteractiveViewer viewer() =>
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));

    expect(chromeOpacity().opacity, 1.0);
    expect(viewer().transformationController!.value.getMaxScaleOnAxis(), 1.0);

    // 单击隐藏工具栏
    final center = tester.getCenter(find.byType(InteractiveViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(chromeOpacity().opacity, 0.0);

    // 再次单击恢复工具栏
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(chromeOpacity().opacity, 1.0);

    // 双击放大
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(
      viewer().transformationController!.value.getMaxScaleOnAxis(),
      closeTo(2.5, 0.01),
    );

    // 再次双击还原
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(
      viewer().transformationController!.value.getMaxScaleOnAxis(),
      closeTo(1.0, 0.01),
    );
  });

  for (final tall in [true, false]) {
    testWidgets('${tall ? "长图" : "宽图"}可放大至铺满视口，拖动时短边保持居中', (tester) async {
      final image = (await tester.runAsync(
        () => createTestImage(
          width: tall ? 100 : 2000,
          height: tall ? 2000 : 100,
          cache: false,
        ),
      ))!;
      addTearDown(image.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: PhotoPreviewPage(
              url: 'https://example.com/test.png',
              imageProviderBuilder: (_) => _SyncImageProvider(image),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final finder = find.byType(InteractiveViewer);
      final viewer = tester.widget<InteractiveViewer>(finder);
      final controller = viewer.transformationController!;
      final viewport = tester.getSize(finder);
      final fitted = applyBoxFit(
        BoxFit.contain,
        Size(image.width.toDouble(), image.height.toDouble()),
        viewport,
      ).destination;
      expect(
        fitted.width * viewer.maxScale,
        greaterThanOrEqualTo(viewport.width),
      );
      expect(
        fitted.height * viewer.maxScale,
        greaterThanOrEqualTo(viewport.height),
      );

      final center = tester.getCenter(finder);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(controller.value.getMaxScaleOnAxis(), closeTo(2.5, 0.01));
      await tester.drag(
        finder,
        tall ? Offset(viewport.width * .9, 0) : Offset(0, viewport.height * .9),
      );
      await tester.pumpAndSettle();
      final rect = MatrixUtils.transformRect(
        controller.value,
        Alignment.center.inscribe(fitted, Offset.zero & viewport),
      );
      expect(
        tall ? rect.center.dx : rect.center.dy,
        closeTo((tall ? viewport.width : viewport.height) / 2, .01),
      );

      final left = await tester.startGesture(center - const Offset(30, 0));
      final right = await tester.startGesture(center + const Offset(30, 0));
      for (var i = 0; i < 5; i++) {
        await left.moveBy(const Offset(-15, 0));
        await right.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(2.5));
    });
  }

  group('相册翻看', () {
    const urls = [
      'https://example.com/1.png.thumb.jpg',
      'https://example.com/2.png',
      'https://example.com/3.png',
    ];

    /// 打开相册第 [index] 张，返回各页请求过的图片地址。
    Future<List<String>> pumpAlbum(WidgetTester tester, {int index = 0}) async {
      final image = await decodeTestImage(tester);
      final requested = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: PhotoPreviewPage(
              url: urls[index],
              urls: urls,
              initialIndex: index,
              imageProviderBuilder: (url) {
                requested.add(url);
                return _SyncImageProvider(image);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return requested;
    }

    final viewer = find.byType(InteractiveViewer);

    Future<void> doubleTap(WidgetTester tester) async {
      final center = tester.getCenter(viewer);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
    }

    double scale(WidgetTester tester) => tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    testWidgets('从点开的那张开始，每张占满屏幕且不露出相邻图片', (tester) async {
      final requested = await pumpAlbum(tester, index: 1);

      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('查看图片'), findsNothing);
      expect(requested, ['https://example.com/2.png']);
      expect(viewer, findsOneWidget);
      expect(tester.getRect(viewer), Offset.zero & const Size(800, 600));
    });

    testWidgets('左右滑动翻页，到头后停住', (tester) async {
      final requested = await pumpAlbum(tester);

      await tester.fling(viewer, const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(tester.getRect(viewer), Offset.zero & const Size(800, 600));

      await tester.fling(viewer, const Offset(300, 0), 1200);
      await tester.pumpAndSettle();
      await tester.fling(viewer, const Offset(300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
      // 缩略图地址换成原图。
      expect(requested.first, 'https://example.com/1.png');
    });

    testWidgets('放大后拖动只移动图片，还原后可以继续翻页', (tester) async {
      await pumpAlbum(tester);

      await doubleTap(tester);
      expect(scale(tester), closeTo(2.5, 0.01));
      await tester.fling(viewer, const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
      expect(scale(tester), closeTo(2.5, 0.01));

      await doubleTap(tester);
      await tester.fling(viewer, const Offset(-300, 0), 1200);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
    });

    testWidgets('双指放大不会被当成翻页', (tester) async {
      await pumpAlbum(tester);

      final center = tester.getCenter(viewer);
      final left = await tester.startGesture(center - const Offset(30, 0));
      final right = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 6; i++) {
        await left.moveBy(const Offset(-20, 0));
        await right.moveBy(const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await left.up();
      await right.up();
      await tester.pumpAndSettle();

      expect(find.text('1 / 3'), findsOneWidget);
      expect(scale(tester), greaterThan(1.5));
      expect(tester.getRect(viewer).left, 0);
    });

    testWidgets('左右方向键翻页，翻回来的图片恢复原始大小', (tester) async {
      await pumpAlbum(tester);
      await doubleTap(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(scale(tester), closeTo(1, 0.01));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
      expect(scale(tester), closeTo(1, 0.01));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
    });

    testWidgets('序号越界时退回到有效图片', (tester) async {
      final image = await decodeTestImage(tester);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: PhotoPreviewPage(
              url: urls[2],
              urls: urls,
              initialIndex: 9,
              imageProviderBuilder: (_) => _SyncImageProvider(image),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
    });
  });

  testWidgets('路由把整组图片和序号交给预览页', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  Routes.openAlbumPreview(context, ['a', 'b', 'c'], 2),
              child: const Text('打开'),
            ),
          ),
        ),
        ...buildRoutes().where((route) => route.path == Routes.PHOTO_PREVIEW),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('3 / 3'), findsOneWidget);
  });

  testWidgets('空图片链接展示失败提示且不展示保存按钮', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PhotoPreviewPage(url: '')),
      ),
    );
    await tester.pump();

    expect(find.text('图片加载失败'), findsOneWidget);
    expect(find.byTooltip('保存图片'), findsNothing);
  });

  testWidgets('按 Esc 键可关闭图片预览页', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PhotoPreviewPage(url: ''),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewPage), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPreviewPage), findsNothing);
  });
}
