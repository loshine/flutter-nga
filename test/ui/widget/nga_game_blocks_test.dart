import 'package:dio/dio.dart';
import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/ui/widget/nga_achieve_card.dart';
import 'package:flutter_nga/ui/widget/nga_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/nga_d3_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_float_layout.dart';
import 'package:flutter_nga/ui/widget/nga_headline.dart';
import 'package:flutter_nga/ui/widget/nga_hs_deck_card.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/ui/widget/nga_jn_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_lor_deck_card.dart';
import 'package:flutter_nga/ui/widget/nga_ow_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_skzy_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_wot_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_wow_armory_card.dart';
import 'package:flutter_nga/ui/widget/shrink_to_width.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test_utils/widget_test_helpers.dart';

Finder _richText(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUp(() {
    NgaContentParser.clearCache();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double width = 400,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpContent(tester, child);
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

    testWidgets('折叠块比浮动高时不会反复重排', (tester) async {
      await pump(
        tester,
        NgaHtml(NgaContentParser.parse('[l]图[/l][collapse=标题]内容[/collapse]')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('标题'));
      await tester.pumpAndSettle();
      expect(_richText('内容'), findsOneWidget);
    });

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

  testWidgets('头条标题在图片上用浅色，无图模式下用正文和链接的颜色', (tester) async {
    Color? colorOf(String text) {
      Color? color;
      tester.widget<RichText>(_richText(text)).text.visitChildren((span) {
        if (span is! TextSpan || span.text?.contains(text) != true) return true;
        color = span.style?.color;
        return false;
      });
      return color;
    }

    const ubb =
        '[headline][img]https://a.com/1.jpg[/img][hltxt]图一[/hltxt][/headline]'
        '正文[url=https://a.com]链接[/url]';
    await pump(tester, NgaHtml(NgaContentParser.parse(ubb)));
    expect(find.byType(NgaHeadlineCarousel), findsOneWidget);
    expect(colorOf('图一'), NgaHeadlineCarousel.captionColor);

    await pump(tester, NgaHtml(NgaContentParser.parse(ubb, noImg: true)));
    expect(find.byType(NgaHeadlineCarousel), findsNothing);
    expect(colorOf('图一'), colorOf('正文'));
    expect(colorOf('[图片]'), colorOf('链接'));
    expect(colorOf('链接'), isNot(colorOf('正文')));
  });

  group('armory', () {
    const card = NgaArmoryCard(
      game: 'wow',
      region: 'cn',
      realm: '服务器',
      name: '角色',
    );

    ProviderContainer containerWith(ResourceRepository repository) {
      final container = ProviderContainer(
        overrides: [resourceRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<void> pumpCard(
      WidgetTester tester,
      ProviderContainer container, {
      Widget child = card,
    }) => pump(
      tester,
      UncontrolledProviderScope(container: container, child: child),
    );

    testWidgets('读取完成后显示角色信息，再次显示不重复请求', (tester) async {
      final repository = _FakeResourceRepository(
        () async => const WowCharacter(name: '角色', level: 110, className: '法师'),
      );
      final container = containerWith(repository);
      await pumpCard(tester, container);
      expect(find.text('正在读取角色信息…'), findsOneWidget);
      await tester.pump();
      expect(_richText('[lv110 法师]'), findsOneWidget);

      await pumpCard(tester, container, child: const SizedBox());
      await tester.pump();
      await pumpCard(tester, container);
      expect(_richText('[lv110 法师]'), findsOneWidget);
      expect(repository.calls, 1);
    });

    for (final inTable in [false, true]) {
      testWidgets('按网页版布局显示魔兽世界角色${inTable ? '（表格中）' : ''}', (tester) async {
        const icon = 'https://a.com/i.jpg';
        final container = containerWith(
          _FakeResourceRepository(
            () async => WowCharacter(
              name: '角色',
              titleFormat: '『头衔』%s',
              realm: '服务器',
              guild: '公会',
              level: 110,
              race: '亡灵',
              className: '潜行者',
              classId: 4,
              spec: '敏锐',
              insetUrl: icon,
              avatarUrl: icon,
              talents: const [
                WowTalents(
                  specs: [
                    (name: '敏锐', isSelected: true),
                    (name: '刺杀', isSelected: false),
                  ],
                  icons: [(name: '天赋', url: icon, quality: null)],
                  glyphs: [(name: '雕文', url: icon, quality: null)],
                ),
              ],
              items: const [
                (name: '头盔', url: icon, quality: 4),
                (name: '', url: icon, quality: null),
              ],
              itemLevel: 935,
              achievementPoints: 20300,
              stats: const [(label: '生命', value: '4765920')],
              professions: const [(label: '附魔', value: '800', recipes: '307')],
              updatedAt: DateTime(2017, 8),
            ),
          ),
        );
        const ubb = '[cnarmory 服务器 角色]';
        await pumpCard(
          tester,
          container,
          child: NgaHtml(
            NgaContentParser.parse(
              inTable ? '[table][tr][td]$ubb[/td][td]旁[/td][/tr][/table]' : ubb,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(NgaWowArmoryCard), findsOneWidget);
        expect(
          _richText(
            '(cn) [服务器] [公会] [lv110 亡灵 敏锐 潜行者] [『头衔』角色] 数据日期 2017-08-01',
          ),
          findsOneWidget,
        );
        expect(_richText('敏锐 / 刺杀: '), findsOneWidget);
        expect(_richText('Avg lv: 935'), findsOneWidget);
        expect(_richText('生命:4765920'), findsOneWidget);
        expect(_richText('附魔:800 307'), findsOneWidget);
        expect(_richText(' 20300'), findsOneWidget);
        for (final name in ['天赋', '雕文', '头盔']) {
          expect(find.byTooltip(name), findsOneWidget);
        }
      });
    }

    for (final inTable in [false, true]) {
      testWidgets('守望先锋卡片点击展开英雄专属数据${inTable ? '（表格中）' : ''}', (tester) async {
        const icon = 'https://a.com/i.png';
        final container = containerWith(
          _FakeResourceRepository(
            () async => null,
            ow: OwArmory(
              level: 62,
              levelIconUrl: icon,
              total: const OwRecord(
                games: 417,
                playTime: '52小时',
                winRate: 50,
                onFireRate: 9,
              ),
              heroes: const [
                OwHero(
                  name: '麦克雷',
                  iconUrl: icon,
                  record: OwRecord(games: 174, playTime: '21小时', winRate: 51),
                  average: '4,658',
                  finalBlows: '10.42',
                  goldMedals: 0.5,
                  abilities: [(label: '连射消灭', value: '1,229')],
                ),
              ],
              updatedAt: DateTime(2016, 8),
            ),
          ),
        );
        const ubb = '[cnowarmory 玩家#5493]';
        await pumpCard(
          tester,
          container,
          child: NgaHtml(
            NgaContentParser.parse(
              inTable ? '[table][tr][td]$ubb[/td][td]旁[/td][/tr][/table]' : ubb,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final text in [
          '玩家#5493',
          'PC CN',
          '数据日期 2016-08-01',
          '62',
          '麦克雷',
        ]) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        for (final text in [
          '总计对战417场 共52小时',
          '胜率50% 火力全开9%',
          '对战174场',
          '共21小时',
          '胜率51%',
          '火力全开0%',
          '场均4,658',
          '击杀10.42',
          '金牌0.5',
        ]) {
          expect(_richText(text), findsOneWidget, reason: text);
        }

        expect(_richText('连射消灭1,229'), findsNothing);
        await tester.tap(find.text('麦克雷'));
        await tester.pump();
        expect(_richText('连射消灭1,229'), findsOneWidget);
        await tester.tap(find.text('麦克雷'));
        await tester.pump();
        expect(_richText('连射消灭1,229'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    for (final inTable in [false, true]) {
      testWidgets('按网页版布局显示坦克世界玩家${inTable ? '（表格中）' : ''}', (tester) async {
        const icon = 'https://a.com/i.png';
        final container = containerWith(
          _FakeResourceRepository(
            () async => null,
            wot: WotArmory(
              name: '玩家',
              clan: '军团',
              rank: '少校',
              backgroundUrl: icon,
              ratings: const [
                (label: '综合效率', description: '', value: '131'),
                (label: 'HT', description: '重型坦克', value: ''),
              ],
              tanks: const [
                WotTank(
                  rating: '117',
                  seasonBattles: '9',
                  summary: '虎王 详细数据',
                  iconUrl: icon,
                  masterUrl: icon,
                ),
                WotTank(rating: '190', seasonBattles: '3', summary: '其他坦克'),
              ],
              updatedAt: DateTime(2016, 5),
            ),
          ),
        );
        const ubb = '[cnwotarmory n 玩家]';
        await pumpCard(
          tester,
          container,
          child: NgaHtml(
            NgaContentParser.parse(
              inTable ? '[table][tr][td]$ubb[/td][td]旁[/td][/tr][/table]' : ubb,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final text in ['(cn) 北区 军团 少校 [玩家]', '综合效率 131', 'HT ']) {
          expect(_richText(text), findsOneWidget, reason: text);
        }
        for (final text in ['数据日期 2016-05-01', '117', '9', '190', '3']) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        expect(find.byTooltip('重型坦克'), findsOneWidget);

        await tester.tap(find.text('117'));
        await tester.pump();
        expect(find.text('虎王 详细数据'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 2));
      });
    }

    for (final inTable in [false, true]) {
      testWidgets('按网页版布局显示战舰少女提督${inTable ? '（表格中）' : ''}', (tester) async {
        const icon = 'https://a.com/i.png';
        const ship = JnShip(name: '胡德', iconUrl: icon);
        final container = containerWith(
          _FakeResourceRepository(
            () async => null,
            jn: JnArmory(
              name: '提督名',
              expeditions: '12',
              exercises: '34',
              secretaryUrl: icon,
              fleetRows: const [
                [
                  [ship, JnShip(name: '声望')],
                  [JnShip(name: '列克星敦')],
                ],
                [
                  [JnShip(name: '逸仙'), JnShip()],
                ],
              ],
              updatedAt: DateTime(2015, 5),
            ),
          ),
        );
        const ubb = '[jnarmory 1 10086]';
        await pumpCard(
          tester,
          container,
          child: NgaHtml(
            NgaContentParser.parse(
              inTable ? '[table][tr][td]$ubb[/td][td]旁[/td][/tr][/table]' : ubb,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          _richText('提督 [提督名] 远征12次 演习34次 [zj.p1p1game.com]'),
          findsOneWidget,
        );
        expect(find.text('数据日期 2015-05-01'), findsOneWidget);
        double top(String name) => tester.getTopLeft(find.byTooltip(name)).dy;
        expect(top('声望'), top('胡德'));
        expect(top('逸仙'), greaterThan(top('列克星敦')));

        await tester.tap(find.byTooltip('逸仙'));
        await tester.pump();
        expect(find.text('逸仙'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 2));
      });
    }

    testWidgets('战舰少女没有数据时显示服务器和玩家编号', (tester) async {
      await pumpCard(
        tester,
        containerWith(_FakeResourceRepository(() async => null)),
        child: NgaHtml(NgaContentParser.parse('[jnarmory 1 10086]')),
      );
      await tester.pump();
      expect(find.text('战舰少女 · 国服 · 1'), findsOneWidget);
      expect(find.text('10086'), findsOneWidget);
      expect(find.text('没有这个角色的数据'), findsOneWidget);
    });

    group('深空之眼', () {
      const ubb = '[skzy-armory-4ffd0634]';

      SkzyArmory armoryWith(int heroes) => SkzyArmory(
        name: '昵称',
        uid: '10086',
        level: '60',
        days: '1120',
        achievements: '436',
        heroCount: heroes,
        heroAvatars: [for (var i = 0; i < heroes; i++) 'https://a.com/$i.png'],
      );

      Finder hero(int index) => find.byWidgetPredicate(
        (widget) =>
            widget is NgaArmoryImage &&
            widget.url == 'https://a.com/$index.png',
      );

      Future<void> pumpWidth(
        WidgetTester tester,
        double width,
        SkzyArmory? armory, {
        String content = ubb,
      }) async {
        await pump(
          tester,
          UncontrolledProviderScope(
            container: containerWith(
              _FakeResourceRepository(() async => null, skzy: armory),
            ),
            child: NgaHtml(NgaContentParser.parse(content, authorId: 7)),
          ),
          width: width,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      testWidgets('宽屏左右排列，修正者交错成一行', (tester) async {
        await pumpWidth(tester, 1000, armoryWith(8));
        for (final text in ['昵称', 'lv60', 'UID:10086']) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        for (final text in ['游戏天数', '成就达成', '修正者数量']) {
          expect(find.textContaining(text), findsOneWidget, reason: text);
        }
        final first = tester.getRect(hero(0));
        expect(first.left, greaterThan(tester.getRect(find.text('昵称')).right));
        expect(tester.getRect(hero(1)).top - first.top, 27);
        expect(tester.getRect(hero(2)).top, first.top);
        expect(tester.getRect(hero(7)).right, lessThan(1000));
      });

      testWidgets('宽度不够一行时每行 4 个', (tester) async {
        await pumpWidth(tester, 700, armoryWith(8));
        final first = tester.getRect(hero(0));
        expect(tester.getRect(hero(3)).top, first.top);
        final fifth = tester.getRect(hero(4));
        expect(fifth.top, greaterThan(first.top));
        expect(fifth.left, greaterThan(first.left));
        expect(fifth.left, lessThan(tester.getRect(hero(1)).left));
      });

      for (final heroes in [0, 1, 3, 5, 8]) {
        testWidgets('窄屏上下排列：$heroes 个修正者', (tester) async {
          await pumpWidth(tester, 360, armoryWith(heroes));
          expect(find.text('昵称'), findsOneWidget);
          final bottom = tester.getRect(find.textContaining('修正者数量')).bottom;
          final card = tester.getRect(find.byType(NgaSkzyArmoryCard));
          for (var i = 0; i < heroes; i++) {
            final rect = tester.getRect(hero(i));
            expect(rect.top, greaterThan(bottom));
            expect(rect.bottom, lessThan(card.bottom));
            expect(rect.right, lessThan(card.right));
          }
        });
      }

      testWidgets('表格中能正常排版', (tester) async {
        await pumpWidth(
          tester,
          400,
          armoryWith(8),
          content: '[table][tr][td]$ubb[/td][td]旁[/td][/tr][/table]',
        );
        expect(find.text('昵称'), findsOneWidget);
      });

      testWidgets('没有绑定账号时显示提示', (tester) async {
        await pumpWidth(tester, 400, null);
        expect(find.text('深空之眼'), findsOneWidget);
        expect(find.text('用户 7'), findsOneWidget);
        expect(find.text('没有这个角色的数据'), findsOneWidget);
      });
    });

    testWidgets('守望先锋卡片随机选中的英雄在页面内不变', (tester) async {
      final container = containerWith(
        _FakeResourceRepository(
          () async => null,
          ow: const OwArmory(
            level: 1,
            heroes: [
              OwHero(name: '甲'),
              OwHero(name: '乙'),
              OwHero(name: '丙'),
            ],
          ),
        ),
      );
      const card = NgaArmoryCard(
        game: 'ow',
        region: 'cn',
        realm: '',
        name: '玩家',
      );
      String hero() => [
        '甲',
        '乙',
        '丙',
      ].singleWhere((name) => find.text(name).evaluate().isNotEmpty);

      await pumpCard(tester, container, child: card);
      await tester.pump();
      final first = hero();
      for (var i = 0; i < 20; i++) {
        await pumpCard(tester, container, child: const SizedBox());
        await pumpCard(tester, container, child: card);
        expect(hero(), first);
      }

      // 换一个页面后重新随机，20 次都相同的概率可以忽略。
      final seen = {first};
      for (var i = 0; i < 20; i++) {
        await pumpCard(
          tester,
          container,
          child: PageStorage(
            key: UniqueKey(),
            bucket: PageStorageBucket(),
            child: card,
          ),
        );
        seen.add(hero());
      }
      expect(seen.length, greaterThan(1));
    });

    testWidgets('同一角色同时出现多次只请求一次', (tester) async {
      final repository = _FakeResourceRepository(() async => null);
      final container = containerWith(repository);
      await pumpCard(
        tester,
        container,
        child: const Column(children: [card, card]),
      );
      await tester.pump();
      expect(find.text('没有这个角色的数据'), findsNWidgets(2));
      expect(repository.calls, 1);
    });

    testWidgets('可点击卡片将底色绘制在 InkWell 祖先 Material 上避免水波纹被遮挡', (tester) async {
      final repository = _FakeResourceRepository(() async => null);
      final container = containerWith(repository);
      const clickableCard = NgaArmoryCard(
        game: 'd3',
        region: 'us',
        realm: '昵称#57',
        name: '109',
      );
      await pumpCard(tester, container, child: clickableCard);
      await tester.pump();

      final material = tester.widget<Material>(
        find.descendant(
          of: find.byType(NgaArmoryCard),
          matching: find.byType(Material),
        ),
      );
      final colorScheme = Theme.of(tester.element(find.byType(NgaArmoryCard)))
          .colorScheme;
      expect(material.color, colorScheme.surfaceContainerHighest);
      expect(material.clipBehavior, Clip.antiAlias);
      expect(
        find.descendant(
          of: find.byType(NgaArmoryCard),
          matching: find.byType(InkWell),
        ),
        findsOneWidget,
      );
      // InkWell 内不应再套带实色背景的 Container
      expect(
        find.descendant(
          of: find.descendant(
            of: find.byType(NgaArmoryCard),
            matching: find.byType(InkWell),
          ),
          matching: find.byType(Container),
        ),
        findsNothing,
      );
    });

    group('暗黑 3', () {
      Future<void> pumpUbb(
        WidgetTester tester,
        String ubb,
        D3Armory? armory,
      ) async {
        await pumpCard(
          tester,
          containerWith(_FakeResourceRepository(() async => null, d3: armory)),
          child: NgaHtml(NgaContentParser.parse(ubb)),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }

      const character = D3Character(
        hero: D3Hero(
          id: 109,
          name: '角色名',
          classSlug: 'wizard',
          level: 70,
          paragonLevel: 813,
          isSeasonal: true,
        ),
        activeSkills: [D3Skill(name: '技能 / 符文', iconUrl: 'https://a.com/s')],
        items: [
          D3Item(slot: 'leftFinger', name: '戒指', iconUrl: 'https://a.com/r'),
          D3Item(slot: 'head', name: '头盔', iconUrl: 'https://a.com/h'),
          D3Item(slot: 'waist', name: '腰带', iconUrl: 'https://a.com/w'),
        ],
      );
      final armory = D3Armory(
        character: character,
        updatedAt: DateTime(2016, 7, 25),
      );

      testWidgets('没有数据时以战网昵称为标题', (tester) async {
        await pumpUbb(tester, '[cnd3armory 昵称#57 109]', null);
        expect(find.text('昵称#57'), findsOneWidget);
        expect(find.text('暗黑破坏神 III · 国服 · 角色 109'), findsOneWidget);
        expect(find.text('没有这个角色的数据'), findsOneWidget);
      });

      for (final ubb in [
        '[cnd3armory 昵称#57 109]',
        '[url]http://tw.battle.net/d3/zh/profile/Foo-57/hero/109#armory[/url]',
        // 表格会用无限宽度测量内容。
        '[table][tr][td][cnd3armory 昵称#57 109][/td][td]旁[/td][/tr][/table]',
      ]) {
        testWidgets('有数据时按网页版布局显示：$ubb', (tester) async {
          await pumpUbb(tester, ubb, armory);
          expect(find.byType(NgaD3ArmoryCard), findsOneWidget);
          expect(_richText('[lv70/813 魔法师] [ 角色名 / '), findsOneWidget);
          expect(_richText('[赛季]'), findsOneWidget);
          expect(_richText('数据日期 2016-07-25'), findsOneWidget);
          final belt = tester.getTopLeft(find.byTooltip('腰带'));
          final ring = tester.getTopLeft(find.byTooltip('戒指'));
          expect(belt.dy, ring.dy);
          expect(belt.dx, lessThan(ring.dx));
        });
      }

      testWidgets('点按图标显示名称', (tester) async {
        await pumpUbb(tester, '[cnd3armory 昵称#57 109]', armory);
        await tester.tap(find.byTooltip('技能 / 符文'));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('技能 / 符文'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 1));
      });

      testWidgets('没有指定角色时列出账号下的角色', (tester) async {
        await pumpUbb(
          tester,
          '[cnd3armory 昵称#57]',
          const D3Armory(
            heroes: [
              D3Hero(id: 1, name: '甲', classSlug: 'monk', level: 70),
              D3Hero(id: 2, name: '乙', level: 1),
            ],
          ),
        );
        expect(find.text('暗黑破坏神 III · 国服'), findsOneWidget);
        expect(find.text('甲 lv70/0 武僧'), findsOneWidget);
        expect(find.text('乙 lv1/0'), findsOneWidget);
      });
    });

    testWidgets('请求失败保留角色名，下次显示时重试', (tester) async {
      final repository = _FakeResourceRepository(
        () async => throw DioException(requestOptions: RequestOptions()),
      );
      final container = containerWith(repository);
      await pumpCard(tester, container);
      await tester.pump();
      expect(find.text('角色'), findsOneWidget);
      expect(find.text('读取失败'), findsOneWidget);

      await pumpCard(tester, container, child: const SizedBox());
      await tester.pump();
      await pumpCard(tester, container);
      await tester.pump();
      expect(repository.calls, 2);
    });
  });

  // 卡片有固定尺寸的部件，宽度不够时整体缩小而不是溢出，[pump] 会检查异常。
  group('窄处不溢出', () {
    const hero = D3Hero(id: 1, name: '角色名', level: 70);
    final repository = _FakeResourceRepository(
      () async => const WowCharacter(name: '角色', level: 110, className: '法师'),
      d3: const D3Armory(character: D3Character(hero: hero)),
      ow: const OwArmory(level: 100, heroes: [OwHero(name: '天使')]),
      wot: const WotArmory(name: '玩家', clan: '军团', rank: '少校'),
      jn: const JnArmory(name: '提督名'),
      skzy: SkzyArmory(
        name: '昵称',
        heroCount: 8,
        heroAvatars: List.filled(8, null),
      ),
    );

    for (final (name, ubb, card) in [
      ('魔兽世界', '[cnarmory 服务器 角色]', NgaWowArmoryCard),
      ('暗黑 3', '[twd3armory 昵称#1 1]', NgaD3ArmoryCard),
      ('守望先锋', '[cnowarmory 昵称#1]', NgaOwArmoryCard),
      ('坦克世界', '[cnwotarmory n 玩家]', NgaWotArmoryCard),
      ('战舰少女', '[jnarmory 1 1]', NgaJnArmoryCard),
      ('深空之眼', '[skzy-armory-4ffd0634]', NgaSkzyArmoryCard),
      ('炉石', '[hsdeck]1,希尔瓦娜斯,EX1_016,10,5,2[/hsdeck]', NgaHsDeckCard),
      ('符文之地', '[lordeck]CMAAAAIBAMETMBABAQNQ[/lordeck]', NgaLorDeckCard),
    ]) {
      testWidgets(name, (tester) async {
        final container = ProviderContainer(
          overrides: [resourceRepositoryProvider.overrideWithValue(repository)],
        );
        addTearDown(container.dispose);
        for (final (width, content) in [
          for (final width in [0.0, 24.0, 112.0, 160.0, 240.0, 288.0])
            (width, ubb),
          (320.0, '${'[quote]' * 12}$ubb${'[/quote]' * 12}'),
          (320.0, '[table][tr][td]$ubb[/td][td]旁边[/td][/tr][/table]'),
          (320.0, '[l][size=500%]浮动[/size][/l]$ubb'),
        ]) {
          await pump(
            tester,
            UncontrolledProviderScope(
              container: container,
              child: NgaHtml(NgaContentParser.parse(content, authorId: 7)),
            ),
            width: width,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$width $content');
          expect(find.byType(card), findsOneWidget);
        }
      });
    }

    testWidgets('缩小后仍能点击', (tester) async {
      var taps = 0;
      await pump(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: ShrinkToWidth(
            minWidth: 200,
            child: Align(
              alignment: Alignment.topRight,
              heightFactor: 1,
              child: GestureDetector(
                onTap: () => taps++,
                child: const ColoredBox(
                  color: Colors.red,
                  child: SizedBox.square(dimension: 40),
                ),
              ),
            ),
          ),
        ),
        width: 100,
      );
      expect(tester.getSize(find.byType(ShrinkToWidth)), const Size(100, 20));
      expect(
        tester.getRect(find.byType(ColoredBox).last),
        const Rect.fromLTRB(80, 0, 100, 20),
      );
      await tester.tapAt(const Offset(85, 15));
      expect(taps, 1);
      await tester.tapAt(const Offset(75, 15));
      expect(taps, 1);
    });
  });

  testWidgets('无图模式的牌表只有文字', (tester) async {
    for (final (ubb, name) in [
      ('[hsdeck]1,希尔瓦娜斯,EX1_016,6,5,1[/hsdeck]', '[希尔瓦娜斯]'),
      ('[lordeck]CMAAAAIBAMETMBABAQNQ[/lordeck]', '['),
    ]) {
      for (final noImg in [false, true]) {
        await pump(tester, NgaHtml(NgaContentParser.parse(ubb, noImg: noImg)));
        expect(find.textContaining(name), findsWidgets);
        expect(
          find.byType(NgaArmoryImage),
          noImg ? findsNothing : findsWidgets,
        );
      }
    }
  });

  group('炉石卡组', () {
    String deck(int count) => [
      '[hsdeck]',
      for (var i = 0; i < count; i++) '$i,牌$i,EX1_$i,${i ~/ 2},5,1',
      '[/hsdeck]',
    ].join('<br/>');

    /// 每种牌所在的列和行。
    List<(int, int)> cells(WidgetTester tester, int count) {
      final offsets = [
        for (var i = 0; i < count; i++) tester.getTopLeft(find.text('[牌$i]')),
      ];
      final columns = {for (final offset in offsets) offset.dx}.toList();
      final rows = {for (final offset in offsets) offset.dy}.toList();
      return [
        for (final Offset(:dx, :dy) in offsets)
          (columns.indexOf(dx), rows.indexOf(dy)),
      ];
    }

    for (final (width, columns) in [(360.0, 1), (600.0, 2), (900.0, 3)]) {
      testWidgets('宽 ${width.toInt()} 时分 $columns 列，先排满一列', (tester) async {
        await pump(
          tester,
          NgaHtml(NgaContentParser.parse(deck(7))),
          width: width,
        );
        final rows = (7 / columns).ceil();
        expect(cells(tester, 7), [
          for (var i = 0; i < 7; i++) (i ~/ rows, i % rows),
        ]);
        expect(find.text('0 x 2'), findsOneWidget);
        expect(find.text('3 x 1'), findsOneWidget);
        expect(find.text('[卡组模拟]'), findsOneWidget);
      });
    }

    testWidgets('费用种类多、名称长时不溢出，也能放进表格', (tester) async {
      final long = deck(24).replaceAll('牌3', '特别长的卡牌名称' * 4);
      for (final content in [
        long,
        '[table][tr][td]$long[/td][td]旁边[/td][/tr][/table]',
      ]) {
        await pump(
          tester,
          NgaHtml(NgaContentParser.parse(content)),
          width: 320,
        );
        expect(find.byType(NgaHsDeckCard), findsOneWidget);
      }
    });
  });

  group('符文之地卡组', () {
    const code =
        'CEBAEAQFBAFAMAQGEUTSYLZVHABQCAQGDUAQEBIHAUAQKGI5FAXDMAQBAIDAKAICAUBQ';
    const withoutChampions =
        'CECQCAYCCMAQCAQQAEBAEBIDAMAQEBAIAYAQCAYHBMKCCMQBAEAQCKQCAEAQCKIBAIBAS';

    Future<List<Offset>> pumpDeck(
      WidgetTester tester,
      String code,
      double width,
      List<String> names,
    ) async {
      await pump(
        tester,
        NgaHtml(NgaContentParser.parse('[lordeck]$code[/lordeck]')),
        width: width,
      );
      expect(find.text(code), findsOneWidget);
      return [
        for (final name in names) tester.getTopLeft(find.text('[$name]')),
      ];
    }

    testWidgets('宽屏时英雄、随从、法术各占一列', (tester) async {
      final [champion, follower, spell] = await pumpDeck(tester, code, 800, [
        '茂凯',
        '残渣疏浚工',
        '投弃',
      ]);
      expect({champion.dy, follower.dy, spell.dy}, hasLength(1));
      expect(champion.dx, lessThan(follower.dx));
      expect(follower.dx, lessThan(spell.dx));
    });

    testWidgets('没有英雄时不留空列', (tester) async {
      final [follower, spell] = await pumpDeck(tester, withoutChampions, 520, [
        '阿瓦罗萨哨兵',
        '巨魔诵调',
      ]);
      expect(follower.dx, lessThan(150));
      expect(spell.dy, follower.dy);
    });

    testWidgets('窄屏时依次排成一列', (tester) async {
      final [champion, follower, spell] = await pumpDeck(tester, code, 320, [
        '诺提勒斯',
        '残渣疏浚工',
        '投弃',
      ]);
      expect({champion.dx, follower.dx, spell.dx}, hasLength(1));
      expect(champion.dy, lessThan(follower.dy));
      expect(follower.dy, lessThan(spell.dy));
    });

    testWidgets('表格中能正常排版', (tester) async {
      await pump(
        tester,
        NgaHtml(
          NgaContentParser.parse(
            '[table][tr][td][lordeck]$code[/lordeck][/td][td]旁边[/td][/tr][/table]',
          ),
        ),
        width: 320,
      );
      expect(find.byType(NgaLorDeckCard), findsOneWidget);
    });
  });
}

class _FakeResourceRepository extends Fake implements ResourceRepository {
  _FakeResourceRepository(
    this._load, {
    this.d3,
    this.ow,
    this.wot,
    this.jn,
    this.skzy,
  });

  final Future<WowCharacter?> Function() _load;
  final D3Armory? d3;
  final OwArmory? ow;
  final WotArmory? wot;
  final JnArmory? jn;
  final SkzyArmory? skzy;
  var calls = 0;

  @override
  Future<D3Armory?> getD3Armory({
    required String region,
    required String battleTag,
    required String hero,
  }) async => d3;

  @override
  Future<OwArmory?> getOwArmory({
    required String region,
    required String battleTag,
  }) async => ow;

  @override
  Future<WotArmory?> getWotArmory({
    required String realm,
    required String name,
  }) async => wot;

  @override
  Future<JnArmory?> getJnArmory({
    required String realm,
    required String uid,
  }) async => jn;

  @override
  Future<SkzyArmory?> getSkzyArmory({
    required int userId,
    required String key,
  }) async => userId == 7 && key == '4ffd0634' ? skzy : null;

  @override
  Future<WowCharacter?> getWowCharacter({
    required String region,
    required String realm,
    required String name,
  }) {
    calls++;
    return _load();
  }
}
