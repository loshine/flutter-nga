import 'package:dio/dio.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/ui/widget/nga_achieve_card.dart';
import 'package:flutter_nga/ui/widget/nga_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_float_layout.dart';
import 'package:flutter_nga/ui/widget/nga_headline.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Finder _richText(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUp(() {
    NgaContentParser.clearCache();
    NgaArmoryCard.clearCache();
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
    expect(tester.takeException(), isNull);
  }

  testWidgets('左右浮动与正文同一行', (tester) async {
    await pump(
      tester,
      NgaHtml(NgaContentParser.parse('居中[l]左侧[/l] 文字[r]右侧[/r]<br/><br/>第二行')),
    );
    expect(find.byType(NgaFloatLayout), findsOneWidget);
    final left = tester.getRect(_richText('左侧'));
    final middle = tester.getRect(_richText('居中 文字'));
    final right = tester.getRect(_richText('右侧'));
    expect(left.top, middle.top);
    expect(right.top, middle.top);
    expect(left.right, lessThanOrEqualTo(middle.left));
    expect(right.right, moreOrLessEquals(400, epsilon: 1));
    expect(tester.getRect(_richText('第二行')).left, 0);
  });

  group('浮动旁边的框', () {
    // 用大字号的文字撑开浮动，框里的文字只有一行。
    Future<void> pumpBeside(WidgetTester tester, String box) => pump(
      tester,
      NgaHtml(
        '<nga_floats><nga_float side="left">'
        '<div style="font-size:100px">图</div></nga_float>'
        '$box</nga_floats>',
      ),
    );

    for (final (name, box, text) in [
      ('引用框', '<blockquote>引用内容</blockquote>', '引用内容'),
      ('折叠框', "<collapse title='折叠标题'>内容</collapse>", '折叠标题'),
      (
        '居中的引用框',
        '<div style="text-align:center"><blockquote>引用内容</blockquote></div>',
        '引用内容',
      ),
    ]) {
      testWidgets('$name占满整行、垫在浮动下面，文字避开浮动', (tester) async {
        await pumpBeside(tester, box);
        final floating = tester.getRect(_richText('图'));
        final content = tester.getRect(_richText(text));
        expect(content.left, greaterThanOrEqualTo(floating.right));
        expect(content.top, lessThan(floating.bottom));
        // 底色或边线从行首画到行尾。
        final layout = tester.renderObject(find.byType(NgaFloatLayout));
        expect(
          layout,
          paints..something((method, arguments) {
            Rect? rect;
            for (final argument in arguments) {
              if (argument is RRect) rect = argument.outerRect;
              if (argument is Rect) rect = argument;
              if (argument is Path) rect = argument.getBounds();
            }
            return rect != null && rect.left == 0 && rect.right == 400;
          }),
        );
      });
    }

    testWidgets('浮动画在框的上层', (tester) async {
      await pump(
        tester,
        NgaHtml(
          '<nga_floats><nga_float side="left">'
          '<div style="background-color:#ff0000">悬浮</div></nga_float>'
          '<blockquote>引用内容</blockquote></nga_floats>',
        ),
      );
      expect(
        tester.renderObject(find.byType(NgaFloatLayout)),
        paints
          ..rrect()
          ..rect(color: const Color(0xffff0000)),
      );
    });

    testWidgets('没有浮动时框按自身宽度显示', (tester) async {
      await pump(tester, NgaHtml("<collapse title='标题'>内容</collapse>"));
      expect(tester.getRect(find.byType(NgaFloatBackdrop)).width, 400);
    });
  });

  testWidgets('标题下方有分隔线，[h] 只有空格时也显示分隔线', (tester) async {
    await pump(
      tester,
      NgaHtml(NgaContentParser.parse('===标题===<br/>正文[h] [/h]')),
    );
    final borders = tester
        .widgetList<Container>(find.byType(Container))
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .where((decoration) => decoration.border != null);
    expect(borders, hasLength(2));
  });

  testWidgets('成就框显示标题和说明', (tester) async {
    await pump(
      tester,
      NgaHtml(
        NgaContentParser.parse(
          '[customachieve][title]成就名[/title][txt]说明文字[/txt][/customachieve]',
        ),
      ),
    );
    expect(tester.getSize(find.byType(NgaAchieveCard)).width, 400);
    expect(_richText('成就名'), findsOneWidget);
    expect(_richText('说明文字'), findsOneWidget);
  });

  testWidgets('头条图片可以切换，标题跟着变', (tester) async {
    await pump(
      tester,
      NgaHtml(
        NgaContentParser.parse(
          '[headline][img]https://a.com/1.jpg[/img][hltxt]图一[/hltxt][/headline]'
          '[headline][img]https://a.com/2.jpg[/img][/headline]'
          '[headline][img]https://a.com/3.jpg[/img][hltxt]图三[/hltxt][/headline]'
          '[headline][hltxt]文字条目[/hltxt][/headline]',
        ),
      ),
    );
    expect(_richText('文字条目'), findsOneWidget);
    expect(_richText('图一'), findsOneWidget);
    expect(_richText('图三'), findsNothing);

    // 向右滑从第一张回到最后一张。
    await tester.fling(
      find.byType(NgaHeadlineCarousel),
      const Offset(200, 0),
      800,
    );
    await tester.pump();
    expect(_richText('图三'), findsOneWidget);
    expect(_richText('图一'), findsNothing);
  });

  testWidgets('无图模式下头条只显示文字', (tester) async {
    await pump(
      tester,
      NgaHtml(
        NgaContentParser.parse(
          '[headline][img]https://a.com/1.jpg[/img][hltxt]图一[/hltxt][/headline]',
          noImg: true,
        ),
      ),
    );
    expect(find.byType(NgaHeadlineCarousel), findsNothing);
    expect(_richText('图一'), findsOneWidget);
  });

  group('armory', () {
    Widget card(WowCharacterLoader loader, {String name = '角色'}) =>
        NgaArmoryCard(
          game: 'wow',
          region: 'cn',
          realm: '服务器',
          name: name,
          loader: loader,
        );

    testWidgets('读取完成后显示角色信息，再次显示不重复请求', (tester) async {
      var calls = 0;
      Future<WowCharacter?> load({
        required String region,
        required String realm,
        required String name,
      }) async {
        calls++;
        return WowCharacter(name: name, level: 110, className: '法师');
      }

      await pump(tester, card(load));
      expect(find.text('正在读取角色信息…'), findsOneWidget);
      await tester.pump();
      expect(find.text('110 级 法师'), findsOneWidget);

      await pump(tester, const SizedBox());
      await pump(tester, card(load));
      expect(find.text('110 级 法师'), findsOneWidget);
      expect(calls, 1);
    });

    testWidgets('暗黑 3 以战网昵称为标题', (tester) async {
      await pump(
        tester,
        NgaHtml(NgaContentParser.parse('[cnd3armory 昵称#57 109]')),
      );
      expect(find.text('昵称#57'), findsOneWidget);
      expect(find.text('暗黑破坏神 III · 国服 · 角色 109'), findsOneWidget);
    });

    testWidgets('没有数据与请求失败都保留角色名', (tester) async {
      await pump(
        tester,
        card(({required region, required realm, required name}) async => null),
      );
      await tester.pump();
      expect(find.text('没有这个角色的数据'), findsOneWidget);

      await pump(
        tester,
        card(
          name: '另一个',
          ({required region, required realm, required name}) async =>
              throw DioException(requestOptions: RequestOptions()),
        ),
      );
      await tester.pump();
      expect(find.text('另一个'), findsOneWidget);
      expect(find.text('读取失败'), findsOneWidget);
    });
  });
}
