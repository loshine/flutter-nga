import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';
import 'package:flutter_test/flutter_test.dart';

/// 游戏相关标签，规则取自网页版 js_bbscode_smiles.js。
void main() {
  setUp(NgaContentParser.clearCache);

  String parse(String ubb) => NgaContentParser.parse(ubb);

  String link(String url, String name) =>
      "<b>&#91;<a href='$url'>$name</a>&#93;</b>";

  group('customachieve', () {
    test('输出成就框，说明里可以用其他样式', () {
      expect(
        parse(
          '[customachieve]\n[title]标题[/title]\n[txt]说明\n[b]奖励[/b][/txt]\n'
          '[img]http://a.com/1.jpg[/img]\n[/customachieve]',
        ),
        "<nga_achieve icon='https://a.com/1.jpg'><div class='title'>标题</div>"
        "<div>说明\n<b>奖励</b></div></nga_achieve>",
      );
    });

    test('没有图标、无图模式时不带图标地址', () {
      expect(
        parse('[customachieve][title]a[/title][txt]b[/txt][/customachieve]'),
        startsWith("<nga_achieve><div class='title'>a</div>"),
      );
      expect(
        NgaContentParser.parse(
          '[customachieve][title]a[/title][txt]b[/txt]'
          '[img]https://a.com/1.jpg[/img][/customachieve]',
          noImg: true,
        ),
        startsWith('<nga_achieve><div'),
      );
    });

    test('缺标题或说明时显示原文', () {
      final parsed = parse('[customachieve][title]a[/title][/customachieve]');
      expect(parsed, contains('[customachieve]'));
      expect(parsed, isNot(contains('<nga_achieve')));
    });
  });

  group('database links', () {
    const wow = 'http://db.178.com/wow/cn';
    for (final (ubb, expected) in [
      (
        '[achieve=733,cn]大师级专业水准[/achieve]',
        link('$wow/achievement/733.html', '大师级专业水准'),
      ),
      ('[item=12]剑[/item]', link('$wow/item/12.html', '剑')),
      ('[item=12[长剑]]', link('$wow/item/12.html', '长剑')),
      (
        '[wow,spell,tw,133[火球术]]',
        link('http://db.178.com/wow/tw/spell/133.html', '火球术'),
      ),
      (
        '[wow,item,cn[火箭]]',
        link('$wow/search.html?name=%E7%81%AB%E7%AE%AD', '火箭'),
      ),
      ('[wowdb[ab]]', link('$wow/search.html?name=ab', 'ab')),
      ('[hscard,cn[ab]]', link('$wow/search.html?name=ab', 'ab')),
      (
        '[d3db,cn[ab]]',
        link(
          'http://db.178.com/d3/cn/search/s/na:ab'
              '&amp;item:on&amp;spell:on&amp;rune:on',
          'ab',
        ),
      ),
      ('[lol,item,1001[鞋子]]', link('http://db.178.com/lol/item-1001', '鞋子')),
    ]) {
      test(ubb, () => expect(parse(ubb), expected));
    }

    test('拼不出地址、闭标签不匹配的保留原文', () {
      expect(parse('[wow,cn[1234]]'), '[wow,cn[1234]]');
      expect(parse('[item]剑[/spell]'), isNot(contains('<a ')));
    });

    test('代码块里的标签不处理', () {
      expect(
        parse('[code][wow,item,cn[火箭]][/code]'),
        '<pre><code>[wow,item,cn[火箭]]</code></pre>',
      );
    });
  });

  group('armory', () {
    String card(String game, String region, String realm, String name) =>
        "<nga_armory game='$game' region='$region' realm='$realm'"
        " name='$name'></nga_armory>";

    for (final (ubb, expected) in [
      ('前<br/>[cnarmory 米奈希尔 角色]', '前${card('wow', 'cn', '米奈希尔', '角色')}'),
      ('[usarmory Area 52 Foo]', card('wow', 'us', 'Area 52', 'Foo')),
      ('[cnd3armory 昵称#57 109]', card('d3', 'cn', '昵称#57', '109')),
      ('[cnd3armory 昵称#57]', card('d3', 'cn', '昵称#57', '')),
      (
        '前<br/>[url]http://tw.battle.net/d3/zh/profile/Foo-57/hero/109#armory[/url]',
        '前${card('d3', 'tw', 'Foo-57', '109')}',
      ),
      (
        '[url]http://www.diablo3.com.cn/profile/%E6%98%B5%E7%A7%B0-57/109#armory[/url]',
        card('d3', 'cn', '昵称-57', '109'),
      ),
      (
        '[url]http://us.battle.net/d3/en/profile/%E6-57/hero/109#armory[/url]',
        card('d3', 'us', '%E6-57', '109'),
      ),
      (
        '[url]http://eu.battle.net/d3/en/profile/%3Cb%3E-57/hero/1#armory[/url]',
        card('d3', 'eu', '&lt;b&gt;-57', '1'),
      ),
      ('[cnwotarmory s 玩家]', card('wot', 'cn', 's', '玩家')),
      ('[xbowarmory Foo Bar]', card('ow', 'xb', '', 'Foo Bar')),
      ('[jnarmory 1 角色]', card('jn', 'cn', '1', '角色')),
    ]) {
      test(ubb, () => expect(parse(ubb), expected));
    }

    test('人物页地址没有以 #armory 结尾时仍是链接', () {
      expect(
        parse('[url]http://tw.battle.net/d3/zh/profile/Foo-57/hero/109[/url]'),
        allOf(contains('<a '), isNot(contains('nga_armory'))),
      );
    });

    test('超过 5 个的只显示名称', () {
      final parsed = parse('[cnarmory 甲 乙]' * 6);
      expect('<nga_armory '.allMatches(parsed), hasLength(5));
      expect(parsed, endsWith('<b>&#91;甲 乙&#93;</b>'));
    });

    test('深空之眼与其他游戏共用 5 张的上限，超出的保留原文', () {
      final parsed = NgaContentParser.parse(
        '${'[cnarmory 甲 乙]' * 4}[skzy-armory-a][skzy-armory-b][cnarmory 丙 丁]',
        authorId: 7,
      );
      expect('<nga_armory '.allMatches(parsed), hasLength(5));
      expect(parsed, contains(card('skzy', '', 'a', '7')));
      expect(parsed, endsWith('[skzy-armory-b] <b>&#91;丙 丁&#93;</b>'));
    });

    test('去掉标签前的空白和一个换行', () {
      final html = card('wow', 'cn', '甲', '乙');
      for (final lineBreak in ['<br/>', '<br      />', '<BR>']) {
        expect(
          parse('前<br/>$lineBreak  \n [cnarmory 甲 乙]<br/>后'),
          '前<br/>$html<br/>后',
        );
      }
      expect(parse('前 [cnarmory 甲 乙] [cnarmory 甲 乙]'), '前$html$html');
    });

    test('参数里有代码块时不生成卡片', () {
      for (final tag in [
        '[cnarmory [code=js]x[/code] 乙]',
        '[cnowarmory [code=js]x[/code]]',
      ]) {
        final parsed = parse(tag);
        expect(parsed, isNot(contains('nga_armory')));
        expect(parsed, contains("<pre data-lang='js'>"));
      }
    });

    test('无图模式只显示名称，不生成要读取数据的卡片', () {
      expect(
        NgaContentParser.parse(
          '[cnarmory 甲 乙][skzy-armory-a]',
          authorId: 7,
          noImg: true,
        ),
        ' <b>&#91;甲 乙&#93;</b>[skzy-armory-a]',
      );
    });

    test('深空之眼按楼层作者读取数据，不知道作者时保留原文', () {
      for (final tag in ['skzy-armory-4ffd0634', 'skzyarmory4ffd0634']) {
        expect(
          NgaContentParser.parse('前<br/>[$tag]', authorId: 7),
          '前${card('skzy', '', '4ffd0634', '7')}',
        );
        for (final parsed in [
          parse('[$tag]'),
          NgaContentParser.parse('[$tag]', authorId: 0),
        ]) {
          expect(parsed, contains('[$tag]'));
          expect(parsed, isNot(contains('nga_armory')));
        }
      }
      expect(
        ngaContentToPlainText('[skzy-armory-4ffd0634]', authorId: 7),
        '[skzy-armory-4ffd0634]',
      );
    });
  });

  group('炉石卡组', () {
    test('费用为 NaN 的是 0 费牌，无关的行忽略', () {
      expect(
        parse(
          '前[hsdeck]<br/>297149,激活,EX1_169,0,2,2<br/>说明<br/>'
          '29444,背刺,CS2_072,NaN,2,2<br/>[/hsdeck]后',
        ),
        "前<nga_hs_deck cards='297149,激活,EX1_169,0,2,2;"
        "29444,背刺,CS2_072,0,2,2'></nga_hs_deck>后",
      );
    });

    test('空的或没有闭合的标签不会吞掉后面的正文', () {
      const deck = "<nga_hs_deck cards='1,甲,A_1,2,1,2'></nga_hs_deck>";
      expect(
        parse('[hsdeck][/hsdeck]中间[hsdeck]1,甲,A_1,2,1,2[/hsdeck]'),
        '中间$deck',
      );
      expect(
        parse('[hsdeck]中间[HSDECK]1,甲,A_1,2,1,2[/hsdeck]后'),
        "<span class='ubb-unknown'>[hsdeck]</span>中间$deck后",
      );
    });

    test('名称带尖括号时复制不丢失', () {
      expect(
        ngaContentToPlainText('[hsdeck]1,英雄&lt;金&gt;,A_1,2,1,2[/hsdeck]'),
        '2 英雄<金> x2',
      );
    });

    test('名称里的代码块还原后不会改变牌的数量', () {
      final many = [for (var i = 0; i < 61; i++) '1,甲,A_$i,1,1,1'].join(';');
      for (final code in [
        '[code]x;$many;y[/code]',
        '[code=js]x;1,a,b[/code]',
      ]) {
        final ubb = '[hsdeck]1,$code,A,1,1,1<br/>2,乙,B_2,2,1,1[/hsdeck]';
        expect(parse(ubb), "<nga_hs_deck cards='2,乙,B_2,2,1,1'></nga_hs_deck>");
        expect(ngaContentToPlainText(ubb), '2 乙 x1');
      }
    });

    test('读取坏数据时不抛异常，也不超过上限', () {
      expect(HsDeckCard.decode('1,甲,A,1,b,x;1,2').single.count, 0);
      expect(
        HsDeckCard.decode(List.filled(61, '1,甲,A,1,1,1').join(';')),
        hasLength(HsDeckCard.maxCards),
      );
    });

    test('名称经过后续解析后原样读回', () {
      for (final name in [
        'http://a.com/b',
        '===甲===',
        "a'b\"c",
        '&#59',
        '@甲',
      ]) {
        expect(
          ngaContentToPlainText('[hsdeck]1,$name,A_1,2,1,2[/hsdeck]'),
          '2 $name x2',
        );
      }
    });

    test('牌太多时保留原文', () {
      String deck(int count) =>
          '[hsdeck]${[for (var i = 0; i < count; i++) '$i,牌,A_$i,1,1,1'].join('<br/>')}[/hsdeck]';
      expect(parse(deck(60)), startsWith('<nga_hs_deck '));
      expect(
        parse(deck(61)),
        allOf(contains('60,牌,A_60'), isNot(contains('<nga_hs_deck'))),
      );
      // 每段合计最多 600 种。
      final parsed = parse(deck(60) * 11);
      expect('<nga_hs_deck '.allMatches(parsed), hasLength(10));
      expect(parsed, contains('</nga_hs_deck><span'));
    });

    test('无图模式带上标记', () {
      expect(
        NgaContentParser.parse('[hsdeck]1,甲,A_1,2,1,2[/hsdeck]', noImg: true),
        "<nga_hs_deck noimg cards='1,甲,A_1,2,1,2'></nga_hs_deck>",
      );
    });

    test('没有牌时只去掉标签', () {
      expect(parse('[hsdeck]AAECAZICAA==[/hsdeck]'), 'AAECAZICAA==');
    });

    test('复制时每种牌一行', () {
      expect(
        ngaContentToPlainText(
          '前[hsdeck]1,激活,EX1_169,0,2,2<br/>2,伊瑟拉,EX1_572,9,5,1[/hsdeck]后',
        ),
        '前\n0 激活 x2\n9 伊瑟拉 x1\n后',
      );
    });

    test('模拟器地址带上每种牌的数量，费用按大小排列', () {
      final cards = HsDeckCard.parseAll(
        '3,丙,C_3,10,5,1;1,甲,A_1,2,1,2;2,乙,B_2,2,1,1',
      ).toList();
      expect(
        HsDeckCard.deckUrl(cards),
        'http://db.178.com/hs/deck/#1^3:1,1:2,2:1',
      );
      expect(
        HsDeckCard.countByCost(cards).entries.map((e) => (e.key, e.value)),
        [(2, 3), (10, 1)],
      );
    });
  });

  group('符文之地卡组', () {
    const code = 'CEBAGAIDAQPSCBYBAEBQOCYWEYUTAAYBAEBTKAICAEBAGAIBAQPCUAA';

    test('代码前后可以有换行，复制时带上代码和每种牌', () {
      expect(
        parse('前[lordeck]<br/>$code<br/>[/lordeck]后'),
        "前<nga_lor_deck code='$code'></nga_lor_deck>后",
      );
      final lines = ngaContentToPlainText('[lordeck]$code[/lordeck]')
          .split('\n');
      expect(lines.first, code);
      expect(lines[1], matches(r'^\d+ \S+ x\d$'));
    });

    test('代码有误时保留原文', () {
      for (final text in ['代码', 'CEBAGAID', 'AAAA']) {
        final parsed = parse('[lordeck]$text[/lordeck]');
        expect(parsed, contains(text));
        expect(parsed, contains('[lordeck]'));
        expect(parsed, isNot(contains('nga_lor_deck')));
      }
    });
  });
}
