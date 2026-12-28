import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/widget_test_helpers.dart';

class _PendingImageProvider extends ImageProvider<_PendingImageProvider> {
  const _PendingImageProvider(this.id);

  final String id;

  @override
  Future<_PendingImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _PendingImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(Completer<ImageInfo>().future);

  @override
  bool operator ==(Object other) =>
      other is _PendingImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class _PendingImageHtmlFactory extends NgaHtmlWidgetFactory {
  @override
  ImageProvider? imageProviderFromNetwork(String url) =>
      _PendingImageProvider(url);
}

void main() {
  testWidgets('tapping a content image opens the photo preview', (
    tester,
  ) async {
    const url = 'https://img.nga.178.com/attachments/中文 a.jpg?x=1&y=2';
    final preview = await pumpHtmlWithPreviewRoute(
      tester,
      "<img src='$url' />",
    );

    expect(imagePreviewTargets, findsOneWidget);
    await tester.tap(imagePreviewTargets);
    await tester.pumpAndSettle();

    expect(preview()?.uri.queryParameters['url'], url);
  });

  testWidgets('emoticons are not previewable', (tester) async {
    await pumpHtmlWithPreviewRoute(
      tester,
      "前<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png' "
      "height='32' descent='4'></nga_emoticon>后",
    );

    expect(imagePreviewTargets, findsNothing);
  });

  testWidgets('images inside links keep the link behavior', (tester) async {
    await pumpHtmlWithPreviewRoute(
      tester,
      "<a href='https://example.com'>"
      "<img src='https://img.nga.178.com/attachments/a.jpg' /></a>",
    );

    expect(imagePreviewTargets, findsNothing);
  });

  testWidgets('Material 正文多图同时加载时使用无底色 M3E LoadingIndicator 且起始形状错开', (
    tester,
  ) async {
    final html = [
      for (var i = 0; i < 7; i++)
        "<img src='https://img.nga.178.com/attachments/pic_$i.jpg' />",
    ].join();

    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.material,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HtmlWidget(
                html,
                buildAsync: false,
                factoryBuilder: _PendingImageHtmlFactory.new,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final indicators = tester
        .widgetList<LoadingIndicator>(find.byType(LoadingIndicator))
        .toList();
    expect(indicators, hasLength(7));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(CupertinoActivityIndicator), findsNothing);

    for (final indicator in indicators) {
      expect(indicator.value, isNull);
      expect(indicator.containerColor, isNull);
      expect(indicator.polygons, hasLength(7));
    }

    final firstShapes = [
      for (final indicator in indicators) indicator.polygons!.first,
    ];
    expect(firstShapes.toSet(), hasLength(7));
    expect(firstShapes, [
      MaterialShapes.softBurst,
      MaterialShapes.pill,
      MaterialShapes.oval,
      MaterialShapes.pentagon,
      MaterialShapes.cookie4Sided,
      MaterialShapes.cookie9Sided,
      MaterialShapes.sunny,
    ]);
  });

  testWidgets('表格内图片与 [img0] 展开态共享楼层内起始形状错开且无排版异常', (tester) async {
    const html =
        "<table><tr><td><img src='https://img.nga.178.com/attachments/t1.jpg' /></td>"
        "<td><img src='https://img.nga.178.com/attachments/t2.jpg' /></td></tr></table>"
        "<nga_img_button src='https://img.nga.178.com/attachments/m1.jpg'></nga_img_button>";

    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.material,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HtmlWidget(
                html,
                buildAsync: false,
                factoryBuilder: _PendingImageHtmlFactory.new,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    await tester.tap(find.text('显示图片'));
    await tester.pump();

    final indicators = tester
        .widgetList<LoadingIndicator>(find.byType(LoadingIndicator))
        .toList();
    expect(indicators, hasLength(3));
    final firstShapes = {
      for (final indicator in indicators) indicator.polygons!.first,
    };
    expect(firstShapes, hasLength(3));
  });

  testWidgets('Apple 风格下正文图片与 [img0] 使用 CupertinoActivityIndicator 不泄露 M3E 形状', (
    tester,
  ) async {
    const html =
        "<img src='https://img.nga.178.com/attachments/a1.jpg' />"
        "<nga_img_button src='https://img.nga.178.com/attachments/a2.jpg'></nga_img_button>";

    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.apple,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: ThemeBuilder.applyDesignStyle(
            ThemeBuilder.buildLightTheme(Colors.brown),
            isAppleStyle: true,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HtmlWidget(
                html,
                buildAsync: false,
                factoryBuilder: _PendingImageHtmlFactory.new,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('显示图片'));
    await tester.pump();

    expect(find.byType(CupertinoActivityIndicator), findsNWidgets(2));
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
