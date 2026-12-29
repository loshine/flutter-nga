import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/ui/page/photo_preview/photo_preview_page.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/nga_album.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/preferences.dart';

class _MemoryImageHtmlFactory extends NgaHtmlWidgetFactory {
  _MemoryImageHtmlFactory(this.image);

  final ImageProvider image;

  @override
  ImageProvider? imageProviderFromNetwork(String url) => image;
}

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  @override
  Future<void> load() async {}
}

Finder _findActiveDimDecorations([
  double opacity = kDefaultDarkMediaDimOpacity,
]) {
  final expectedColor = resolveDarkMediaDimColor(opacity);
  return find.byWidgetPredicate(
    (widget) =>
        widget is DecoratedBox &&
        widget.position == DecorationPosition.foreground &&
        widget.decoration == BoxDecoration(color: expectedColor),
  );
}

Finder _findActiveDimOverlays([double opacity = kDefaultDarkMediaDimOpacity]) {
  final expectedColor = resolveDarkMediaDimColor(opacity);
  return find.byWidgetPredicate(
    (widget) => widget is ColoredBox && widget.color == expectedColor,
  );
}

Uint8List _solidWhitePng() {
  final canvas = img.Image(width: 40, height: 40);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  return Uint8List.fromList(img.encodePng(canvas));
}

