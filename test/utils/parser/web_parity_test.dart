import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show HtmlTable;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/code_utils.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';

/// 与网页版 js_bbscode_core.js 行为对照的用例，期望值取自网页版规则。
void main() {
  setUp(NgaContentParser.clearCache);

  String parse(String ubb) => NgaContentParser.parse(ubb);

  test('签名里的 .gif 图片换成点击后加载的按钮，正文不受影响', () {
    const gif = '[img]./mon_202405/24/a.gif[/img]';
    const png = '[img]./mon_202405/24/a.png[/img]';
    String signature(String ubb) =>
        NgaContentParser.parse(ubb, isSignature: true);

    expect(parse(gif), startsWith('<img '));
    expect(signature(gif), startsWith('<nga_img_button '));
    expect(signature(png), startsWith('<img '));
  });

  test('正文长度只计最外层文字', () {
    expect(ngaTopLevelTextLength(parse('四个文字[b]加粗[/b][quote]引用[/quote]')), 4);
    expect(ngaTopLevelTextLength(''), 0);
  });

  group('inline styles', () {
    test('没有闭合的 [sup] / [sub] 不缩小后面的文字', () {
      expect(parse('其中[sup]为上角标，[sub]为下角标'), '其中为上角标，为下角标');
      expect(parse('x[sup]2[/sup][sup]3'), 'x<sup>2</sup>3');
    });

    test('文字颜色取网页版样式表的颜色，底色仍是 CSS 颜色', () {
      expect(
        parse('[color=blue]x[/color]'),
        "<span style='color:#0066bb;'>x</span>",
      );
      expect(
        parse('[color=bgblue]x[/color]'),
        "<span style='background-color:blue;color:white;'>x</span>",
      );
    });

    test('[font] 保留网页版支持的字体名', () {
      expect(
        parse('[font=Comic Sans MS]x[/font][font=Georgia]y[/font]'),
        "<span style='font-family:Comic Sans MS, cursive;'>x</span>"
        "<span style='font-family:Georgia, serif;'>y</span>",
      );
    });

    test('方括号里的普通文字不当作未知标签', () {
      expect(
        parse('[NGA常用BBS代码][fixsize/style]'),
        '[NGA常用BBS代码][fixsize/style]',
      );
      expect(parse('[foo=1]'), contains('ubb-unknown'));
    });

    test('[h] 里只有空格时也是分隔线', () {
      expect(parse('标题[h] [/h]正文'), '标题<hr/>正文');
    });
  });

  group('table line breaks', () {
    String table(String cell) =>
        '<div><table><tbody><tr><td>$cell</td></tr></tbody></table></div>';

    test('[table] 前吞掉一个换行', () {
      expect(
        parse('标题<br/>[table][tr][td]1[/td][/tr][/table]'),
        '标题${table('1')}',
      );
      expect(
        parse('标题<br/><br/><br/>[table][tr][td]1[/td][/tr][/table]'),
        '标题<br/><br/>${table('1')}',
      );
    });

    test('行、单元格之间的换行全部去掉，单元格里的保留', () {
      expect(
        parse(
          '[table]<br/><br/><br/>[tr]<br/><br/>[td]<br/>1<br/><br/>2<br/>[/td]<br/><br/><br/>[/tr]<br/><br/>[/table]',
        ),
        table('1<br/><br/>2'),
      );
    });
  });

  group('template', () {
    test('问答模板显示为表格，上面是回答、下面是问题，没有回答时显示 N/A', () {
      final html = parse(
        '前\n[template=chartqa]\n'
        '[question]职业[/question]\n[answer]法师[/answer]\n\n'
        '[question]种族[/question]\n[answer][/answer]\n\n'
        '[question]阵营[/question]\n[answer]联盟[/answer]\n\n'
        '[/template]',
      );
      expect('<tr>'.allMatches(html), hasLength(4));
      expect(
        html
            .replaceAll(RegExp(r'<[^>]+>|\n'), '|')
            .replaceAll(RegExp(r'\|+'), '|'),
        '前|法师|N/A|职业|种族|联盟|阵营|',
      );
      expect(html, isNot(contains('template')));
    });

    test('空模板不会吞掉后面的正文', () {
      expect(
        parse(
          '[template=chartqa][/template]重要正文'
          '[template=chartqa][question]职业[/question][/template]',
        ),
        contains('重要正文'),
      );
    });

    test('不认识的模板、没有问题的模板显示原文', () {
      expect(
        parse('[template=other]x[/template]'),
        contains('[template=other]'),
      );
      expect(
        parse('[template=chartqa]x[/template]'),
        contains('[template=chartqa]'),
      );
    });
  });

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
        "<b>粗</b><blockquote><pre data-lang='js'><code>[i]x[/i]</code></pre>"
        '</blockquote>',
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
      expect(parse('上<br/>------<br/>下'), '上<br/><hr/><br/>下');
      expect(parse('===a===<br/>===b==='), '<h3>a</h3><br/><h3>b</h3>');
    });

    test('next to a tag count as their own line', () {
      expect(
        parse('[color=red]===标题===[/color]'),
        "<span style='color:#dd0000;'><h3>标题</h3></span>",
      );
      expect(
        parse('===标题===[code]x[/code]======'),
        '<h3>标题</h3><pre><code>x</code></pre><hr/>',
      );
      expect(
        parse('===[size=120%][color=red]标题[/color][/size]==='),
        "<h3><span style='font-size:120%;'>"
        "<span style='color:#dd0000;'>标题</span></span></h3>",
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
    test('B 站视频链接后面带弹窗播放按钮', () {
      const button =
          "<nga_bilibili_button src='https://www.bilibili.com/video/"
          "BV1GJ411x7h7'></nga_bilibili_button>";
      const url = 'https://www.bilibili.com/video/BV1GJ411x7h7/?share=1';
      expect(parse('[url]$url[/url]'), "<a href='$url'>$url</a>$button");
      expect(parse('[url=$url]名称[/url]'), "<a href='$url'>名称</a>$button");
      expect(
        parse('[url=https://b23.tv/abc123]短链[/url]'),
        "<a href='https://b23.tv/abc123'>短链</a>"
        "<nga_bilibili_button src='https://b23.tv/abc123'>"
        '</nga_bilibili_button>',
      );
      for (final other in [
        'https://www.bilibili.com/bangumi/play/ep1',
        'https://live.bilibili.com/1',
        'https://a.com/video/BV1GJ411x7h7',
      ]) {
        expect(parse('[url=$other]x[/url]'), "<a href='$other'>x</a>");
      }
    });

    test('tid / pid without an argument use the text as the id', () {
      expect(
        parse('[tid]12345[/tid]'),
        "<a href='https://bbs.nga.cn/read.php?tid=12345'>主题12345</a>"
        "<nga_topic_button tid='12345'></nga_topic_button>",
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
          "<a href='https://bbs.nga.cn/nuke.php?func=ucp&amp;uid=123' "
          "class='nga_mention'>[@$name]</a>",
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

  testWidgets('size=0 hides the text', (tester) async {
    Future<double> widthOf(String ubb) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NgaHtml(parse(ubb)),
            ),
          ),
        ),
      );
      final text = find.byType(RichText);
      return tester
          .renderObject<RenderBox>(text)
          .getMaxIntrinsicWidth(double.infinity);
    }

    // 字号为 0 时仍留有主题的字距（每字 0.25px）。
    final hidden = closeTo(await widthOf('前后'), 2);
    expect(await widthOf('前[size=0]原神Logo[/size]后'), hidden);
    expect(await widthOf('前[size=0%][b]原神Logo[/b][/size]后'), hidden);
  });

  test('double-escaped character references are decoded', () {
    expect(parse('&amp;#55357;&amp;#56832;尾'), '😀尾');
    expect(parse('&amp;#128512;'), '😀');
    expect(parse('A&amp;#8205;B'), 'A\u200DB');
    // ASCII 不还原，按用户写的编码原文显示。
    expect(htmlToPlainText(parse('&amp;#60;b&amp;#62;')), '&#60;b&#62;');
  });

  test('a url address cannot contain brackets', () {
    // 版规里常用嵌套标签展示语法，不能吞掉后面的真链接。
    expect(
      parse('[url=[size=100%]网址][/size]说明 [url=https://a.com]真链接[/url]'),
      endsWith("说明 <a href='https://a.com'>真链接</a>"),
    );
  });

  testWidgets('half of a surrogate pair does not break rendering', (
    tester,
  ) async {
    for (final half in ['&amp;#55357;', '&amp;#56832;', '&#55357;']) {
      final text = unescapeHtml('前$half后');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(children: [NgaHtml(parse('前$half后')), Text(text)]),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: half);
    }
  });

  group('line breaks next to block tags', () {
    test('one break on each inner side of quote / collapse is dropped', () {
      expect(parse('[quote]<br/>甲<br/>[/quote]'), '<blockquote>甲</blockquote>');
      expect(
        parse('[collapse=t]<br/>甲<br/>[/collapse]'),
        "<collapse title='t'>甲</collapse>",
      );
      expect(
        parse('[quote]<br/><br/>甲<br/><br/>[/quote]'),
        '<blockquote><br/>甲<br/></blockquote>',
      );
    });

    test('random blocks do not leave blank lines behind', () {
      expect(
        parse('前<br/>[randomblock]<br/>甲<br/>[/randomblock]<br/>后'),
        '前<div>甲</div>后',
      );
      expect(
        parse(
          '前<br/>[randomblock]同[/randomblock]<br/><br/>'
          '[randomblock]同[/randomblock]<br/>后',
        ),
        '前<div>同</div>后',
      );
    });
  });

  test('tag arguments may be separated by spaces', () {
    expect(
      parse('[size 120%]x[/size]'),
      "<span style='font-size:120%;'>x</span>",
    );
    expect(
      parse('[color red]x[/color][color = red]y[/color]'),
      "<span style='color:#dd0000;'>x</span><span style='color:#dd0000;'>y</span>",
    );
    expect(
      parse('[align center]x[/align]'),
      "<div style='text-align:center;'>x</div>",
    );
    // 不需要参数的标签忽略参数。
    expect(parse('[b x]y[/b]'), '<b>y</b>');
    expect(parse('[quote x]y[/quote]'), isNot(contains('<blockquote>')));
  });

  group('addresses', () {
    for (final (address, href) in [
      ('www.baidu.com', 'https://www.baidu.com'),
      ('www.a.com:8080/x', 'https://www.a.com:8080/x'),
      ('//a.com/x', 'https://a.com/x'),
      // 站外链接保留 http，站内统一 https。
      ('http://old.example.com/a', 'http://old.example.com/a'),
      ('http://bbs.nga.cn/read.php?tid=1', 'https://bbs.nga.cn/read.php?tid=1'),
      ('/read.php?tid=1', 'https://bbs.nga.cn/read.php?tid=1'),
      // App 能识别的相对地址、其他协议不改写。
      ('read.php?tid=1', 'read.php?tid=1'),
      ('mailto:a@b.com', 'mailto:a@b.com'),
    ]) {
      test('link to $address', () {
        expect(parse('[url=$address]x[/url]'), "<a href='$href'>x</a>");
        expect(parse('[url]$address[/url]'), startsWith("<a href='$href'>"));
      });
    }

    test('image without a scheme is external', () {
      expect(
        parse('[img]img.example.com/a.jpg[/img]'),
        "<img src='https://img.example.com/a.jpg' />",
      );
      expect(
        parse('[img]//img.example.com/a.jpg[/img]'),
        "<img src='https://img.example.com/a.jpg' />",
      );
      expect(
        parse('[img]mon_202402/17/a.png[/img]'),
        "<img src='https://img.nga.cn/attachments/mon_202402/17/a.png' />",
      );
    });
  });

  test('tid / pid with both ids link to the reply', () {
    const reply =
        "<a href='https://bbs.nga.cn/read.php?searchpost=1&amp;pid=456'>";
    // 网页版取较大的数作为回复 ID，不论先后。
    expect(parse('[tid=123,456,2]Reply[/tid]'), '${reply}Reply</a>');
    expect(parse('[pid=456,123,2]Reply[/pid]'), '${reply}Reply</a>');
    expect(parse('[pid]456,123[/pid]'), '$reply回复456,123</a>');
    expect(parse('[tid]123,456[/tid]'), '$reply回复123,456</a>');
    expect(
      parse('[tid=123,0,1]x[/tid]'),
      "<a href='https://bbs.nga.cn/read.php?tid=123'>x</a>"
      "<nga_topic_button tid='123'></nga_topic_button>",
    );
  });

  test('attachment names are not mistaken for unknown tags', () {
    final parsed = parse('[attach]./mon_202001/01/a.zip[/attach]');
    expect(parsed, isNot(contains('ubb-unknown')));
    expect(htmlToPlainText(parsed), contains('[a.zip]'));
  });

  test('[x] of a task list is plain text like [ ]', () {
    expect(
      parse('[list][*][ ] 甲[*][x] 乙[*][X] 丙[/list]'),
      allOf(contains('[ ] 甲'), contains('[x] 乙'), contains('[X] 丙')),
    );
    expect(parse('[x] 甲 [y]'), "[x] 甲 <span class='ubb-unknown'>[y]</span>");
  });

  test('an empty [h] is a divider like ======', () {
    expect(parse('甲[h][/h]乙'), '甲<hr/>乙');
  });

  testWidgets('a table is not followed by a blank line', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NgaHtml(parse('[table][tr][td]甲[/td][/tr][/table]<br/>后')),
        ),
      ),
    );
    final gap =
        tester.getTopLeft(find.textContaining('后', findRichText: true)).dy -
        tester.getBottomLeft(find.byType(HtmlTable)).dy;
    // 只剩表格自身 8px 的下边距。
    expect(gap, lessThan(10));
  });

  group('entities typed by the user are not decoded twice', () {
    for (final (source, shown) in [
      ('&amp;lt;b&amp;gt;y&amp;lt;/b&amp;gt;', '&lt;b&gt;y&lt;/b&gt;'),
      ('&amp;amp;lt;', '&amp;lt;'),
      ('A&amp;nbsp;B &amp;quot;', 'A&nbsp;B &quot;'),
      ('[quote]&amp;#x3c;[/quote]', '&#x3c;'),
      ('[code]&amp;lt;b&amp;gt;[/code]', '&lt;b&gt;'),
      ('[foo&amp;lt;]', '[foo&lt;]'),
      ('AT&amp;T; a &amp; b', 'AT&T; a & b'),
    ]) {
      test(source, () {
        expect(htmlToPlainText(parse(source)), shown);
        expect(htmlToPlainText(NgaContentParser.parseComment(source)), shown);
      });
    }

    test('in links and mentions keep the real address', () {
      expect(
        parse('[url]https://a.com/?x=1&amp;lt;=2[/url]'),
        startsWith("<a href='https://a.com/?x=1&amp;lt;=2'>"),
      );
      expect(parse('[@A&amp;lt;]'), contains('username=A%26lt%3B'));
    });
  });

  group('escaped angle brackets stay as text', () {
    for (final (source, shown) in [
      ('List&lt;String&gt; 尾', 'List<String> 尾'),
      ('&lt;b&gt;x&lt;/b&gt;', '<b>x</b>'),
      ('&#60;b&#62;x', '<b>x'),
      ('&lt;br/&gt;同一行', '<br/>同一行'),
      ('[b]Map&lt;K, V&gt;[/b]', 'Map<K, V>'),
      ('[quote]a&lt;b&gt;c[/quote]', 'a<b>c'),
      ('[code]List&lt;String&gt; a;[/code]', 'List<String> a;'),
      ('[url=https://a.com]&lt;i&gt;x[/url]', '<i>x'),
      ('[table][tr][td]&lt;td&gt;[/td][/tr][/table]', '<td>'),
      ('[foo&lt;b&gt;]', '[foo<b>]'),
    ]) {
      test(source, () {
        expect(htmlToPlainText(parse(source)), shown);
        expect(htmlToPlainText(NgaContentParser.parseComment(source)), shown);
      });
    }

    test('cannot inject elements', () {
      final parsed = parse(
        '&lt;img src=x&gt;[collapse=&lt;img src=x&gt;]a[/collapse]',
      );
      expect(parsed, isNot(contains('<img')));
      expect(parsed, contains("<collapse title='&lt;img src=x&gt;'>"));
    });

    test('in a mention use the real character', () {
      final parsed = parse('[@A&lt;b]');
      expect(parsed, contains('username=A%3Cb'));
      expect(htmlToPlainText(parsed), '[@A<b]');
    });

    test('in the quoted post of a reply', () {
      final cache = NgaContentParser.buildQuoteBodyCache([
        (pid: 1, content: '甲&lt;i&gt;乙[code]a&lt;b&gt;c[/code]'),
      ]);
      final parsed = NgaContentParser.parse(
        '[b]Reply to [pid=1,2,1]Reply[/pid] Post by [uid=3]丙[/uid] '
        '(2026-01-01 00:00)[/b]<br/>答',
        quoteBodyByPid: cache,
      );
      expect(parsed, contains('甲&lt;i&gt;乙<pre><code>a&lt;b&gt;c</code>'));
    });
  });

  group('random blocks', () {
    test('an unclosed tag before a long blank run stays fast', () {
      for (final blank in [' ', '\u3000', '<br/>', '<br/> ']) {
        final sw = Stopwatch()..start();
        parse('[randomblock]${blank * 600}[/b]');
        expect(sw.elapsedMilliseconds, lessThan(150), reason: blank);
      }
    });

    test('around list items or table rows are not wrapped', () {
      expect(
        parse('[list][randomblock][*]a[*]b[/randomblock][*]c[/list]'),
        '<ul><li>a</li><li>b</li><li>c</li></ul>',
      );
      expect(
        parse(
          '[list]<br/>[randomblock]<br/>[*]a<br/>[/randomblock]<br/>'
          '[*]c<br/>[/list]',
        ),
        isNot(contains('<div>')),
      );
      expect(
        parse('[table][randomblock][tr][td]a[/td][/tr][/randomblock][/table]'),
        parse('[table][tr][td]a[/td][/tr][/table]'),
      );
    });
  });

  group('bracketed words that look like tags', () {
    test('stay as text without a matching closing tag', () {
      for (final text in [
        '我在[B 站]看到的，去[U 盘]里找',
        'NBA[size M]号',
        '[I think so] 后文',
        '[color red]后文',
      ]) {
        expect(parse(text), text);
      }
      // 闭合标签属于真正的 [b]，不论先后。
      expect(parse('[B 站][b]粗[/b]'), '[B 站]<b>粗</b>');
      expect(parse('[b]粗[B 站]体[/b]'), '<b>粗[B 站]体</b>');
    });

    test('are tags when closed', () {
      expect(parse('[b x]粗[/b]'), '<b>粗</b>');
      expect(parse('[b][b x]粗[/b][/b]'), '<b><b>粗</b></b>');
      // 没写参数分隔空格的标签未闭合时，仍作用到末尾。
      expect(parse('[b]粗'), '<b>粗</b>');
    });
  });

  test('only addresses that look like a host get https://', () {
    for (final (address, href) in [
      ('tel:10086', 'tel:10086'),
      ('?tid=1', '?tid=1'),
      ('#pid1Anchor', '#pid1Anchor'),
      ('./read.php?tid=1', './read.php?tid=1'),
      ('随便写的文字', '随便写的文字'),
      ('a.com', 'https://a.com'),
      ('中文.com/x', 'https://中文.com/x'),
      ('1.2.3.4:80/x', 'https://1.2.3.4:80/x'),
      ('bbs.nga.cn?tid=1', 'https://bbs.nga.cn?tid=1'),
    ]) {
      expect(parse('[url=$address]x[/url]'), "<a href='$href'>x</a>");
    }
  });
}
