import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/collapse_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/nga_crypt.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/widget_test_helpers.dart';

final _theme = ThemeBuilder.buildLightTheme(Colors.brown);

Future<void> _pumpHtml(
  WidgetTester tester,
  String html, {
  ThemeData? theme,
}) async {
  await pumpContent(tester, NgaHtml(html), theme: theme ?? _theme);
  await tester.pump();
}

/// 找到包含 [text] 的 TextSpan，并返回沿 span 树继承后的最终样式。
TextStyle? _styleOf(WidgetTester tester, String text) {
  TextStyle? found;
  void visit(InlineSpan span, TextStyle? inherited) {
    final style = inherited?.merge(span.style) ?? span.style;
    if (span is TextSpan) {
      if (found == null && (span.text ?? '').contains(text)) found = style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }
  }

  for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
    visit(richText.text, null);
  }
  return found;
}

Finder _richText(String text, {bool skipOffstage = true}) =>
    find.textContaining(text, findRichText: true, skipOffstage: skipOffstage);

void main() {
  testWidgets('方括号文字里的图片和颜色正常渲染，不显示 HTML 源码', (tester) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse(
        '[Boss 第一阶段<br/>[color=red]躲开[/color][img]./mon_1/a.jpg[/img]<br/>注意[1]点',
      ),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(_richText('[Boss 第一阶段'), findsOneWidget);
    expect(_styleOf(tester, '躲开')?.color, isNot(_styleOf(tester, '注意')?.color));
    expect(_richText('<'), findsNothing);
  });

  group('nga_quote', () {
    testWidgets('renders header and quoted body', (tester) async {
      await _pumpHtml(
        tester,
        "<nga_quote pid='875718629' tid='47217372' uid='66738726' "
        "author='golcore' floor='3' date='2026-07-20 00:43'>"
        '被引用的<b>原文</b></nga_quote>正文',
      );

      expect(find.byIcon(Icons.format_quote), findsOneWidget);
      expect(find.byType(UsernameText), findsOneWidget);
      expect(_richText('2026-07-20 00:43'), findsOneWidget);
      expect(_richText('被引用的'), findsOneWidget);
      expect(_styleOf(tester, '原文')?.fontWeight, FontWeight.bold);
      expect(find.byType(Divider), findsOneWidget);
      expect(_richText('正文'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('omits body section when quote is empty', (tester) async {
      await _pumpHtml(
        tester,
        "<nga_quote pid='1' author='golcore'></nga_quote>",
      );

      expect(find.byIcon(Icons.format_quote), findsOneWidget);
      expect(find.byType(Divider), findsNothing);
    });

    for (final (snippet, reply) in [
      (
        '原文[img]./mon_200001/01/a.jpg[/i',
        '[img]./mon_200001/01/reply.jpg[/img]',
      ),
      ('[list][*]原文', ''),
      ('[table][tr][td]原文', ''),
    ]) {
      testWidgets('reply stays outside truncated $snippet', (tester) async {
        await _pumpHtml(
          tester,
          NgaContentParser.parse(
            '[b]Reply to [pid=2,1,1]Reply[/pid] Post by '
            '[uid=3]示例用户[/uid] (2000-01-01 00:00)[/b]<br/>'
            '正文开始<br/>$reply<br/>正文结束',
            quoteBodyByPid: {2: snippet},
          ),
        );
        final card = find.byWidget(
          tester
              .element(find.byIcon(Icons.format_quote))
              .findAncestorWidgetOfExactType<Material>()!,
        );
        expect(
          find.descendant(of: card, matching: _richText('原文')),
          findsOneWidget,
        );
        for (final text in ['正文开始', '正文结束']) {
          expect(_richText(text), findsOneWidget);
          expect(
            find.descendant(of: card, matching: _richText(text)),
            findsNothing,
          );
        }
      });
    }

    testWidgets('parser output keeps quote card for Reply to', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '[quote][pid=875718629,47217372,1]Reply[/pid] [b]Post by '
          '[uid=66738726]golcore[/uid] (2026-07-20 00:43):[/b]<br/><br/>'
          '原文内容[/quote]回复',
        ),
      );

      expect(find.byIcon(Icons.format_quote), findsOneWidget);
      expect(_richText('原文内容'), findsOneWidget);
    });
  });

  group('nga_dice', () {
    testWidgets('renders official ROLL format in a block card', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '前文[dice]3d1+5[/dice]后文',
          authorId: 100,
          tid: 200,
          pid: 300,
        ),
      );

      expect(find.byIcon(Icons.casino_outlined), findsOneWidget);
      expect(_richText('ROLL : 3d1+5=d1(1)+d1(1)+d1(1)+5=8'), findsOneWidget);
      expect(_styleOf(tester, 'ROLL : 3d1+5')?.fontWeight, FontWeight.w600);
      expect(_styleOf(tester, '8')?.fontWeight, FontWeight.w700);
      expect(_styleOf(tester, '8')?.color, _theme.colorScheme.primary);
      expect(_richText('前文'), findsOneWidget);
      expect(_richText('后文'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders error styling for out-of-limit roll', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '[dice]11d6[/dice]',
          authorId: 100,
          tid: 200,
          pid: 300,
        ),
      );

      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(_richText('ROLL : 11d6=OUT OF LIMIT=ERROR'), findsOneWidget);
      expect(
        _styleOf(tester, 'OUT OF LIMIT')?.color,
        _theme.colorScheme.onErrorContainer,
      );
      expect(
        _styleOf(tester, 'ERROR')?.color,
        _theme.colorScheme.onErrorContainer,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('shrink-wraps short rolls and wraps long rolls', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                child: NgaHtml(
                  NgaContentParser.parse(
                    '[dice]d100[/dice][dice]10d100+10d1000[/dice]',
                    authorId: 100,
                    tid: 200,
                    pid: 300,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final cardFinder = find.descendant(
        of: find.byType(NgaHtml),
        matching: find.byType(Material),
      );
      expect(cardFinder, findsNWidgets(2));
      final shortSize = tester.getSize(cardFinder.first);
      final longSize = tester.getSize(cardFinder.last);
      expect(shortSize.width, lessThan(400));
      expect(longSize.width, closeTo(600, 1));
      expect(longSize.height, greaterThan(shortSize.height));
      expect(tester.takeException(), isNull);
    });

    testWidgets('inherits textStyle fontSize and textDecoration', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: NgaHtml(
              NgaContentParser.parse(
                '[dice]2d1[/dice]',
                authorId: 100,
                tid: 200,
                pid: 300,
              ),
              textStyle: const TextStyle(
                fontSize: 20,
                decoration: TextDecoration.lineThrough,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final style = _styleOf(tester, 'ROLL : 2d1');
      expect(style?.fontSize, 20);
      expect(style?.decoration, TextDecoration.lineThrough);
    });
  });

  group('album', () {
    testWidgets('wraps images in a titled card', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '[album=旅行相册][url]https://img.nga.178.com/attachments/a.jpg[/url]'
          '[url]https://img.nga.178.com/attachments/b.jpg[/url][/album]',
        ),
      );

      expect(find.text('旅行相册'), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back to default title', (tester) async {
      await _pumpHtml(tester, "<album title=' '>内容</album>");

      expect(find.text('相册'), findsOneWidget);
      expect(_richText('内容'), findsOneWidget);
    });
  });

  group('collapse', () {
    testWidgets('is collapsed by default and expands on tap', (tester) async {
      await _pumpHtml(tester, "<collapse title='剧透'>隐藏内容</collapse>");

      expect(find.byType(CollapseWidget), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CollapseWidget),
          matching: find.byIcon(Icons.add),
        ),
        findsOneWidget,
      );
      expect(find.text('剧透'), findsOneWidget);
      expect(_richText('隐藏内容'), findsNothing);

      await tester.tap(find.text('剧透'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(CollapseWidget),
          matching: find.byIcon(Icons.remove),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(_richText('隐藏内容')).height, greaterThan(0));
    });

    testWidgets('dice stay hidden before expansion and after closing', (
      tester,
    ) async {
      // Issue #81，原帖第 11 楼首个折叠块及紧随其后的正文。
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '[collapse]<br/>肉：[dice]2d3+1[/dice] <br/>意：[dice]2d3+1[/dice] '
          '<br/>灵：1<br/>亲：[dice]1d3+1[/dice]<br/>幸运 [dice]3d6[/dice] '
          '<br/> [/collapse]  <br/><br/>角色卡',
          authorId: 66649539,
          tid: 47748663,
          pid: 885122171,
        ),
      );

      final dice = find.byIcon(Icons.casino_outlined);
      expect(dice, findsNothing);
      final after = _richText('角色卡');
      final collapsedY = tester.getTopLeft(after).dy;

      await tester.tap(find.text('点击展开'));
      await tester.pumpAndSettle();
      expect(dice, findsNWidgets(4));
      expect(_richText('ROLL : '), findsNWidgets(4));
      expect(
        tester.getTopLeft(after).dy,
        greaterThan(tester.getBottomLeft(dice.last).dy),
      );

      await tester.tap(find.text('点击收起'));
      await tester.pumpAndSettle();
      expect(dice, findsNothing);
      expect(tester.getTopLeft(after).dy, collapsedY);
    });

    testWidgets('untitled collapse omits trailing colon', (tester) async {
      await _pumpHtml(tester, '<collapse>内容</collapse>');

      expect(find.text('点击展开'), findsOneWidget);
    });

    testWidgets('mounts child only while expanded and unmounts on collapse', (
      tester,
    ) async {
      var mountCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: CollapseWidget.fromNodes(
              title: '懒加载',
              child: _MountProbe(onInit: () => mountCount++),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(mountCount, 0);
      expect(find.byType(_MountProbe, skipOffstage: false), findsNothing);

      await tester.tap(find.text('懒加载'));
      await tester.pumpAndSettle();
      expect(mountCount, 1);
      expect(find.byType(_MountProbe), findsOneWidget);

      await tester.tap(find.text('懒加载'));
      await tester.pumpAndSettle();
      expect(find.byType(_MountProbe, skipOffstage: false), findsNothing);

      await tester.tap(find.text('懒加载'));
      await tester.pumpAndSettle();
      expect(mountCount, 2);
      expect(find.byType(_MountProbe), findsOneWidget);
    });

    testWidgets(
      'collapsed block does not hijack SelectionArea selection of following blocks',
      (tester) async {
        // 回归 Issue #115：上方折叠块展开后收起，长按下方折叠块标题或展开正文时，
        // 不应被上方隐藏文本截获；全选也不应包含已收起折叠块内的隐藏文本。
        final tallLines = List.generate(
          16,
          (i) => 'ALPHA_HIDDEN_LINE_$i',
        ).join('<br/>');
        final html =
            "<collapse title='上折叠'>$tallLines</collapse>"
            "<collapse title='下折叠'>BETA_VISIBLE_BODY</collapse>";
        var selectedText = '';

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: _theme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SelectionArea(
                    onSelectionChanged: (content) {
                      selectedText = content?.plainText ?? '';
                    },
                    child: NgaHtml(html, storageScope: ('issue_115', 1, 1)),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 展开再收起上方包含多行内容的折叠块。
        await tester.tap(find.text('上折叠'));
        await tester.pumpAndSettle();
        expect(_richText('ALPHA_HIDDEN_LINE_0'), findsOneWidget);

        await tester.tap(find.text('上折叠'));
        await tester.pumpAndSettle();
        expect(
          _richText('ALPHA_HIDDEN_LINE_0', skipOffstage: false),
          findsNothing,
        );

        // 长按下方折叠块标题文字区域，应选中标题本身，而非上方折叠块隐藏正文。
        await tester.longPressAt(
          tester.getTopLeft(find.text('下折叠')) + const Offset(12, 10),
        );
        await tester.pumpAndSettle();
        expect(selectedText, isNotEmpty);
        expect(selectedText, isNot(contains('ALPHA')));
        expect('下折叠', contains(selectedText.trim()));

        // 清除选区后展开下方折叠块，再长按其内部文本，应选中自身内容。
        final regionState = tester.state<SelectableRegionState>(
          find.byType(SelectableRegion),
        );
        regionState.clearSelection();
        await tester.pumpAndSettle();

        await tester.tap(find.text('下折叠'));
        await tester.pumpAndSettle();
        selectedText = '';

        await tester.longPress(_richText('BETA_VISIBLE_BODY'));
        await tester.pumpAndSettle();
        expect(selectedText, contains('BETA'));
        expect(selectedText, isNot(contains('ALPHA')));

        // 全选时应包含已展开的下方正文，且不包含已收起的上方隐藏文本。
        regionState.selectAll();
        await tester.pumpAndSettle();
        expect(selectedText, contains('BETA_VISIBLE_BODY'));
        expect(selectedText, isNot(contains('ALPHA_HIDDEN_LINE')));
      },
    );

    testWidgets(
      'restores expanded state after ListView item is recycled while keeping untouched collapses lazy',
      (tester) async {
        var untouchedMountCount = 0;

        final controller = await pumpRecyclableTestList(
          tester,
          height: 300,
          theme: _theme,
          leadingItems: [
            (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const NgaHtml(
                  "<collapse title='折叠A'>内容A</collapse>"
                  "<collapse title='折叠B'>内容B</collapse>",
                  storageScope: ('test_floor', 1, 100),
                ),
                CollapseWidget.fromNodes(
                  title: '未展开探针',
                  storageKey: ('test_probe', 1, 100),
                  child: _MountProbe(onInit: () => untouchedMountCount++),
                ),
              ],
            ),
          ],
        );

        // 仅展开折叠 A，折叠 B 与探针保持收起。
        await tester.tap(find.text('折叠A'));
        await tester.pumpAndSettle();
        expect(_richText('内容A'), findsOneWidget);
        expect(_richText('内容B'), findsNothing);
        expect(untouchedMountCount, 0);

        // 滚到列表底部将第 0 项完全回收出树，再滚回顶部：折叠 A 保持展开，折叠 B 仍收起，探针依然未被预挂载。
        await recycleTestListToBottomAndBack(
          tester,
          controller,
          whileRecycled: () =>
              expect(find.byType(CollapseWidget), findsNothing),
        );
        expect(find.text('折叠A'), findsOneWidget);
        expect(_richText('内容A'), findsOneWidget);
        expect(find.text('折叠B'), findsOneWidget);
        expect(_richText('内容B'), findsNothing);
        expect(untouchedMountCount, 0);

        // 手动收起折叠 A 后再次回收滚回：保持收起状态。
        await tester.tap(find.text('折叠A'));
        await tester.pumpAndSettle();
        await recycleTestListToBottomAndBack(tester, controller);
        expect(find.text('折叠A'), findsOneWidget);
        expect(_richText('内容A'), findsNothing);
      },
    );

    testWidgets(
      'restores manual [img0], decrypted [crypt], and horizontal table scroll offset across ListView recycling',
      (tester) async {
        final cipher = NgaCrypt.encrypt('secret', '这是解密后的密文内容');
        final cells = List.generate(12, (i) => '<td>宽表格单元格_$i</td>').join();
        final html =
            "${NgaContentParser.parse('[img0]./mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg[/img]')}"
            "${NgaContentParser.parse('[crypt]$cipher[/crypt]', tid: 9, pid: 88)}"
            '<table><tbody><tr>$cells</tr></tbody></table>';

        final controller = await pumpRecyclableTestList(
          tester,
          width: 360,
          height: 600,
          theme: _theme,
          leadingItems: [
            (_) => NgaHtml(
              html,
              horizontalPadding: 16,
              storageScope: ('recycle_combo', 9, 88),
            ),
          ],
        );

        // 1) 点开 [img0] 手动展图
        expect(find.text('显示图片 (64K)'), findsOneWidget);
        await tester.tap(find.text('显示图片 (64K)'));
        await tester.pump();
        expect(find.byType(CachedNetworkImage), findsOneWidget);

        // 2) 解密 [crypt] 加密块
        await tester.enterText(find.byType(TextField), 'secret');
        await tester.tap(find.text('确认'));
        await tester.pump();
        expect(_richText('这是解密后的密文内容'), findsOneWidget);

        // 3) 横向滚动宽表格
        final hScrollFinder = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        await tester.drag(hScrollFinder, const Offset(-200, 0));
        await tester.pump();
        final scrollableState = tester.state<ScrollableState>(
          find.descendant(of: hScrollFinder, matching: find.byType(Scrollable)),
        );
        final savedOffset = scrollableState.position.pixels;
        expect(savedOffset, greaterThan(0));

        // 滚到底部彻底回收第 0 项，再滚回顶部
        await recycleTestListToBottomAndBack(
          tester,
          controller,
          settle: false,
          whileRecycled: () => expect(find.byType(NgaHtml), findsNothing),
        );

        // 验证三项状态均完整恢复
        expect(find.text('显示图片 (64K)'), findsNothing);
        expect(find.byType(CachedNetworkImage), findsOneWidget);
        expect(_richText('这是解密后的密文内容'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        final restoredScrollable = tester.state<ScrollableState>(
          find.descendant(of: hScrollFinder, matching: find.byType(Scrollable)),
        );
        expect(restoredScrollable.position.pixels, closeTo(savedOffset, 0.5));

        // 点击「重新输入密码」后回收再滚回：不再自动恢复已解密正文
        await tester.tap(find.text('重新输入密码'));
        await tester.pump();
        await recycleTestListToBottomAndBack(tester, controller, settle: false);
        expect(find.byType(TextField), findsOneWidget);
        expect(_richText('这是解密后的密文内容'), findsNothing);
      },
    );
  });

  group('table bleed renderMode caching', () {
    testWidgets(
      'preserves HtmlWidget cache across parent rebuilds for table content',
      (tester) async {
        const html =
            '<table><tbody><tr><td>单元格</td></tr></tbody></table>'
            '<collapse title="表外折叠">隐藏文本</collapse>';
        final tick = ValueNotifier<int>(0);
        addTearDown(tick.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: _theme,
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: tick,
                builder: (_, _, _) =>
                    const NgaHtml(html, horizontalPadding: 16),
              ),
            ),
          ),
        );
        await tester.pump();

        final firstRenderMode = tester
            .widget<HtmlWidget>(find.byType(HtmlWidget))
            .renderMode;

        // 展开同楼层折叠块，再触发外层重建：若缓存未失效，renderMode 相等且折叠块保持展开态。
        await tester.tap(find.text('表外折叠'));
        await tester.pumpAndSettle();
        expect(_richText('隐藏文本'), findsOneWidget);

        tick.value = 1;
        await tester.pumpAndSettle();

        final secondRenderMode = tester
            .widget<HtmlWidget>(find.byType(HtmlWidget))
            .renderMode;
        expect(secondRenderMode, equals(firstRenderMode));
        expect(_richText('隐藏文本'), findsOneWidget);
      },
    );

    testWidgets(
      'horizontal table scrolling inside EasyRefresh uses isolated physics and never triggers refresh/load',
      (tester) async {
        var refreshCount = 0;
        var loadCount = 0;
        final cells = List.generate(10, (i) => '<td>超宽表格列内容_$i</td>').join();
        final html = '<table><tbody><tr>$cells</tr></tbody></table>';

        await tester.pumpWidget(
          MaterialApp(
            theme: _theme,
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 600,
                child: EasyRefresh(
                  triggerAxis: Axis.vertical,
                  onRefresh: () async {
                    refreshCount++;
                  },
                  onLoad: () async {
                    loadCount++;
                  },
                  child: ListView(
                    children: [NgaHtml(html, horizontalPadding: 16)],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final horizontalScrollFinder = find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        );
        expect(horizontalScrollFinder, findsOneWidget);
        final scrollView = tester.widget<SingleChildScrollView>(
          horizontalScrollFinder,
        );
        expect(scrollView.physics, isA<ClampingScrollPhysics>());

        // 先向右越界拖动，再大幅向左越界拖动，均不得触发外层 EasyRefresh 的刷新或加载。
        await tester.drag(horizontalScrollFinder, const Offset(200, 0));
        await tester.pumpAndSettle();
        await tester.drag(horizontalScrollFinder, const Offset(-800, 0));
        await tester.pumpAndSettle();
        await tester.drag(horizontalScrollFinder, const Offset(-400, 0));
        await tester.pumpAndSettle();

        expect(refreshCount, 0);
        expect(loadCount, 0);
      },
    );
  });

  testWidgets('[@用户] 加粗且没有下划线，其他链接仍有下划线', (tester) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse('[@3355501] [@张三] [url=https://a.com]普通链接[/url]'),
    );

    for (final text in ['[@3355501]', '[@张三]']) {
      final style = _styleOf(tester, text);
      expect(style?.fontWeight, FontWeight.bold);
      expect(style?.decoration, TextDecoration.none);
      expect(style?.color, _styleOf(tester, '普通链接')?.color);
    }
    expect(_styleOf(tester, '普通链接')?.decoration, TextDecoration.underline);
  });

  group('nga_dict', () {
    testWidgets('term is styled as primary dotted underline', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse('前[size=150%][dict][SCP-087]楼梯[/dict][/size]后'),
      );

      final style = _styleOf(tester, 'SCP-087');
      final primary = _theme.colorScheme.primary;
      expect(style?.color, primary);
      expect(style?.decoration, TextDecoration.underline);
      expect(style?.decorationStyle, TextDecorationStyle.dotted);
      expect(style?.decorationColor, primary);
      // 继承外层 [size] 的字号
      final outer = _styleOf(tester, '前')!.fontSize!;
      expect(style!.fontSize, closeTo(outer * 1.5, 0.01));
      expect(dictionaryTermTargets, findsOneWidget);
      expect(
        tester.widget<Semantics>(dictionaryTermTargets).properties.label,
        'SCP-087',
      );
    });

    testWidgets('注释里的代码块和尖括号原样显示', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '[dict][词条]若 a &lt;b&gt; c 且 &amp;lt;[code=js]if (x &lt; 1) a[/code]完[/dict]后文',
        ),
      );
      expect(_richText("'>"), findsNothing);
      expect(_richText('if (x'), findsNothing);

      await tester.tap(_richText('词条'));
      await tester.pumpAndSettle();

      expect(_richText('若 a <b> c 且 &lt;'), findsOneWidget);
      expect(_richText('if (x < 1) a'), findsOneWidget);
      expect(_richText('完'), findsOneWidget);
    });

    testWidgets('tapping term shows definition dialog', (tester) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse('[dict][SCP-087]一座[b]向下[/b]延伸的楼梯[/dict]'),
      );

      await tester.tap(_richText('SCP-087'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(_richText('延伸的楼梯'), findsOneWidget);
      expect(_styleOf(tester, '向下')?.fontWeight, FontWeight.bold);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('missing definition renders plain term', (tester) async {
      await _pumpHtml(tester, "<nga_dict term='词' definition=''>词</nga_dict>");

      expect(_richText('词'), findsOneWidget);
      expect(dictionaryTermTargets, findsNothing);
    });
  });

  group('nga_emoticon', () {
    testWidgets('renders inline image at its original height', (tester) async {
      await _pumpHtml(
        tester,
        "前<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
        " height='60' descent='12'></nga_emoticon>后",
      );

      final inline = tester.widget<InlineCustomWidget>(
        find.byType(InlineCustomWidget),
      );
      expect(inline.alignment, PlaceholderAlignment.baseline);
      expect(
        tester.widget<EmoticonBaseline>(find.byType(EmoticonBaseline)).descent,
        12,
      );
      final image = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(image.width, isNull);
      expect(image.height, 60);
      expect(image.imageUrl, endsWith('ac0.png'));
      expect(_richText('前'), findsOneWidget);
    });

    testWidgets('loading placeholder keeps final height and baseline', (
      tester,
    ) async {
      await _pumpHtml(
        tester,
        "前<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
        " height='60' descent='12'></nga_emoticon>后",
      );

      // 图片尚未加载：占位是高 60 的正方形（另加左右各 2 的间距），
      // 没有文字基线，按「高度 - descent」对齐，与加载完成后一致。
      final baseline = find.byType(EmoticonBaseline);
      expect(tester.getSize(baseline), const Size(64, 60));
      final box = tester.renderObject<RenderBox>(baseline);
      expect(box.getDryBaseline(box.constraints, TextBaseline.alphabetic), 48);
      expect(find.text('[表情]'), findsNothing);
    });

    testWidgets('missing src falls back to placeholder text', (tester) async {
      await _pumpHtml(tester, '<nga_emoticon></nga_emoticon>');

      expect(find.byType(Image), findsNothing);
      expect(find.text('[表情]'), findsOneWidget);
    });

    testWidgets(
      'uses actual devicePixelRatio for emoticon memCacheHeight and skips GIFs',
      (tester) async {
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(size: Size(400, 800), devicePixelRatio: 1.5),
            child: MaterialApp(
              home: Scaffold(
                body: NgaHtml(
                  "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
                  " height='60' descent='12'></nga_emoticon>"
                  "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/smile.gif'"
                  " height='19' descent='4'></nga_emoticon>",
                ),
              ),
            ),
          ),
        );

        final images = tester
            .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .toList();
        expect(images, hasLength(2));
        expect(images[0].memCacheHeight, 90);
        expect(images[1].memCacheHeight, isNull);
      },
    );

    testWidgets('omits emoticon memCacheHeight when factory has no DPR', (
      tester,
    ) async {
      final factory = NgaHtmlWidgetFactory();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HtmlWidget(
              "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
              " height='60' descent='12'></nga_emoticon>",
              factoryBuilder: () => factory,
            ),
          ),
        ),
      );

      final image = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(image.memCacheHeight, isNull);
    });

    Future<void> pumpBaselineRow(WidgetTester tester, List<Widget> children) {
      return tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: children,
            ),
          ),
        ),
      );
    }

    testWidgets('image bottom sinks descent below the baseline', (
      tester,
    ) async {
      await pumpBaselineRow(tester, const [
        EmoticonBaseline(
          descent: 0,
          child: SizedBox(key: Key('flush'), width: 10, height: 60),
        ),
        EmoticonBaseline(
          descent: 12,
          child: SizedBox(key: Key('sunk'), width: 10, height: 60),
        ),
      ]);

      final flush = tester.getBottomLeft(find.byKey(const Key('flush')));
      final sunk = tester.getBottomLeft(find.byKey(const Key('sunk')));
      expect(sunk.dy - flush.dy, 12);
    });

    testWidgets('child with its own baseline keeps it', (tester) async {
      await pumpBaselineRow(tester, const [
        Text('字', key: Key('plain')),
        EmoticonBaseline(descent: 12, child: Text('字', key: Key('wrapped'))),
      ]);

      expect(
        tester.getTopLeft(find.byKey(const Key('wrapped'))).dy,
        tester.getTopLeft(find.byKey(const Key('plain'))).dy,
      );
    });
  });

  testWidgets('====== renders a 1px divider line', (tester) async {
    await _pumpHtml(tester, NgaContentParser.parse('上<br/>======<br/>下'));

    final borders = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.border)
        .whereType<Border>()
        .where((b) => b.top.width == 1);
    expect(borders, hasLength(1));
    expect(borders.single.top.color, _theme.colorScheme.outlineVariant);
  });

  testWidgets('table renders cells with borders', (tester) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse(
        '[table][tr][td]A[/td][td]B[/td][/tr]'
        '[tr][td colspan=2]合并[/td][/tr][/table]',
      ),
    );

    expect(find.byType(HtmlTable), findsOneWidget);
    for (final text in ['A', 'B', '合并']) {
      expect(_richText(text), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('table background also covers missing cells', (tester) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse(
        '[table][tr][td]${'宽' * 80}[/td][td][table][tr][td]${'w' * 80}[/td][/tr]'
        '[/table][/td][/tr][tr][td]缺一格[/td][/tr][/table]',
      ),
    );

    final color = _theme.colorScheme.surfaceContainerLowest.withValues(
      alpha: 0.6,
    );
    final backgrounds = find.byWidgetPredicate(
      (w) =>
          w is ColoredBox && w.color == color ||
          w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == color,
    );
    List<Rect> rects(Finder finder) => [
      for (var i = 0; i < finder.evaluate().length; i++)
        tester.getRect(finder.at(i)),
    ];
    expect(rects(backgrounds), rects(find.byType(HtmlTable)));
  });

  testWidgets('td width hint does not squeeze cell text', (tester) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse(
        '[table][tr][td20]二十宽度[/td][td]x[/td][/tr][/table]',
      ),
    );

    expect(
      tester.getSize(_richText('二十宽度')).height,
      tester.getSize(_richText('x')).height,
    );
  });

  // 宽度规则取自网页版 js_bbscode_core.js 的 tagTable / tagTd；测试画布宽 800。
  group('table width', () {
    double tableWidth(WidgetTester tester) =>
        tester.getSize(find.byType(HtmlTable).first).width;

    /// 单元格左边缘（文字左边缘减去 8px 内边距）。
    double cellLeft(WidgetTester tester, String text) =>
        tester.getTopLeft(_richText(text).last).dx - 8;

    Future<void> pumpTable(WidgetTester tester, String ubb) =>
        _pumpHtml(tester, NgaContentParser.parse(ubb));

    testWidgets('fills the line, longer columns get more', (tester) async {
      await pumpTable(
        tester,
        '[table][tr][td top]甲[/td][td]乙乙乙乙[/td][td]丙[/td][/tr][/table]',
      );

      expect(tableWidth(tester), closeTo(800, 1));
      final second = cellLeft(tester, '乙乙乙乙');
      final third = cellLeft(tester, '丙');
      expect(third - second, greaterThan(second * 1.5));
      expect(800 - third, closeTo(second, 3));
      expect(tester.takeException(), isNull);
    });

    for (final (options, width) in [
      ('60', 480.0),
      (' 60', 480.0),
      (' width=50', 400.0),
      (' noborder', 800.0),
      (' 100', 800.0),
    ]) {
      testWidgets('[table$options] is $width wide', (tester) async {
        await pumpTable(tester, '[table$options][tr][td]甲[/td][/tr][/table]');
        expect(tableWidth(tester), closeTo(width, 2));
      });
    }

    for (final options in [' width=auto', ' 300']) {
      testWidgets('[table$options] fits its content', (tester) async {
        await pumpTable(tester, '[table$options][tr][td]甲[/td][/tr][/table]');
        expect(tableWidth(tester), lessThan(60));
      });
    }

    testWidgets('columns follow the width of their cells', (tester) async {
      await pumpTable(
        tester,
        '[table][tr][td20]甲[/td][td 30]乙[/td][td width=50]丙[/td][/tr]'
        '[/table]',
      );
      expect(cellLeft(tester, '乙'), closeTo(160, 3));
      expect(cellLeft(tester, '丙'), closeTo(400, 3));

      await pumpTable(
        tester,
        '[table][tr][td20]丁[/td][td]戊戊戊戊[/td][/tr][/table]',
      );
      expect(cellLeft(tester, '戊戊戊戊'), closeTo(160, 3));
    });

    testWidgets('merged cells keep the grid aligned', (tester) async {
      await pumpTable(
        tester,
        '[table][tr][td colspan=2]合并[/td][td rowspan=2]右[/td][/tr]'
        '[tr][td]甲[/td][td]乙[/td][/tr][/table]',
      );
      expect(tableWidth(tester), closeTo(800, 2));
      expect(cellLeft(tester, '合并'), closeTo(cellLeft(tester, '甲'), 1));
      expect(cellLeft(tester, '右'), greaterThan(cellLeft(tester, '乙')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a column covered only by merged cells still stretches', (
      tester,
    ) async {
      await pumpTable(
        tester,
        '[table 60][tr][td colspan=2]合并[/td][td]右[/td][/tr][/table]',
      );
      expect(tableWidth(tester), closeTo(480, 2));
      expect(cellLeft(tester, '右'), inInclusiveRange(240, 400));
    });

    testWidgets('a nested table does not squeeze the outer columns', (
      tester,
    ) async {
      await pumpTable(
        tester,
        '[table][tr][td][table][tr][td]内[/td][/tr][/table][/td]'
        '[td]外外外外外外[/td][/tr][/table]',
      );
      expect(tableWidth(tester), closeTo(800, 1));
      expect(cellLeft(tester, '外外外外外外'), lessThan(400));
    });

    // 结构取自 issue #160 的楼层：人物卡用两层嵌套表格排版。
    group('nested tables on a phone', () {
      const lineWidth = 370.0;
      const attributes =
          '[table][tr th][td]属性[/td][td]等级[/td][td]加值[/td][/tr]'
          '[tr][td]力量[/td][td]16[/td][td]+3[/td][/tr][/table]';
      const skills =
          '[table][tr th][td]熟练[/td][td]专长[/td][/tr]'
          '[tr][td]历史[/td][td]剑术[/td][/tr][/table]';
      const card =
          '[table][tr][td][table]'
          '[tr][td]背景: 贵族[/td][td]种族: 人类[/td][/tr]'
          '[tr][td]$attributes[/td][td]$skills[/td][/tr]'
          '[/table][/td][td][table][tr][td]护甲数值[/td][td]________[/td][/tr]'
          '[/table][/td][/tr]'
          '[tr][td]特性是一段比较长的说明文字，应该在这一列里换行，'
          '而不是把整张表格撑到很宽[/td][/tr][/table]';

      void usePhone(WidgetTester tester) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(lineWidth, 800);
        addTearDown(tester.view.reset);
      }

      final horizontalScrollables = find.descendant(
        of: find.byType(NgaHtml),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axis == Axis.horizontal,
        ),
      );

      /// 横向滚动区域可滚动的距离，最外层在前。
      List<double> scrollExtents(WidgetTester tester) => [
        for (final state in tester.stateList<ScrollableState>(
          horizontalScrollables,
        ))
          state.position.maxScrollExtent,
      ];

      double lineHeight(WidgetTester tester, String text) =>
          tester.getSize(_richText(text)).height;

      testWidgets('only the outermost table scrolls', (tester) async {
        usePhone(tester);
        await pumpTable(tester, card);

        final [outer, ...nested] = scrollExtents(tester);
        expect(outer, greaterThan(0));
        expect(nested, everyElement(0));
        for (final text in ['属性', '加值', '专长', '背景: 贵族', '种族: 人类']) {
          expect(lineHeight(tester, text), lineHeight(tester, '等级'));
        }
        final before = tester.getTopLeft(_richText('加值')).dx;
        await tester.drag(_richText('加值'), const Offset(-60, 0));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(_richText('加值')).dx, lessThan(before));
        expect(tester.takeException(), isNull);
      });

      testWidgets('columns are laid out on a 60em canvas', (tester) async {
        usePhone(tester);
        await pumpTable(
          tester,
          '[table][tr][td][table][tr][td50]甲[/td][td50]乙乙乙[/td][/tr][/table]'
          '[/td][td]右[/td][/tr][tr][td]${'长文字' * 12}[/td][/tr][/table]',
        );
        // 36 个字不换行，把第一列撑宽；里层跟着铺开，各占一半。
        expect(lineHeight(tester, '长文字'), lineHeight(tester, '右'));
        final nested = tester.getRect(find.byType(HtmlTable).at(1));
        expect(nested.width, greaterThan(lineWidth));
        expect(
          cellLeft(tester, '乙乙乙') - nested.left,
          closeTo(nested.width / 2, 2),
        );

        await pumpTable(
          tester,
          '[table][tr][td]$skills[/td][td]${'长文字' * 66}[/td][/tr][/table]',
        );
        final fontSize = _styleOf(tester, '长文字')!.fontSize!;
        expect(tableWidth(tester), closeTo(60 * fontSize, 2));
      });

      testWidgets('a single column frame keeps the line width', (tester) async {
        usePhone(tester);
        await pumpTable(
          tester,
          '[table][tr][td]$skills[/td][/tr]'
          '[tr][td]${'长文字' * 66}[/td][/tr][/table]',
        );
        expect(scrollExtents(tester), everyElement(0));
      });

      testWidgets('fills its cell', (tester) async {
        await pumpTable(
          tester,
          '[table][tr][td]$attributes[/td][/tr]'
          '[tr][td]$skills[/td][/tr][/table]',
        );
        for (final index in [1, 2]) {
          expect(
            tester.getSize(find.byType(HtmlTable).at(index)).width,
            closeTo(tableWidth(tester) - 16, 3),
          );
        }
      });

      testWidgets('rounding errors do not steal the drag', (tester) async {
        // 默认测试字体的字宽都是整数，要用真实字体才会出现误差。
        await tester.runAsync(() async {
          final font = File(
            '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
            'material_fonts/Roboto-Regular.ttf',
          );
          final loader = FontLoader('TableRoboto')
            ..addFont(font.readAsBytes().then(ByteData.sublistView));
          await loader.load();
        });
        usePhone(tester);
        final html = NgaContentParser.parse(
          '[table][tr][td][table][tr][td]Attr[/td][td]Level[/td]'
          '[td]Bonus[/td][/tr][/table][/td][/tr]'
          '[tr][td][table][tr][td]Skilled[/td][td]Feats[/td][/tr][/table]'
          '[/td][/tr][/table]',
        );
        for (var width = 340.0; width < 420; width += 1.37) {
          tester.view.physicalSize = Size(width, 800);
          await pumpContent(
            tester,
            NgaHtml(
              html,
              textStyle: const TextStyle(
                fontFamily: 'TableRoboto',
                fontSize: 16,
              ),
            ),
            theme: _theme,
          );
          for (final state in tester.stateList<ScrollableState>(
            horizontalScrollables,
          )) {
            final position = state.position;
            expect(
              position.physics.shouldAcceptUserOffset(position),
              isFalse,
              reason: 'width $width, extent ${position.maxScrollExtent}',
            );
          }
        }
      });

      testWidgets('long text still wraps inside the line', (tester) async {
        usePhone(tester);
        await pumpTable(
          tester,
          '[table][tr][td][table][tr][td]${'长文字' * 60}[/td][/tr][/table]'
          '[/td][/tr][/table]',
        );
        expect(scrollExtents(tester), everyElement(0));
      });

      testWidgets('text next to a nested table stays readable', (tester) async {
        usePhone(tester);
        await pumpTable(
          tester,
          '[table][tr][td]$attributes[/td][td]$skills[/td]'
          '[td]${'长文字' * 20}[/td][/tr][/table]',
        );
        expect(
          tester.getSize(_richText('长文字')).width,
          greaterThanOrEqualTo(120),
        );
        expect(scrollExtents(tester).skip(1), everyElement(0));
      });

      testWidgets('unbreakable content widens the outer table', (tester) async {
        usePhone(tester);
        await pumpTable(
          tester,
          '[table][tr][td][table][tr][td]${'w' * 60}[/td][/tr][/table]'
          '[/td][/tr][/table]',
        );
        final [outer, ...nested] = scrollExtents(tester);
        expect(outer, greaterThan(0));
        expect(nested, everyElement(0));
      });
    });

    testWidgets('long text wraps inside the line', (tester) async {
      await pumpTable(
        tester,
        '[table][tr][td]${'word ' * 200}[/td][td]短[/td][/tr][/table]',
      );
      expect(tableWidth(tester), closeTo(800, 1));
    });

    testWidgets('fits between the page margins', (tester) async {
      for (final text in ['甲', 'word ' * 200]) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: _theme,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: NgaHtml(
                    NgaContentParser.parse(
                      '[table][tr][td]$text[/td][/tr][/table]',
                    ),
                    horizontalPadding: 16,
                  ),
                ),
              ),
            ),
          ),
        );
        final rect = tester.getRect(find.byType(HtmlTable));
        expect(rect.left, 16);
        expect(rect.right, closeTo(784, 1));
      }
    });
  });

  testWidgets('link uses primary color and unknown tag stays visible', (
    tester,
  ) async {
    await _pumpHtml(
      tester,
      NgaContentParser.parse(
        '[url=https://bbs.nga.cn/read.php?tid=1]站内帖子[/url] '
        '[futuretag]原样[/futuretag]',
      ),
    );

    expect(
      tester.widget<HtmlWidget>(find.byType(HtmlWidget)).materialThemeMode,
      MaterialThemeMode.materialUi,
    );
    expect(_styleOf(tester, '站内帖子')?.color, _theme.colorScheme.primary);
    expect(_styleOf(tester, '站内帖子')?.decoration, TextDecoration.underline);
    final unknown = _styleOf(tester, '[futuretag]');
    expect(unknown, isNotNull);
    expect(unknown!.fontFamily, 'monospace');
    expect(_richText('原样'), findsOneWidget);
  });

  test('cssColor emits rgba with alpha', () {
    expect(cssColor(const Color(0x80FF0000)), 'rgba(255, 0, 0, 0.502)');
  });

  group('line break after block', () {
    Future<double> heightOf(WidgetTester tester, String ubb) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                key: key,
                children: [NgaHtml(NgaContentParser.parse(ubb))],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getSize(find.byKey(key)).height;
    }

    for (final block in [
      '[quote]q[/quote]',
      "<nga_dice original='d1' expanded='d1(1)' total='1'></nga_dice>",
      '<hr/>',
      '[collapse=t]q[/collapse]',
      '[album=t]q[/album]',
      '[align=center]q[/align]',
      '[table][tr][td]q[/td][/tr][/table]',
    ]) {
      testWidgets('first <br> after $block is swallowed', (tester) async {
        final plain = await heightOf(tester, 'a${block}b');
        expect(await heightOf(tester, 'a$block<br/>b'), plain);
        expect(await heightOf(tester, 'a$block [b]<br/>b[/b]'), plain);
        // 第二个换行仍然生效
        expect(
          await heightOf(tester, 'a$block<br/><br/>b'),
          greaterThan(plain),
        );
      });
    }

    testWidgets('line breaks between inline text are kept', (tester) async {
      expect(
        await heightOf(tester, 'a<br/><br/>b'),
        greaterThan(await heightOf(tester, 'a<br/>b')),
      );
    });
  });

  group('img sizing and manual button', () {
    String dataUriPng(int width, int height) {
      final png = img.encodePng(img.Image(width: width, height: height));
      return 'data:image/png;base64,${base64Encode(png)}';
    }

    testWidgets('[img0] renders manual button and expands image on tap', (
      tester,
    ) async {
      await _pumpHtml(
        tester,
        NgaContentParser.parse(
          '前文[img0]./mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg[/img]后文',
        ),
      );

      expect(find.text('显示图片 (64K)'), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsNothing);

      await tester.tap(find.text('显示图片 (64K)'));
      await tester.pump();

      expect(find.text('显示图片 (64K)'), findsNothing);
      final cached = tester.widget<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      );
      expect(
        cached.imageUrl,
        'https://img.nga.cn/attachments/mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '[img50] scales width to ~49.9% of container keeping aspect ratio',
      (tester) async {
        final dataUrl = dataUriPng(400, 200);
        await tester.pumpWidget(
          MaterialApp(
            theme: _theme,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  child: NgaHtml(
                    "<img src='$dataUrl' style='width: 49.9%;' />",
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        // MemoryImage / data URI 的 PNG 解码在真实线程中完成，需经 runAsync 等待首帧就绪。
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final size = tester.getSize(find.byType(Image));
        expect(size.width, closeTo(400 * 0.499, 1.0));
        expect(size.height, closeTo(size.width / 2, 1.0));
      },
    );

    testWidgets('two side-by-side [img50] images stay on the same row', (
      tester,
    ) async {
      final dataUrl = dataUriPng(200, 100);
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: NgaHtml(
                  "<img src='$dataUrl' style='width: 49.9%;' />"
                  "<img src='$dataUrl' style='width: 49.9%;' />",
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final images = find.byType(Image);
      expect(images, findsNWidgets(2));
      final first = tester.getRect(images.at(0));
      final second = tester.getRect(images.at(1));
      expect(first.top, closeTo(second.top, 1.0));
      expect(second.left, greaterThanOrEqualTo(first.right - 1.0));
    });

    testWidgets(
      'images with different intrinsic widths keep their natural sizes',
      (tester) async {
        final smallUrl = dataUriPng(60, 45);
        final thumbUrl = dataUriPng(320, 240);
        await tester.pumpWidget(
          MaterialApp(
            theme: _theme,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 400,
                  child: NgaHtml(
                    "<img src='$smallUrl' /><br/><img src='$thumbUrl' />",
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final images = find.byType(Image);
        expect(images, findsNWidgets(2));
        expect(tester.getSize(images.at(0)), const Size(60, 45));
        expect(tester.getSize(images.at(1)), const Size(320, 240));
      },
    );

    testWidgets(
      'thumbnail image renders foreground outline border while original does not',
      (tester) async {
        await _pumpHtml(
          tester,
          "<img src='https://img.nga.cn/attachments/mon_202612/18/a.jpg.thumb.jpg' />"
          "<img src='https://img.nga.cn/attachments/mon_202612/18/b.jpg' />",
        );

        final foregroundBoxes = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .where((box) => box.position == DecorationPosition.foreground)
            .toList();
        expect(foregroundBoxes.length, 1);
        expect(tester.takeException(), isNull);
      },
    );

    test('NgaHtmlWidgetFactory routes network images through CachedNetworkImageProvider with ResizeImage for non-GIFs', () {
      final factory = NgaHtmlWidgetFactory(maxImageDecodeWidth: 1280);

      final jpgProvider = factory.imageProviderFromNetwork(
        'https://img.nga.cn/attachments/mon_202612/18/photo.jpg',
      );
      expect(jpgProvider, isA<ResizeImage>());
      final resized = jpgProvider! as ResizeImage;
      expect(resized.width, 1280);
      expect(resized.height, isNull);
      expect(resized.imageProvider, isA<CachedNetworkImageProvider>());

      final gifProvider = factory.imageProviderFromNetwork(
        'https://img.nga.cn/attachments/mon_202612/18/anim.gif',
      );
      expect(gifProvider, isA<CachedNetworkImageProvider>());
      expect(factory.imageProviderFromNetwork(''), isNull);
    });
  });

  group('table layout', () {
    Future<void> pump(WidgetTester tester, String ubb) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpContent(
        tester,
        NgaHtml(NgaContentParser.parse(ubb), horizontalPadding: 16),
        theme: _theme,
      );
      expect(tester.takeException(), isNull);
    }

    testWidgets('引用、列表里有表格时，旁边的文字不多缩进', (tester) async {
      const table = '[table][tr][td]格[/td][/tr][/table]';
      await pump(
        tester,
        '[quote]甲[/quote][quote]乙<br/>$table[/quote]'
        '[list][*]丙[*]丁<br/>$table[/list]',
      );
      double left(String text) => tester.getTopLeft(_richText(text)).dx;
      expect(left('乙'), left('甲'));
      expect(left('丁'), left('丙'));
    });

    testWidgets('单元格里的长代码不挤窄旁边的列，也不撑宽表格', (tester) async {
      await pump(
        tester,
        '[table][tr][td][code]${'a' * 30}[/code][/td]'
        '[td]默认就是左侧对齐所以不用设置[/td][/tr][/table]',
      );
      final text = tester.getRect(_richText('默认就是'));
      expect(text.right, lessThanOrEqualTo(396));
      expect(text.width, greaterThan(80));
    });

    testWidgets('旁边是长代码时，短内容不换行', (tester) async {
      await pump(
        tester,
        '[table][tr][td][code]${'a' * 60}[/code][/td]'
        '[td]正文[sup]上角标[/sup][sub]下角标[/sub][/td][/tr][/table]',
      );
      // 换行时每段各占一行，左边缘相同。
      expect(
        tester.getTopLeft(_richText('下角标')).dx,
        greaterThan(tester.getTopLeft(_richText('上角标')).dx),
      );
    });

    testWidgets('上下标字号是正文的 0.7 倍', (tester) async {
      await pump(tester, '正文[sup]上[/sup][sub]下[/sub]');
      final size = _styleOf(tester, '正文')!.fontSize!;
      expect(_styleOf(tester, '上')!.fontSize, closeTo(size * 0.7, 0.01));
      expect(_styleOf(tester, '下')!.fontSize, closeTo(size * 0.7, 0.01));
    });
  });

  group('blocks inside table cells', () {
    for (final (name, theme) in [
      ('Material', _theme),
      ('Apple', _theme.copyWith(platform: TargetPlatform.iOS)),
    ]) {
      for (final (tag, block, content) in [
        ('collapse', "<collapse title='标题'>内容</collapse>", '标题'),
        (
          'nested collapse',
          "<collapse title='标题'><collapse title='内层'>内容</collapse></collapse>",
          '标题',
        ),
        ('nga_headline', '<nga_headline>内容</nga_headline>', '内容'),
        (
          'nga_headline with slides',
          '<nga_headline><nga_headline_slides><nga_headline_slide>'
              "<img src='https://a.com/1.jpg'><div>图一</div>"
              '</nga_headline_slide><nga_headline_slide>'
              "<img src='https://a.com/2.jpg'><div></div>"
              '</nga_headline_slide></nga_headline_slides>'
              '<nga_headline_item>内容</nga_headline_item></nga_headline>',
          '内容',
        ),
        (
          'nga_floats',
          '<nga_floats><nga_float side="right">右侧</nga_float>'
              '<div>内容</div><blockquote>引用</blockquote></nga_floats>',
          '内容',
        ),
        (
          'nga_achieve',
          "<nga_achieve><div class='title'>标题</div>"
              "<div>内容</div></nga_achieve>",
          '内容',
        ),
        (
          'nga_armory',
          "<nga_armory game='other' region='cn' realm='服务器' name='玩家#1'></nga_armory>",
          '玩家#1',
        ),
        (
          'nga_topic_button',
          "内容<nga_topic_button tid='1'></nga_topic_button>",
          '内容',
        ),
        (
          'nga_bilibili_button',
          "内容<nga_bilibili_button src='https://b23.tv/abc'>"
              '</nga_bilibili_button>',
          '内容',
        ),
        ('nga_crypt', "<nga_crypt data='00ff'></nga_crypt>", '输入正确的密码'),
        (
          'nga_quote',
          "<nga_quote pid='1' author='作者' date='2026-07-20 00:43'>内容</nga_quote>",
          '内容',
        ),
        (
          'nga_dice',
          "<nga_dice original='2d1' expanded='d1(1)+d1(1)' total='2'></nga_dice>",
          'ROLL',
        ),
        ('blockquote', '<blockquote>内容</blockquote>', '内容'),
        (
          'nga_audio',
          "<nga_audio src='https://a.com/a.mp3' external='1'></nga_audio>",
          '左',
        ),
        (
          'nga_video',
          "<nga_video src='https://a.com/a.mp4' external='1' mode='click'></nga_video>",
          '左',
        ),
      ]) {
        testWidgets('$tag lays out in $name', (tester) async {
          // 手机宽度，单元格只有一百多像素。
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await _pumpHtml(
            tester,
            '<table><tr><td>左</td><td>$block</td></tr></table>',
            theme: theme,
          );

          expect(tester.takeException(), isNull);
          // 静止时不应有停不下来的动画。
          await tester.pump(const Duration(seconds: 1));
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(_richText(content), findsWidgets);
        });
      }

      for (final (inner, content) in [
        (
          "<nga_video src='https://a.com/a.mp4' external='1' mode='click'></nga_video>",
          '左',
        ),
        ('<table><tr><td>内层表格</td></tr></table>', '内层表格'),
        ("<pre data-lang='lua'><code>print(1)</code></pre>", 'print(1)'),
        ("<img src='https://a.com/a.jpg' />", '左'),
      ]) {
        testWidgets('collapse with $inner expands in $name', (tester) async {
          await _pumpHtml(
            tester,
            "<table><tr><td>左</td><td><collapse title='标题'>$inner</collapse>"
            '</td></tr></table>',
            theme: theme,
          );
          await tester.tap(find.text('标题'));
          await settleFrames(tester, frames: 10);

          expect(tester.takeException(), isNull);
          expect(_richText(content), findsWidgets);
        });
      }

      for (final (label, html, titles) in [
        (
          '并排两个',
          '[table][tr][td][collapse=甲]一<br/>二[/collapse][/td]'
              '[td][collapse=乙]一<br/>二<br/>三<br/>四<br/>五<br/>末行[/collapse]'
              '[/td][/tr][/table]后文',
          ['甲', '乙'],
        ),
        (
          '旁边更高',
          '[table][tr][td][collapse=甲]一<br/>二<br/>三<br/>四<br/>五<br/>末行'
              '[/collapse][/td][td]a<br/>b<br/>c<br/>d[/td][/tr][/table]后文',
          ['甲'],
        ),
        (
          '跨行单元格',
          '[table][tr][td rowspan2][collapse=甲]一<br/>二<br/>三<br/>四<br/>末行'
              '[/collapse][/td][td]a[/td][/tr][tr][td]b[/td][/tr][/table]后文',
          ['甲'],
        ),
        (
          '按内容收缩',
          '[table width=auto][tr][td][collapse=甲]一<br/>二<br/>三<br/>四<br/>五<br/>末行'
              '[/collapse][/td][td]a<br/>b<br/>c<br/>d[/td][/tr][/table]后文',
          ['甲'],
        ),
        (
          '嵌套表格',
          '[table][tr][td][table][tr][td][collapse=甲]一<br/>二<br/>三<br/>四<br/>五<br/>末行'
              '[/collapse][/td][td]a<br/>b<br/>c<br/>d[/td][/tr][/table]'
              '[/td][/tr][/table]后文',
          ['甲'],
        ),
      ]) {
        testWidgets('表格随折叠块展开和收起改变高度，不盖住后文：$label ($name)', (tester) async {
          await _pumpHtml(tester, NgaContentParser.parse(html), theme: theme);
          final table = find.byType(HtmlTable).first;
          final collapsed = tester.getSize(table).height;
          Future<void> toggleAll() async {
            for (final title in titles) {
              await tester.tap(find.text(title));
              await tester.pumpAndSettle();
            }
          }

          await toggleAll();

          expect(tester.takeException(), isNull);
          expect(
            tester.getRect(_richText('末行')).bottom,
            lessThanOrEqualTo(tester.getRect(table).bottom),
          );
          expect(
            tester.getRect(table).bottom,
            lessThanOrEqualTo(tester.getRect(_richText('后文')).top),
          );

          await toggleAll();
          expect(tester.getSize(table).height, collapsed);
        });
      }

      testWidgets('collapse expands in a cell in $name', (tester) async {
        await _pumpHtml(
          tester,
          "<table><tr><td>左</td><td><collapse title='标题'>内容</collapse></td>"
          '</tr></table>',
          theme: theme,
        );
        await tester.tap(find.text('标题'));
        await tester.pumpAndSettle();

        expect(_richText('内容'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

class _MountProbe extends StatefulWidget {
  const _MountProbe({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_MountProbe> createState() => _MountProbeState();
}

class _MountProbeState extends State<_MountProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const Text('已挂载');
}