void main() {
  group('DarkMediaDimmer & DarkMediaDimOverlay', () {
    testWidgets('applies dim layer only in dark mode when scope is enabled', (
      tester,
    ) async {
      Widget buildTest({
        required Brightness brightness,
        required bool enabled,
        double opacity = kDefaultDarkMediaDimOpacity,
      }) {
        final theme = brightness == Brightness.dark
            ? ThemeBuilder.buildDarkTheme(Colors.brown)
            : ThemeBuilder.buildLightTheme(Colors.brown);
        return DarkMediaDimScope(
          enabled: enabled,
          opacity: opacity,
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Stack(
                children: [
                  DarkMediaDimmer(child: SizedBox(width: 100, height: 100)),
                  DarkMediaDimOverlay(),
                ],
              ),
            ),
          ),
        );
      }

      // 浅色模式 + 开启：不叠加遮罩。
      await tester.pumpWidget(
        buildTest(brightness: Brightness.light, enabled: true),
      );
      expect(_findActiveDimDecorations(), findsNothing);
      expect(_findActiveDimOverlays(), findsNothing);

      // 深色模式 + 开启：叠加前景遮罩与 Stack 遮罩层。
      await tester.pumpWidget(
        buildTest(brightness: Brightness.dark, enabled: true),
      );
      await tester.pumpAndSettle();
      expect(_findActiveDimDecorations(), findsOneWidget);
      expect(_findActiveDimOverlays(), findsOneWidget);

      // 动态调整遮罩系数：实时反映新不透明度。
      await tester.pumpWidget(
        buildTest(brightness: Brightness.dark, enabled: true, opacity: 0.45),
      );
      await tester.pumpAndSettle();
      expect(_findActiveDimDecorations(0.45), findsOneWidget);
      expect(_findActiveDimOverlays(0.45), findsOneWidget);

      // 深色模式 + 关闭：移除所有遮罩。
      await tester.pumpWidget(
        buildTest(brightness: Brightness.dark, enabled: false, opacity: 0.45),
      );
      await tester.pumpAndSettle();
      expect(_findActiveDimDecorations(0.45), findsNothing);
      expect(_findActiveDimOverlays(0.45), findsNothing);
    });
  });

  group('Media widgets respect DarkMediaDimScope', () {
    testWidgets('HTML content image dims in dark mode and respects toggle', (
      tester,
    ) async {
      final memoryImage = MemoryImage(_solidWhitePng());

      Widget buildApp({required ThemeData theme, required bool dimEnabled}) {
        return DarkMediaDimScope(
          enabled: dimEnabled,
          child: MaterialApp(
            theme: theme,
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              body: HtmlWidget(
                "<img src='https://img.nga.cn/attachments/a.jpg' />",
                buildAsync: false,
                factoryBuilder: () => _MemoryImageHtmlFactory(memoryImage),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(
        buildApp(
          theme: ThemeBuilder.buildDarkTheme(Colors.brown),
          dimEnabled: true,
        ),
      );
      await tester.runAsync(
        () =>
            precacheImage(memoryImage, tester.element(find.byType(HtmlWidget))),
      );
      await tester.pumpAndSettle();
      expect(_findActiveDimDecorations(), findsOneWidget);

      await tester.pumpWidget(
        buildApp(
          theme: ThemeBuilder.buildDarkTheme(Colors.brown),
          dimEnabled: false,
        ),
      );
      await tester.pump();
      expect(_findActiveDimDecorations(), findsNothing);

      await tester.pumpWidget(
        buildApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          dimEnabled: true,
        ),
      );
      await tester.pump();
      expect(_findActiveDimDecorations(), findsNothing);
    });

    testWidgets(
      'PhotoPreviewPage dims image in dark mode and respects toggle',
      (tester) async {
        final memoryImage = MemoryImage(_solidWhitePng());

        Widget buildApp({required ThemeData theme, required bool dimEnabled}) {
          return ProviderScope(
            child: DarkMediaDimScope(
              enabled: dimEnabled,
              child: MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                home: PhotoPreviewPage(
                  urls: const ['https://img.nga.cn/attachments/a.jpg'],
                  imageProviderBuilder: (_) => memoryImage,
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(
          buildApp(
            theme: ThemeBuilder.buildDarkTheme(Colors.brown),
            dimEnabled: true,
          ),
        );
        await tester.runAsync(
          () => precacheImage(
            memoryImage,
            tester.element(find.byType(PhotoPreviewPage)),
          ),
        );
        await tester.pumpAndSettle();
        expect(_findActiveDimDecorations(), findsOneWidget);

        await tester.pumpWidget(
          buildApp(
            theme: ThemeBuilder.buildDarkTheme(Colors.brown),
            dimEnabled: false,
          ),
        );
        await tester.pump();
        expect(_findActiveDimDecorations(), findsNothing);
      },
    );

    testWidgets('NgaAlbum tiles and NgaVideoPlayer poster dim in dark mode', (
      tester,
    ) async {
      Widget buildApp({required bool dimEnabled}) {
        return ProviderScope(
          child: DarkMediaDimScope(
            enabled: dimEnabled,
            child: MaterialApp(
              theme: ThemeBuilder.buildDarkTheme(Colors.brown),
              themeAnimationDuration: Duration.zero,
              home: const Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      NgaAlbum(
                        title: '相册',
                        images: [
                          'https://img.nga.cn/attachments/1.jpg',
                          'https://img.nga.cn/attachments/2.jpg',
                        ],
                      ),
                      NgaVideoPlayer(
                        url: 'https://img.nga.cn/attachments/v.mp4',
                        posterUrl: 'https://img.nga.cn/attachments/v.jpg',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildApp(dimEnabled: true));
      await tester.pump();
      // 2 张相册图 + 1 张视频封面 = 3 处暗化遮罩。
      expect(_findActiveDimDecorations(), findsNWidgets(3));

      await tester.pumpWidget(buildApp(dimEnabled: false));
      await tester.pump();
      expect(_findActiveDimDecorations(), findsNothing);
    });
  });

  group('SettingsPage dark media dim switch', () {
    setUp(() {
      setUpTestPreferences();
    });

    testWidgets('toggles darkMediaDimEnabled and persists preference', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: AppDesignStyleScope(
            style: AppDesignStyle.material,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.buildDarkTheme(Colors.brown),
              home: const SettingsPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tileFinder = find.text('深色模式图片与视频调暗');
      await tester.scrollUntilVisible(
        tileFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(tileFinder);
      await tester.pumpAndSettle();

      expect(container.read(themeProvider).darkMediaDimEnabled, isTrue);
      expect(find.text('调暗程度'), findsOneWidget);
      expect(find.text('20%'), findsOneWidget);

      // 拖动调暗滑块到最右端（60%）并验证持久化。
      final sliderFinder = find.byType(Slider);
      await tester.scrollUntilVisible(
        sliderFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(sliderFinder);
      await tester.pumpAndSettle();
      final sliderRect = tester.getRect(sliderFinder);
      await tester.tapAt(Offset(sliderRect.right - 8, sliderRect.center.dy));
      await tester.pumpAndSettle();
      expect(
        container.read(themeProvider).darkMediaDimOpacity,
        kMaxDarkMediaDimOpacity,
      );
      expect(find.text('60%'), findsOneWidget);

      // 关闭调暗开关后，滑块自动收起，且状态与系数均持久化。
      // SettingsPage 开启了 extendBodyBehindAppBar，需确保开关位于 AppBar 下方可点区域。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(tileFinder);
      await tester.pumpAndSettle();
      expect(container.read(themeProvider).darkMediaDimEnabled, isFalse);
      expect(find.text('调暗程度'), findsNothing);

      final saved = await tester.runAsync(ThemeNotifier.loadSaved);
      expect(saved?.darkMediaDimEnabled, isFalse);
      expect(saved?.darkMediaDimOpacity, kMaxDarkMediaDimOpacity);
    });
  });
}
