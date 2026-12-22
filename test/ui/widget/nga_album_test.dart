import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

String _url(int index) => 'https://example.com/$index.jpg';

/// 含 [count] 张图片的相册，每行一个地址。
String _album(int count, {String title = '旅行'}) =>
    '[album=$title]<br/>'
    '${[for (var i = 1; i <= count; i++) '${_url(i)}<br/>'].join()}[/album]';

/// 相册缩略图与正文图片都以「查看大图」提示可点击。
final _tiles = find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.hint == '查看大图',
);

/// 渲染 [ubb]，返回最近一次打开大图页的路由状态。
Future<GoRouterState? Function()> _pumpUbb(
  WidgetTester tester,
  String ubb, {
  double width = 360,
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 2000);
  addTearDown(tester.view.reset);
  GoRouterState? preview;
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: SingleChildScrollView(
            child: NgaHtml(NgaContentParser.parse(ubb)),
          ),
        ),
      ),
      GoRoute(
        path: Routes.PHOTO_PREVIEW,
        builder: (context, state) {
          preview = state;
          return const SizedBox.shrink();
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        key: UniqueKey(),
        theme: theme ?? ThemeBuilder.buildLightTheme(Colors.brown),
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  return () => preview;
}

void main() {
  testWidgets('shows square thumbnails three to a row', (tester) async {
    await _pumpUbb(tester, _album(5));

    expect(find.text('旅行'), findsOneWidget);
    expect(find.text('5 张'), findsOneWidget);
    expect(_tiles, findsNWidgets(5));
    final rects = [for (var i = 0; i < 5; i++) tester.getRect(_tiles.at(i))];
    for (final rect in rects) {
      expect(rect.width, closeTo(rect.height, 0.01));
      expect(rect.width, closeTo(rects.first.width, 0.01));
    }
    expect(rects[1].top, rects[0].top);
    expect(rects[2].top, rects[0].top);
    expect(rects[3].top, greaterThan(rects[0].bottom));
    expect(rects[3].left, rects[0].left);
    // 三列占满屏幕宽度，只留边距。
    expect(rects[2].right, greaterThan(340));
  });

  testWidgets('fits more columns on wide screens', (tester) async {
    await _pumpUbb(tester, _album(5), width: 840);

    expect(tester.getRect(_tiles.at(4)).top, tester.getRect(_tiles.at(0)).top);
  });

  testWidgets('collapses images after the ninth into the last tile', (
    tester,
  ) async {
    final preview = await _pumpUbb(tester, _album(12));

    expect(find.text('12 张'), findsOneWidget);
    expect(_tiles, findsNWidgets(9));
    expect(find.text('+4'), findsOneWidget);

    await tester.tap(_tiles.last);
    await tester.pumpAndSettle();
    expect(preview()?.uri.queryParameters['url'], _url(9));
  });

  testWidgets('nine images need no overflow tile', (tester) async {
    await _pumpUbb(tester, _album(9));

    expect(_tiles, findsNWidgets(9));
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('tapping a thumbnail opens the whole album at that image', (
    tester,
  ) async {
    final preview = await _pumpUbb(tester, _album(3));

    await tester.tap(_tiles.at(1));
    await tester.pumpAndSettle();

    expect(preview()?.uri.queryParameters, {'url': _url(2), 'index': '1'});
    expect(preview()?.extra, [_url(1), _url(2), _url(3)]);
  });

  testWidgets('thumbnails load the small version, the preview the original', (
    tester,
  ) async {
    const base = 'https://img.nga.cn/attachments/mon_202109/21';
    const first = '$base/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg';
    const second = '$base/-7Q5-1fz0XjZ5cT1kS5g-2y.gif';
    final preview = await _pumpUbb(
      tester,
      '[album][img]$first[/img][img]$second[/img][/album]',
    );

    final images = find.byType(CachedNetworkImage);
    CachedNetworkImage image(int i) => tester.widget(images.at(i));
    expect(image(0).imageUrl, '$first.thumb.jpg');
    expect(image(1).imageUrl, '$second.thumb.jpg');

    // 服务器没有这张缩略图时改用原图，原图也失败才显示破损图标。
    final fallback = image(0)
        .errorWidget!(tester.element(images.at(0)), image(0).imageUrl, 'error');
    expect(
      fallback,
      isA<CachedNetworkImage>().having((w) => w.imageUrl, 'imageUrl', first),
    );
    expect(
      (fallback as CachedNetworkImage).errorWidget!(
        tester.element(images.at(0)),
        first,
        'error',
      ),
      isNot(isA<CachedNetworkImage>()),
    );

    await tester.tap(_tiles.first);
    await tester.pumpAndSettle();
    expect(preview()?.extra, [first, second]);
  });

  testWidgets('a single image keeps the ordinary image layout', (tester) async {
    final preview = await _pumpUbb(tester, _album(1));

    expect(find.text('1 张'), findsOneWidget);
    await tester.tap(_tiles);
    await tester.pumpAndSettle();
    expect(preview()?.uri.queryParameters, {'url': _url(1)});
  });

  testWidgets('keeps text between images above the grid', (tester) async {
    await _pumpUbb(
      tester,
      '[album]第一天[img]${_url(1)}[/img]<br/>[b]第二天[/b]'
      '[img]${_url(2)}[/img]<br/>[/album]',
    );

    expect(find.text('相册'), findsOneWidget);
    expect(_tiles, findsNWidgets(2));
    final gridTop = tester.getRect(_tiles.first).top;
    for (final text in ['第一天', '第二天']) {
      final finder = find.textContaining(text, findRichText: true);
      expect(finder, findsOneWidget);
      expect(tester.getRect(finder).bottom, lessThanOrEqualTo(gridTop));
    }
  });

  testWidgets('linked and tap-to-load images stay out of the grid', (
    tester,
  ) async {
    await _pumpUbb(
      tester,
      '[album][img]${_url(1)}[/img][img]${_url(2)}[/img]'
      '[url=https://example.com][img]${_url(3)}[/img][/url]'
      '[img0]${_url(4)}[/img][/album]',
    );

    expect(find.text('2 张'), findsOneWidget);
    expect(_tiles, findsNWidgets(2));
    expect(find.text('显示图片'), findsOneWidget);
  });

  testWidgets('leaves no blank lines around the images', (tester) async {
    await _pumpUbb(tester, '${_album(3)}后文');
    final withBreaks = tester.getRect(
      find.textContaining('后文', findRichText: true),
    );
    await _pumpUbb(
      tester,
      "[album=旅行][img]${_url(1)}[/img][img]${_url(2)}[/img]"
      "[img]${_url(3)}[/img][/album]后文",
    );

    expect(
      tester.getRect(find.textContaining('后文', findRichText: true)),
      withBreaks,
    );
    expect(withBreaks.top - tester.getRect(_tiles.last).bottom, lessThan(24));
  });

  for (final (name, theme) in [
    ('Material dark', ThemeBuilder.buildDarkTheme(Colors.brown)),
    (
      'Apple',
      ThemeBuilder.buildLightTheme(Colors.brown)
          .copyWith(platform: TargetPlatform.iOS),
    ),
  ]) {
    testWidgets('nested albums fit at a large text size in $name', (
      tester,
    ) async {
      final album = _album(12, title: '一个相当长的相册标题' * 3);
      for (final ubb in [
        '[quote]引用$album[/quote]',
        '[table][tr][td]左[/td][td]$album[/td][/tr][/table]',
      ]) {
        await _pumpUbb(tester, ubb, theme: theme, textScale: 2, width: 320);
        expect(tester.takeException(), isNull, reason: ubb);
        expect(_tiles, findsNWidgets(9), reason: ubb);
      }

      await _pumpUbb(
        tester,
        '[collapse=剧透]$album[/collapse]',
        theme: theme,
        textScale: 2,
        width: 320,
      );
      await tester.tap(find.text('剧透'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
      expect(_tiles, findsNWidgets(9));
      expect(tester.takeException(), isNull);
    });
  }
}
