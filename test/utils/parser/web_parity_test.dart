import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

/// 与网页版 js_bbscode_core.js 行为对照的用例，期望值取自网页版规则。
void main() {
  setUp(NgaContentParser.clearCache);

  String parse(String ubb) => NgaContentParser.parse(ubb);

  group('code', () {
    for (final (source, shown) in [
      ('a[b]x[/b]', 'a[b]x[/b]'),
      ('a === 1 && b === 2', 'a === 1 &amp;&amp; b === 2'),
      ('// ------ 分隔 ------', '// ------ 分隔 ------'),
      ('[url]https://a.com[/url]', '[url]https://a.com[/url]'),
      ('[img]./mon_202402/17/a.png[/img]', '[img]./mon_202402/17/a.png[/img]'),
      ('[list][*]a[/list]', '[list][*]a[/list]'),
      (
        '[table][tr][td]x[/td][/tr][/table]',
        '[table][tr][td]x[/td][/tr][/table]',
      ),
      ('[quote]x[/quote]', '[quote]x[/quote]'),
      ('[collapse=t]y[/collapse]', '[collapse=t]y[/collapse]'),
      ('[@张三] [s:1] [foo]', '[@张三] [s:1] [foo]'),
    ]) {
      test('keeps $source as text', () {
        expect(
          parse('前[code]$source[/code]后'),
          '前<pre><code>$shown</code></pre>后',
        );
      });
    }

    test('tags around a code block still work', () {
      expect(
        parse('[b]粗[/b][quote][code=js][i]x[/i][/code][/quote]'),
        '<b>粗</b><blockquote><pre><code>[i]x[/i]</code></pre></blockquote>',
      );
    });

    test('is kept in comments too', () {
      expect(
        NgaContentParser.parseComment('[code][b]x[/b][/code]'),
        '<pre><code>[b]x[/b]</code></pre>',
      );
    });
  });

  group('=== / --- titles', () {
    for (final text in [
      'a===b===c',
      '若 a === b 且 c === d 成立',
      'abc======def',
      'abc------def',
      'a ------ b',
    ]) {
      test('$text inside a line stays as text', () {
        expect(parse(text), text);
      });
    }

    test('do not break urls', () {
      expect(
        parse('[url=https://a.com/x------y]链接[/url]'),
        "<a href='https://a.com/x------y'>链接</a>",
      );
      expect(
        parse('[url]https://a.com/?q=a===b===c[/url]'),
        "<a href='https://a.com/?q=a===b===c'>https://a.com/?q=a===b===c</a>",
      );
    });

    test('on their own line become titles or dividers', () {
      expect(parse('上<br/>===标题===<br/>下'), '上<br/><h3>标题</h3><br/>下');
      expect(parse('上<br/> ==== 标题 ==== <br/>下'), '上<br/><h3>标题</h3><br/>下');
      expect(parse('上<br/>======<br/>下'), '上<br/><hr/><br/>下');
      expect(parse('上<br/>------<br/>下'), '上<br/><h5></h5><br/>下');
      expect(parse('===a===<br/>===b==='), '<h3>a</h3><br/><h3>b</h3>');
    });

    test('next to a tag count as their own line', () {
      expect(
        parse('[color=red]===标题===[/color]'),
        "<span style='color:red;'><h3>标题</h3></span>",
      );
      expect(
        parse('===标题===[code]x[/code]======'),
        '<h3>标题</h3><pre><code>x</code></pre><hr/>',
      );
      expect(
        parse('===[size=120%][color=red]标题[/color][/size]==='),
        "<h3><span style='font-size:120%;'>"
        "<span style='color:red;'>标题</span></span></h3>",
      );
    });

    test('cannot span lines', () {
      expect(parse('===a<br/>b==='), '===a<br/>b===');
    });
  });

  test('noimg is not a web tag and stays as text', () {
    for (final path in ['abc.png', './mon_202402/17/abc.mp4']) {
      final parsed = parse('[noimg]$path[/noimg]');
      expect(parsed, isNot(contains('<img')));
      expect(parsed, isNot(contains('<nga_video')));
      expect(parsed.replaceAll(RegExp('<[^>]*>'), ''), '[noimg]$path[/noimg]');
    }
  });

  group('list', () {
    test('line breaks around items do not add empty bullets', () {
      expect(
        parse('[list]<br/>[*]a<br/>[*]<br/>[*]<br/>b<br/>[/list]'),
        '<ul><li>a<br/></li><li>b<br/></li></ul>',
      );
      expect(
        parse('[list]<br/>[*]a<br/>[list]<br/>[*]b[/list]<br/>[/list]'),
        '<ul><li>a<br/><ul><li>b</li></ul><br/></li></ul>',
      );
    });

    test('text before the first [*] is still an item', () {
      expect(parse('[list]说明[*]a[/list]'), '<ul><li>说明</li><li>a</li></ul>');
    });
  });

  test('list=1 / a / I are ordered lists', () {
    for (final type in ['1', 'a', 'I']) {
      expect(
        parse('[list=$type][*]x[*]y[list][*]z[/list][/list]'),
        "<ol type='$type'><li>x</li><li>y<ul><li>z</li></ul></li></ol>",
      );
    }
    // 单个字符但不是合法编号类型时按默认数字编号；多个字符不算有序。
    expect(parse("[list='][*]x[/list]"), '<ol><li>x</li></ol>');
    expect(parse('[list=abc][*]x[/list]'), '<ul><li>x</li></ul>');
  });

  group('album', () {
    const images =
        "<img src='https://a.com/1.jpg?x=1&amp;y=2' /><br/>"
        "<img src='https://img.nga.cn/attachments/mon_202402/17/b.png' /><br/>";

    test('one plain url per line shows images', () {
      expect(
        parse(
          '[album=标题]<br/>https://a.com/1.jpg?x=1&amp;y=2<br/>'
          './mon_202402/17/b.png<br/>[/album]',
        ),
        "<album title='标题'>$images</album>",
      );
    });

    test('tagged images keep working', () {
      expect(
        parse(
          '[album][url]https://a.com/1.jpg?x=1&amp;y=2[/url]'
          '[url]./mon_202402/17/b.png[/url][/album]',
        ),
        "<album title='相册'>$images</album>",
      );
    });

    test('without any url the body is kept', () {
      expect(parse('[album]正文[/album]'), "<album title='相册'>正文</album>");
    });
  });

  group('links', () {
    test('tid / pid without an argument use the text as the id', () {
      expect(
        parse('[tid]12345[/tid]'),
        "<a href='https://bbs.nga.cn/read.php?tid=12345'>主题12345</a>",
      );
      expect(
        parse('[pid]678[/pid]'),
        "<a href='https://bbs.nga.cn/read.php?searchpost=1&amp;pid=678'>"
        '回复678</a>',
      );
      expect(parse('[tid]名称[/tid]'), '[tid]名称[/tid]');
      expect(parse('[pid]名称[/pid]'), '[pid]名称[/pid]');
    });

    test('anonymous uid shows the nickname without a link', () {
      expect(
        parse('[uid]#anony_6b0df884c0e44bf854e195a52cbc3a0e[/uid]'),
        '庚房苟壬阎胡',
      );
      expect(parse('[uid]#anony_zz[/uid]'), contains('#anony_zz'));
    });

    test('@UID123 links by uid', () {
      for (final name in ['UID123', 'uid123', '123']) {
        expect(
          parse('[@$name]'),
          "<a href='https://bbs.nga.cn/nuke.php?func=ucp&amp;uid=123'>"
          '@$name</a>',
        );
      }
      expect(parse('[@UID张三]'), contains('username=UID'));
    });
  });

  test('size without a unit is a percentage', () {
    expect(parse('[size=20]x[/size]'), "<span style='font-size:20%;'>x</span>");
    expect(
      parse('[size=150]x[/size]'),
      "<span style='font-size:150%;'>x</span>",
    );
    expect(
      parse('[size=150%]x[/size]'),
      "<span style='font-size:150%;'>x</span>",
    );
  });

  testWidgets('td top aligns the cell to the top of the row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NgaHtml(
            parse(
              '[table][tr][td top]顶[/td][td]默认[/td]'
              '[td]高<br/>高<br/>高[/td][/tr][/table]',
            ),
          ),
        ),
      ),
    );
    double top(String text) =>
        tester.getTopLeft(find.textContaining(text, findRichText: true)).dy;

    expect(top('顶'), top('高'));
    expect(top('默认'), greaterThan(top('高')));
  });

  group('stripbr', () {
    test('stays as text in normal posts without adding a line break', () {
      final parsed = parse('a[stripbr]<br/>b');
      expect(
        parsed.replaceAll(RegExp('</?span[^>]*>'), ''),
        'a[stripbr]<br/>b',
      );
    });

    test('removes the following line breaks in fixsize layouts', () {
      final parsed = parse(
        '[fixsize width 50 height 20]a[stripbr]<br/> <br/>b',
      );
      expect(parsed, endsWith('ab'));
    });
  });

  test('text that looks like a code placeholder does not throw', () {
    const text = '\uE000NGA_CODE_99999999999999999999\uE001';
    expect(parse('$text[code]x[/code]'), '$text<pre><code>x</code></pre>');
  });
}
