import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/widget_test_helpers.dart';

const _emoticon =
    "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
    " height='60' descent='12'></nga_emoticon>";
const _dict = "<nga_dict term='词' definition='释义'>词</nga_dict>";
const _imageButton =
    "<nga_img_button src='https://img.nga.cn/attachments/a.jpg'>"
    '</nga_img_button>';

const _width = 400.0;

/// 与楼层正文一致：父级强制撑满宽度。
Future<void> _pumpFullWidth(
  WidgetTester tester,
  Widget child, {
  TargetPlatform platform = TargetPlatform.android,
}) => pumpContent(
  tester,
  child,
  theme: ThemeBuilder.buildLightTheme(Colors.brown)
      .copyWith(platform: platform),
  width: _width,
);

/// 用内存图片代替网络图片，便于测量加载完成后的尺寸。
class _MemoryImageFactory extends NgaHtmlWidgetFactory {
  _MemoryImageFactory(this.image);

  final ImageProvider image;

  @override
  ImageProvider? imageProviderFromNetwork(String url) => image;
}

/// 渲染 [ubb] 并返回加载完成的 [width]×[height] 图片所在区域。
Future<Rect> _pumpLoadedImage(
  WidgetTester tester,
  String ubb, {
  required int width,
  required int height,
}) async {
  final image = MemoryImage(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: height))),
  );
  await _pumpFullWidth(
    tester,
    HtmlWidget(
      NgaContentParser.parse(ubb),
      buildAsync: false,
      factoryBuilder: () => _MemoryImageFactory(image),
    ),
  );
  await tester.runAsync(
    () => precacheImage(image, tester.element(find.byType(HtmlWidget))),
  );
  await tester.pumpAndSettle();
  return tester.getRect(find.byType(RawImage));
}

