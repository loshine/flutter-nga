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
}