// 整段只有一个行内组件时，fwfh 会跳过文字排版直接返回该组件，
// 父级的满宽约束会原样传进来（issue #124）。
void main() {
  group('single emoticon keeps its size at the start', () {
    const cases = {
      'alone': (_emoticon, 0.0),
      'before a line break': ('$_emoticon<br>', 0.0),
      'in bold text': ('<b>$_emoticon</b>', 0.0),
      'in a link': ("<a href='https://example.com'>$_emoticon</a>", 0.0),
      'in a blockquote': ('<blockquote>$_emoticon</blockquote>', 12.0),
      'in a table cell': ('<table><tr><td>$_emoticon</td></tr></table>', 9.0),
    };
    for (final MapEntry(key: name, value: (html, left)) in cases.entries) {
      testWidgets(name, (tester) async {
        await _pumpFullWidth(tester, NgaHtml(html));

        final rect = tester.getRect(find.byType(EmoticonBaseline));
        expect(rect.left, left);
        expect(rect.size, const Size(64, 60));
      });
    }

    testWidgets('but still follows an explicit alignment', (tester) async {
      await _pumpFullWidth(
        tester,
        const NgaHtml("<div style='text-align:center;'>$_emoticon</div>"),
      );

      final rect = tester.getRect(find.byType(EmoticonBaseline));
      expect(rect.center.dx, _width / 2);
      expect(rect.width, 64);
    });
  });

  testWidgets('consecutive emoticons stay on one line', (tester) async {
    await _pumpFullWidth(tester, const NgaHtml('$_emoticon$_emoticon'));

    final emoticons = find.byType(EmoticonBaseline);
    expect(tester.getTopLeft(emoticons.at(0)), Offset.zero);
    expect(tester.getTopLeft(emoticons.at(1)), const Offset(64, 0));
  });

  testWidgets('emoticons on separate lines all start at the left', (
    tester,
  ) async {
    await _pumpFullWidth(tester, const NgaHtml('$_emoticon<br>$_emoticon'));

    final emoticons = find.byType(EmoticonBaseline);
    final first = tester.getRect(emoticons.at(0));
    final second = tester.getRect(emoticons.at(1));
    expect(first.left, closeTo(0, 0.5));
    expect(second.left, closeTo(0, 0.5));
    expect(second.top, greaterThanOrEqualTo(first.bottom));
  });

  group('single image', () {
    const image = '[img]https://img.nga.cn/attachments/a.jpg[/img]';

    testWidgets('is not enlarged when smaller than the line', (tester) async {
      final rect = await _pumpLoadedImage(tester, image, width: 60, height: 30);
      expect(rect, const Rect.fromLTWH(0, 0, 60, 30));
      // 点击区域与图片一致，右侧空白不会打开大图。
      expect(tester.getRect(imagePreviewTargets), rect);
    });

    testWidgets('shrinks to the line when larger', (tester) async {
      final rect = await _pumpLoadedImage(
        tester,
        image,
        width: 1000,
        height: 500,
      );
      expect(rect, const Rect.fromLTWH(0, 0, 400, 200));
    });
  });

  group('single superscript or subscript starts at the left', () {
    for (final tag in ['sup', 'sub']) {
      final cases = {
        'alone': ('[$tag]字[/$tag]', 0.0),
        'in a quote': ('[quote][$tag]字[/$tag][/quote]', 12.0),
      };
      for (final MapEntry(key: name, value: (ubb, left)) in cases.entries) {
        testWidgets('[$tag] $name', (tester) async {
          await _pumpFullWidth(tester, NgaHtml(NgaContentParser.parse(ubb)));

          final text = find.text('字', findRichText: true);
          expect(tester.getTopLeft(text).dx, left);
        });
      }

      testWidgets('[$tag] around an emoticon', (tester) async {
        await _pumpFullWidth(tester, NgaHtml('<$tag>$_emoticon</$tag>'));

        final rect = tester.getRect(find.byType(EmoticonBaseline));
        expect(rect.left, 0);
        expect(rect.width, 64);
      });

      testWidgets('[$tag] keeps its vertical offset in text', (tester) async {
        await _pumpFullWidth(
          tester,
          NgaHtml(NgaContentParser.parse('前[$tag]字[/$tag]后')),
        );

        final line = tester.getRect(
          find.textContaining('前', findRichText: true),
        );
        final text = tester.getRect(find.text('字', findRichText: true));
        expect(text.left, greaterThan(line.left));
        if (tag == 'sup') {
          expect(text.center.dy, lessThan(line.center.dy));
        } else {
          expect(text.center.dy, greaterThan(line.center.dy));
        }
      });
    }
  });

  // `[img50]` 按可用宽度的百分比显示（网页版为 `opt - 0.1`%），小图也会放大到该宽度。
  group('percentage width image starts at the left', () {
    const image = '[img50]https://img.nga.cn/attachments/a.jpg[/img]';

    void expectImage(Rect rect, {required double left, required double width}) {
      expect(rect.left, closeTo(left, 0.1));
      expect(rect.width, closeTo(width, 0.1));
      expect(rect.height, closeTo(width / 2, 0.1));
    }

    for (final (name, width) in [('small', 60), ('large', 1000)]) {
      testWidgets('with a $name image', (tester) async {
        final rect = await _pumpLoadedImage(
          tester,
          image,
          width: width,
          height: width ~/ 2,
        );
        expectImage(rect, left: 0, width: _width * 0.499);
        expect(tester.getRect(imagePreviewTargets), rect);
      });
    }

    // 引用块左右各缩进 40；表格的边框间距与单元格内边距左右共 6。
    final cases = {
      'before a line break': ('$image<br/>', 0.0, _width),
      'after a text line': ('文字<br/>$image', 0.0, _width),
      'in a link': ('[url=https://example.com]$image[/url]', 0.0, _width),
      'in a quote': ('[quote]$image[/quote]', 40.0, _width - 80),
      'in a table cell': (
        '[table][tr][td]$image[/td][/tr][/table]',
        3.0,
        _width - 6,
      ),
    };
    for (final MapEntry(key: name, value: (ubb, left, available))
        in cases.entries) {
      testWidgets('[img50] $name', (tester) async {
        final rect = await _pumpLoadedImage(tester, ubb, width: 60, height: 30);
        expectImage(rect, left: left, width: available * 0.499);
      });
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('single image button wraps its label on ${platform.name}', (
      tester,
    ) async {
      await _pumpFullWidth(
        tester,
        const NgaHtml(_imageButton),
        platform: platform,
      );

      final button = tester.getRect(
        find
            .ancestor(of: find.text('显示图片'), matching: find.byType(InkWell))
            .first,
      );
      expect(button.left, 0);
      expect(button.width, lessThan(_width / 2));

      // 点开后的图片同样按自身尺寸显示，不被拉满整行。
      await tester.tap(find.text('显示图片'));
      await tester.pump();
      final expanded = tester.renderObject<RenderBox>(
        find.byType(CachedNetworkImage),
      );
      expect(expanded.constraints.minWidth, 0);
      expect(expanded.constraints.maxWidth, _width);
    });
  }

  testWidgets('single dictionary term is only tappable on its text', (
    tester,
  ) async {
    await _pumpFullWidth(tester, const NgaHtml(_dict));

    expect(tester.getTopLeft(dictionaryTermTargets).dx, 0);
    expect(tester.getSize(dictionaryTermTargets).width, lessThan(40));

    await tester.tapAt(
      Offset(_width - 10, tester.getCenter(dictionaryTermTargets).dy),
    );
    await tester.pumpAndSettle();
    expect(find.text('释义', findRichText: true), findsNothing);

    await tester.tap(dictionaryTermTargets);
    await tester.pumpAndSettle();
    expect(find.text('释义', findRichText: true), findsOneWidget);
  });
}
