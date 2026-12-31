import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/linkroute/link_route.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/nga_crypt.dart';

import '../../test_utils/widget_test_helpers.dart';

/// [html] 里表格的最大嵌套层数。
int _tableDepth(String html) {
  int depthOf(dom.Node node) =>
      node.nodes.map(depthOf).fold(0, math.max) +
      (node is dom.Element && node.localName == 'table' ? 1 : 0);

  return depthOf(html_parser.parseFragment(html));
}

/// 对齐网页版 js_bbscode_core.js 的标签支持。
void main() {
  setUp(NgaContentParser.clearCache);

  group('table', () {
    test('table width option is kept for the renderer', () {
      String openTag(String options) => RegExp(r'<table[^>]*>')
          .stringMatch(NgaContentParser.parse('[table$options][td]A[/table]'))!;

      expect(openTag(''), '<table>');
      expect(openTag(' 60'), "<table data-width='60'>");
      expect(openTag(' width=auto'), "<table data-width='auto'>");
      expect(openTag(' width=20em'), "<table data-width='auto'>");
      expect(
        openTag(' noborder width=50'),
        "<table class='noborder' data-width='50'>",
      );
    });

    test('options on table / tr / td are parsed', () {
      final parsed = NgaContentParser.parse(
        '[table noborder][tr th][td colspan2 width50]表头[/td][/tr]'
        '[tr][td rowspan=3]A[/td][td 20]B[/td][/tr][/table]',
      );
      expect(parsed, contains("<table class='noborder'><tbody>"));
      expect(parsed, contains("<tr class='th'>"));
      expect(parsed, contains("<td style='width:50%;' colspan='2'>表头</td>"));
      expect(parsed, contains("<td rowspan='3'>A</td>"));
      expect(parsed, contains("<td style='width:20%;'>B</td>"));
      expect(parsed, isNot(contains('[table')));
      expect(parsed, isNot(contains('[tr')));
    });

    test('unclosed and stray tags still produce balanced html', () {
      final parsed = NgaContentParser.parse(
        '[table][td]A[td]B[/tr][/td][/table]后文',
      );
      expect(
        parsed,
        "<div><table><tbody><tr><td>A</td><td>B</td></tr>"
        '</tbody></table></div>后文',
      );

      final unclosed = NgaContentParser.parse('[table][tr][td]A');
      expect(unclosed, endsWith('<td>A</td></tr></tbody></table></div>'));
    });

    test('tr / td outside a table and look-alike tags are left alone', () {
      final parsed = NgaContentParser.parse('[td]x[/td] [trick]');
      expect(parsed, isNot(contains('<td>')));
      expect(parsed, contains('[trick]'));
    });

    test('table end keeps two line breaks after a following br', () {
      final parsed = NgaContentParser.parse(
        '[table][tr][td]A[/td][/tr][/table]<br/>后文',
      );
      expect(parsed, contains('</table></div>'));
    });

    group('nesting limit', () {
      String nested(int levels, String inner) => [
        for (var i = 0; i < levels; i++) '[table][tr][td]$i层',
        inner,
        '[/td][/tr][/table]' * levels,
      ].join();

      test('tables up to the limit are kept', () {
        for (var levels = 1; levels <= 5; levels++) {
          final parsed = NgaContentParser.parse(nested(levels, '内'));
          expect(_tableDepth(parsed), levels);
          expect(parsed, isNot(contains('<br/>')));
        }
      });

      test('deeper tables are flattened into lines without losing text', () {
        final parsed = NgaContentParser.parse(
          nested(
            5,
            '前[table 50 noborder]<br/>[tr th]<br/>[td20]甲[/td]<br/>'
            '[td colspan=2]乙[/td][/tr]<br/>[tr][td]丙[td][b]丁[/b]'
            '[table][td]戊[/table][/td][/tr][/table]后',
          ),
        );
        expect(_tableDepth(parsed), 5);
        expect(
          parsed,
          contains('<td>4层前<br/>甲 乙<br/>丙 <b>丁</b><br/>戊<br/>后</td>'),
        );
      });

      test('a sibling table after a flattened one is still a table', () {
        final parsed = NgaContentParser.parse(
          '${nested(7, '内')}[table][tr][td]后[/td][/tr][/table]',
        );
        expect(_tableDepth(parsed), 5);
        expect(
          parsed,
          endsWith(
            '<div><table><tbody><tr><td>后</td></tr></tbody></table></div>',
          ),
        );
      });

      test('blocks between the tables do not reset the depth', () {
        final parsed = NgaContentParser.parse(
          '${'[table][tr][td][quote][collapse=标题]' * 20}内'
          '${'[/collapse][/quote][/td][/tr][/table]' * 20}',
        );
        expect(_tableDepth(parsed), 5);
        expect('<blockquote>'.allMatches(parsed), hasLength(20));
        expect(parsed, contains('内'));
      });

      for (final (name, ubb) in [
        ('unclosed', '${'[table][td]' * 500}内'),
        ('closed', nested(500, '内')),
      ]) {
        // 单元格每次按两种宽度排版，不限制层数时耗时随层数翻倍，页面会卡死。
        testWidgets('500 $name levels still render', (tester) async {
          final parsed = NgaContentParser.parse(ubb);
          // 同步排版卡死时测试超时不会生效，先确认层数再渲染。
          expect(_tableDepth(parsed), 5);
          await pumpContent(tester, NgaHtml(parsed));

          expect(tester.takeException(), isNull);
          expect(find.textContaining('内', findRichText: true), findsOneWidget);
        });
      }
    });
  });

  test('fid / stid become forum links', () {
    final parsed = NgaContentParser.parse(
      '[fid=7]艾泽拉斯议事厅[/fid] [stid=123]合集名[/stid] '
      '[fid]7[/fid] [STID]5[/STID] [fid=]abc[/fid] '
      '[fid=-7]网事杂谈[/fid] [fid]-7[/fid]',
    );
    expect(parsed, contains("thread.php?fid=7'>艾泽拉斯议事厅</a>"));
    expect(parsed, contains("thread.php?stid=123'>合集名</a>"));
    expect(parsed, contains("thread.php?fid=7'>版面7</a>"));
    expect(parsed, contains("thread.php?stid=5'>合集5</a>"));
    expect(parsed, contains('[fid=]abc[/fid]'));
    expect(parsed, contains("thread.php?fid=-7'>网事杂谈</a>"));
    expect(parsed, contains("thread.php?fid=-7'>版面-7</a>"));
  });

  test('sup / sub map to html tags', () {
    final parsed = NgaContentParser.parse('x[sup]2[/sup] H[sub]2[/sub]O');
    expect(parsed, 'x<sup>2</sup> H<sub>2</sub>O');
  });

  group('code', () {
    String code(String source) => NgaContentParser.parse(source);

    test('keeps the language as an attribute of the block', () {
      expect(
        code('[code=js]var a = 1;[/code]'),
        "<pre data-lang='js'><code>var a = 1;</code></pre>",
      );
      expect(
        code('[code=C++]int a;[/code]'),
        "<pre data-lang='c++'><code>int a;</code></pre>",
      );
    });

    test('has no language when it is missing or not a plain name', () {
      for (final open in [
        '[code]',
        '[code=]',
        "[code=' onclick='x]",
        '[code=&lt;b&gt;]',
        '[code=${'a' * 21}]',
      ]) {
        expect(
          code('${open}x[/code]'),
          '<pre><code>x</code></pre>',
          reason: open,
        );
      }
    });

    test('drops only the line breaks next to the tags', () {
      expect(
        code('[code]<br/><br/>  a<br/><br/>b<br/>[/code]'),
        '<pre><code>\n  a\n\nb</code></pre>',
      );
    });

    test('restores the em spaces used for indentation', () {
      expect(
        code('[code]\u2003\u2003a\u2003b[/code]'),
        '<pre><code>    a\u2003b</code></pre>',
      );
    });
  });

  test('media behaves like flash, attachments use the attachment host', () {
    final parsed = NgaContentParser.parse(
      '[media]https://example.com/a.mp4[/media] '
      '[media=audio]https://example.com/b[/media] '
      '[flash=video]./mon_202611/17/abc.mp4[/flash]',
    );
    expect(
      parsed,
      contains(
        "<nga_video src='https://example.com/a.mp4' external='1' mode='controls'></nga_video>",
      ),
    );
    expect(
      parsed,
      contains(
        "<nga_audio src='https://example.com/b' external='1'></nga_audio>",
      ),
    );
    expect(
      parsed,
      contains(
        "<nga_video src='https://img.nga.cn/attachments/mon_202611/17/abc.mp4' external='0' mode='controls'></nga_video>",
      ),
    );
    expect(parsed, isNot(contains('[media')));
  });

  test('flash/media/img video outputs nga_video tag with NGA play mode', () {
    final parsed = NgaContentParser.parse(
      '[flash=video]./mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4[/flash] '
      '[flash=video]./mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4[/flash] '
      '[img]./mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4[/img] '
      '[img]./mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4.org.jpg[/img] '
      '[flash=video]https://player.bilibili.com/player.html?bvid=BV1WHag6DE77[/flash]',
    );
    // 797KB (<1024KB) 站内视频 → autoplayOnce (mode='auto') + poster + 尺寸
    expect(
      parsed,
      contains(
        "<nga_video src='https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4' "
        "external='0' mode='auto' "
        "poster='https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4.medium.jpg' "
        "width='320' height='320'></nga_video>",
      ),
    );
    // >2MB (>=1024KB) 站内视频 → standardPlayer (mode='controls') + poster
    expect(
      parsed,
      contains(
        "<nga_video src='https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4' "
        "external='0' mode='controls' "
        "poster='https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4.medium.jpg' "
        "width='320' height='229'></nga_video>",
      ),
    );
    // [img] 里的 .gif.mp4（含误带 .org.jpg 清洗）→ autoplayLoop (mode='loop')
    expect(
      parsed,
      contains(
        "<nga_video src='https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4' "
        "external='0' mode='loop' "
        "poster='https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4.medium.jpg' "
        "width='536' height='958'></nga_video>",
      ),
    );
    expect(parsed, isNot(contains('.gif.mp4.org.jpg')));
    // B 站外链播放器换成可在楼层内播放的标签
    expect(
      parsed,
      contains(
        "<nga_bilibili src='https://www.bilibili.com/video/BV1WHag6DE77'></nga_bilibili>",
      ),
    );

    final previewParsed = NgaContentParser.parse(
      '[flash=video]./mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4[/flash] '
      '[media]https://example.com/a.mp4[/media]',
      noImg: true,
    );
    expect(
      previewParsed,
      contains(
        "href='https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4'>[视频]</a>",
      ),
    );
    expect(
      previewParsed,
      contains("href='https://example.com/a.mp4'>[站外视频]</a>"),
    );
    expect(previewParsed, isNot(contains('<nga_video')));
  });

  test('flash/media audio outputs nga_audio tag with external attribute', () {
    final parsed = NgaContentParser.parse(
      '[flash=audio]./mon_202611/17/bgm.mp3[/flash] '
      '[flash]./mon_202611/17/sfx.aac?filename=sfx.aac[/flash] '
      '[flash=audio]https://img.nga.178.com/attachments/mon_202611/17/old.mp3[/flash] '
      '[flash]https://cdn.example.com/song.mp3[/flash]',
    );
    expect(
      parsed,
      contains(
        "<nga_audio src='https://img.nga.cn/attachments/mon_202611/17/bgm.mp3' external='0'></nga_audio>",
      ),
    );
    expect(
      parsed,
      contains(
        "<nga_audio src='https://img.nga.cn/attachments/mon_202611/17/sfx.aac?filename=sfx.aac' external='0'></nga_audio>",
      ),
    );
    expect(
      parsed,
      contains(
        "<nga_audio src='https://img.nga.cn/attachments/mon_202611/17/old.mp3' external='0'></nga_audio>",
      ),
    );
    expect(
      parsed,
      contains(
        "<nga_audio src='https://cdn.example.com/song.mp3' external='1'></nga_audio>",
      ),
    );

    final previewParsed = NgaContentParser.parse(
      '[flash=audio]./mon_202611/17/bgm.mp3[/flash] '
      '[media=audio]https://example.com/b.mp3[/media]',
      noImg: true,
    );
    expect(
      previewParsed,
      contains(
        "href='https://img.nga.cn/attachments/mon_202611/17/bgm.mp3'>[音频]</a>",
      ),
    );
    expect(
      previewParsed,
      contains("href='https://example.com/b.mp3'>[站外音频]</a>"),
    );
    expect(previewParsed, isNot(contains('<nga_audio')));
  });

  test('tag names are case insensitive', () {
    final parsed = NgaContentParser.parse(
      '[B]粗[/B] [I]斜[/I] [DEL]删[/DEL] [URL]https://a.com[/URL] '
      '[IMG]https://a.com/x.png[/IMG] [CODE]c[/CODE] [QUOTE]q[/QUOTE] '
      '[COLLAPSE=t]内容[/COLLAPSE] [ALIGN=center]中[/ALIGN]',
    );
    expect(parsed, contains('<b>粗</b>'));
    expect(parsed, contains('<i>斜</i>'));
    expect(parsed, contains('<del>删</del>'));
    expect(parsed, contains("<a href='https://a.com'>https://a.com</a>"));
    expect(parsed, contains("<img src='https://a.com/x.png' />"));
    expect(parsed, contains('<pre><code>c</code></pre>'));
    expect(parsed, contains('<blockquote>q</blockquote>'));
    expect(parsed, contains("<collapse title='t'>内容</collapse>"));
    expect(parsed, contains("<div style='text-align:center;'>中</div>"));
    expect(parsed, isNot(contains('ubb-unknown')));
    expect(NgaContentParser.parse('[L]左[/L]'), contains('<nga_float'));
  });

  test('color with bg prefix becomes a colored block', () {
    final parsed = NgaContentParser.parse(
      '[color=bgred]红底[/color] [color=BGRoyalBlue]蓝底[/color] '
      '[color=bgfoo]未知[/color]',
    );
    expect(
      parsed,
      contains("<span style='background-color:red;color:white;'>红底</span>"),
    );
    expect(
      parsed,
      contains(
        "<span style='background-color:royalblue;color:white;'>蓝底</span>",
      ),
    );
    expect(parsed, contains("<span style='color:bgfoo;'>未知</span>"));
  });

  group('format tag stack', () {
    test('color supports nested named, hex, rgb/rgba and bg blocks', () {
      // Issue #102：双重颜色及内层闭合后残留外层颜色文本
      expect(
        NgaContentParser.parse('[color=teal][color=green]内层[/color]”[/color]'),
        "<span style='color:teal;'><span style='color:#3d9f0e;'>内层</span>”</span>",
      );
      expect(
        NgaContentParser.parse(
          '[color=bgred]底[color=yellow]黄[color=#0f0]三[/color]'
          '[color=#00ff0080]八[/color]'
          '[color=rgba(10, 20, 30, 0.5)]透[/color][/color][/color]',
        ),
        "<span style='background-color:red;color:white;'>底"
        "<span style='color:yellow;'>黄"
        "<span style='color:#0f0;'>三</span>"
        "<span style='color:#00ff0080;'>八</span>"
        "<span style='color:rgba(10, 20, 30, 0.5);'>透</span>"
        '</span></span>',
      );
      // 跨 <br/> 的嵌套颜色不断裂
      expect(
        NgaContentParser.parse(
          '[color=teal]一<br/>[color=green]二<br/>三[/color]<br/>四[/color]',
        ),
        "<span style='color:teal;'>一<br/>"
        "<span style='color:#3d9f0e;'>二<br/>三</span><br/>四</span>",
      );
      // 参数空白与大小写不敏感
      expect(
        NgaContentParser.parse('[COLOR= Teal ][Color=Green]字[/color][/COLOR]'),
        "<span style='color:teal;'><span style='color:#3d9f0e;'>字</span></span>",
      );
    });

    test(
      'size, font and align support arbitrary nesting and normalization',
      () {
        expect(
          NgaContentParser.parse(
            '[size=120%]外[size=500%]超大[size=4px]极小[/size][/size]尾[/size]',
          ),
          "<span style='font-size:120%;'>外"
          "<span style='font-size:400%;'>超大"
          "<span style='font-size:8px;'>极小</span></span>尾</span>",
        );
        expect(
          NgaContentParser.parse('[size= 16 ]a[SIZE=150%]b[/size][/SIZE]'),
          "<span style='font-size:16%;'>a"
          "<span style='font-size:150%;'>b</span></span>",
        );
        expect(
          NgaContentParser.parse(
            '[font=宋体]宋[font=Courier New]等[font=楷体]楷[/font][/font]尾[/font]',
          ),
          "<span style='font-family:Times New Roman, SimSun, serif;'>宋"
          "<span style='font-family:Courier New, monospace;'>等"
          "<span style='font-family:Kaiti SC, STKaiti, serif;'>楷</span>"
          '</span>尾</span>',
        );
        expect(
          NgaContentParser.parse(
            '[align=left]左[align=center]中[align=right]右'
            '[align=justify]齐[/align][/align][/align][/align]',
          ),
          "<div style='text-align:left;'>左"
          "<div style='text-align:center;'>中"
          "<div style='text-align:right;'>右"
          "<div style='text-align:justify;'>齐</div></div></div></div>",
        );
        expect(
          NgaContentParser.parse('[ALIGN= Center ]中[/Align]'),
          "<div style='text-align:center;'>中</div>",
        );
      },
    );

    test('all parameterless tags and upup support same-tag nesting', () {
      for (final tag in ['b', 'i', 'u', 'del', 'sup', 'sub']) {
        expect(
          NgaContentParser.parse('[$tag]外[$tag]内[/$tag]尾[/$tag]'),
          '<$tag>外<$tag>内</$tag>尾</$tag>',
          reason: 'nested [$tag]',
        );
      }
      expect(
        NgaContentParser.parse(
          '[quote]一[quote]二[quote]三[/quote][/quote][/quote]',
        ),
        '<blockquote>一<blockquote>二<blockquote>三</blockquote></blockquote></blockquote>',
      );
      expect(
        NgaContentParser.parse(
          '[upup]外[upup=1]中[upup foo]内[/upup][/upup][/upup]',
        ),
        '<b>外<b>中<b>内</b></b></b>',
      );
      // 大小写混合全套嵌套
      expect(
        NgaContentParser.parse(
          '[B][i][U][DEL][Sup][sUb][UPUP=1][QuOtE]合[/quote][/upup][/SUB][/SUP][/del][/u][/I][/b]',
        ),
        '<b><i><u><del><sup><sub><b><blockquote>合</blockquote></b></sub></sup></del></u></i></b>',
      );
    });

    test('invalid args and half-open tags do not break outer tags', () {
      // 无效 color / size / align 嵌套在内层不误关外层合法标签
      expect(
        NgaContentParser.parse('[color=teal][color=123]文本[/color]外[/color]'),
        "<span style='color:teal;'>文本外</span>",
      );
      expect(
        NgaContentParser.parse(
          '[color=teal][color=rgb(1,2)]a[/color][color=   ]b[/color]c[/color]',
        ),
        "<span style='color:teal;'>abc</span>",
      );
      expect(
        NgaContentParser.parse(
          '[size=120%][size=abc]a[/size][size=0px]b[/size][size=-10%]c[/size]尾[/size]',
        ),
        "<span style='font-size:120%;'>abc尾</span>",
      );
      expect(
        NgaContentParser.parse(
          '[align=center][align=middle]中[/align][align=123]数[/align]尾[/align]',
        ),
        "<div style='text-align:center;'>中数尾</div>",
      );
      // 未闭合的无效开标签在末尾不产生孤立闭标签
      expect(
        NgaContentParser.parse('[color=123][size=abc][align=middle]纯文本'),
        '纯文本',
      );
      // 空参数开标签保留原文（不匹配带参开标签），不误配
      expect(
        NgaContentParser.parse(
          '[color=]a[/color] [size=]b[/size] [align=]c[/align]',
        ),
        '[color=]a [size=]b [align=]c',
      );
      // 半截开标签套合法内层开标签：排除 `[` 避免吞掉内层标签
      expect(
        NgaContentParser.parse('[color=foo[color=red]红[/color]'),
        "[color=foo<span style='color:#dd0000;'>红</span>",
      );
    });

    test('tags sharing HTML closing tags never cross-close each other', () {
      // color / size / font 共用 </span>，孤立闭标签不误关外层
      expect(
        NgaContentParser.parse('[color=teal]甲[/size][/font]乙[/color]'),
        "<span style='color:teal;'>甲乙</span>",
      );
      expect(
        NgaContentParser.parse('[size=120%]甲[/color][/font]乙[/size]'),
        "<span style='font-size:120%;'>甲乙</span>",
      );
      expect(
        NgaContentParser.parse('[font=宋体]甲[/color][/size]乙[/font]'),
        "<span style='font-family:Times New Roman, SimSun, serif;'>甲乙</span>",
      );
      expect(
        NgaContentParser.parse(
          '[color=red][size=120%][font=宋体]全[/font]退f[/size]退s[/color]',
        ),
        "<span style='color:#dd0000;'><span style='font-size:120%;'>"
        "<span style='font-family:Times New Roman, SimSun, serif;'>全</span>"
        '退f</span>退s</span>',
      );
      // b 与 upup 共用 </b>，各自按标签名独立配对
      expect(NgaContentParser.parse('[b]粗[/upup]仍粗[/b]'), '<b>粗仍粗</b>');
      expect(NgaContentParser.parse('[upup]顶[/b]仍顶[/upup]'), '<b>顶仍顶</b>');
    });

    test(
      'stray closing tags are dropped and unclosed tags auto-close LIFO',
      () {
        // 全部 12 种孤立闭标签均丢弃
        expect(
          NgaContentParser.parse(
            '前[/color][/align][/size][/font][/b][/i][/u][/del][/sup][/sub][/upup][/quote]后',
          ),
          '前后',
        );
        // 多余闭合标签不影响前面已正确配对的标签
        expect(
          NgaContentParser.parse('前[/color][color=red]红[/color][/color]后'),
          "前<span style='color:#dd0000;'>红</span>后",
        );
        expect(
          NgaContentParser.parse('[quote]外[quote]内[/quote]尾[/quote][/quote]'),
          '<blockquote>外<blockquote>内</blockquote>尾</blockquote>',
        );
        // 未闭合多层嵌套严格按 LIFO 顺序补齐，未闭合的 [sup] / [sub] 丢弃
        expect(
          NgaContentParser.parse(
            '[quote][align=center][b][i][u][del][sup][sub][upup]'
            '[color=red][size=120%][font=宋体]文',
          ),
          "<blockquote><div style='text-align:center;'>"
          '<b><i><u><del><b>'
          "<span style='color:#dd0000;'><span style='font-size:120%;'>"
          "<span style='font-family:Times New Roman, SimSun, serif;'>文"
          '</span></span></span></b></del></u></i></b>'
          '</div></blockquote>',
        );
        // 外层未闭合 + 内层已闭合
        expect(
          NgaContentParser.parse('[color=teal][color=green]文本[/color]'),
          "<span style='color:teal;'><span style='color:#3d9f0e;'>文本</span></span>",
        );
      },
    );

    test(
      'cross-nested format tags close independently without leaking UBB',
      () {
        expect(
          NgaContentParser.parse('[b][color=red]甲[/b]乙[/color]'),
          "<b><span style='color:#dd0000;'>甲</b>乙</span>",
        );
        expect(
          NgaContentParser.parse('[size=120%][color=red]甲[/size]乙[/color]'),
          "<span style='font-size:120%;'><span style='color:#dd0000;'>甲</span>乙</span>",
        );
        expect(
          NgaContentParser.parse('[i][u][del]A[/i]B[/u]C[/del]'),
          '<i><u><del>A</i>B</u>C</del>',
        );
        expect(
          NgaContentParser.parse('[quote][b]A[/quote]B[/b]'),
          '<blockquote><b>A</blockquote>B</b>',
        );
      },
    );

    test(
      'truncated format tags in cached quote do not leak into reply body',
      () {
        const header =
            '[b]Reply to [pid=2,1,1]Reply[/pid] Post by '
            '[uid=3]示例用户[/uid] (2000-01-01 00:00)[/b]';
        final html = NgaContentParser.parse(
          '$header<br/>[color=blue]回复[/color]',
          quoteBodyByPid: const {2: '[color=teal][b][size=120%]被截断的摘要'},
        );
        expect(
          html,
          contains(
            "<span style='color:teal;'><b><span style='font-size:120%;'>"
            '被截断的摘要</span></b></span></nga_quote>'
            "<br/><span style='color:#0066bb;'>回复</span>",
          ),
        );
      },
    );
  });

  test('nested collapse blocks pair inner-to-outer and keep unclosed ones', () {
    expect(
      NgaContentParser.parse(
        '[collapse=外层]外[collapse=内层]内[/collapse]尾[/collapse]',
      ),
      "<collapse title='外层'>外<collapse title='内层'>内</collapse>尾</collapse>",
    );
    expect(
      NgaContentParser.parse('[collapse]外[collapse=内]内[/collapse]尾[/collapse]'),
      "<collapse>外<collapse title='内'>内</collapse>尾</collapse>",
    );
    expect(
      NgaContentParser.parse('[collapse=外]外[collapse]内[/collapse]尾[/collapse]'),
      "<collapse title='外'>外<collapse>内</collapse>尾</collapse>",
    );
    // 外层未闭合保留原文，内层已闭合正常转换
    expect(
      NgaContentParser.parse('[collapse=未闭合]前[collapse=内]中[/collapse]后'),
      "[collapse=未闭合]前<collapse title='内'>中</collapse>后",
    );
  });

  test('forum link route matches fid and stid', () {
    expect(
      NgaLinkParser.parse('https://bbs.nga.cn/thread.php?fid=7'),
      const ForumLinkTarget(id: 7, isStid: false),
    );
    expect(
      NgaLinkParser.parse('/thread.php?fid=-7'),
      const ForumLinkTarget(id: -7, isStid: false),
    );
    expect(
      NgaLinkParser.parse('/thread.php?stid=123&page=2'),
      const ForumLinkTarget(id: 123, isStid: true),
    );
    expect(
      NgaLinkParser.parse('/read.php?tid=7'),
      isNot(isA<ForumLinkTarget>()),
    );
  });

  testWidgets('noborder table and header row render', (tester) async {
    final parsed = NgaContentParser.parse(
      '[table noborder][tr th][td]表头[/td][/tr][tr][td]内容[/td][/tr][/table]',
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NgaHtml(parsed))));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('表头', findRichText: true), findsOneWidget);
    expect(find.textContaining('内容', findRichText: true), findsOneWidget);
    final header = tester.widget<RichText>(
      find.textContaining('表头', findRichText: true),
    );
    final headerWeights = <FontWeight?>[];
    header.text.visitChildren((span) {
      if (span is TextSpan && (span.text?.contains('表头') ?? false)) {
        headerWeights.add(span.style?.fontWeight);
      }
      return true;
    });
    expect(headerWeights, contains(FontWeight.bold));
  });

  group('second batch', () {
    test('---title--- becomes h5, ===title=== becomes h3', () {
      expect(NgaContentParser.parse('---小标题---<br/>正文'), '<h5>小标题</h5><br/>正文');
      expect(
        NgaContentParser.parse('前文<br/>----- 标题 -----<br/>后文'),
        '前文<br/><h5>标题</h5><br/>后文',
      );
      // 标题为空即细分隔
      expect(NgaContentParser.parse('a<br/>------<br/>b'), 'a<br/><hr/><br/>b');
      // 不独占一行、不能跨行的不处理
      expect(NgaContentParser.parse('a ---x--- b'), 'a ---x--- b');
      expect(NgaContentParser.parse('---a<br/>b---'), '---a<br/>b---');
      expect(NgaContentParser.parse('===标题==='), '<h3>标题</h3>');
    });

    test('img with parameter aligns with NGA web imgGen semantics', () {
      final parsed = NgaContentParser.parse(
        '[img0]https://a.com/x.png[/img] '
        '[img0]./mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg[/img] '
        '[img50]./mon_202611/17/mid.jpg[/img] '
        '[IMG100]./mon_202611/17/z.jpg[/IMG] '
        '[img-50]https://a.com/y.png[/img] '
        '[img150]https://a.com/over.png[/img]',
      );
      expect(
        parsed,
        contains("<nga_img_button src='https://a.com/x.png'></nga_img_button>"),
      );
      expect(
        parsed,
        contains(
          "<nga_img_button src='https://img.nga.cn/attachments/mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg' size='64K'></nga_img_button>",
        ),
      );
      expect(
        parsed,
        contains(
          "<img src='https://img.nga.cn/attachments/mon_202611/17/mid.jpg' style='width: 49.9%;' />",
        ),
      );
      expect(
        parsed,
        contains(
          "<img src='https://img.nga.cn/attachments/mon_202611/17/z.jpg' style='width: 99.9%;' />",
        ),
      );
      expect(parsed, contains("<img src='https://a.com/y.png' />"));
      expect(parsed, contains("<img src='https://a.com/over.png' />"));
      expect(parsed, isNot(contains('[img')));

      // 无图模式下 [img0] 与 [img50] 均退化为链接
      final noImgParsed = NgaContentParser.parse(
        '[img0]https://a.com/x.png[/img] [img50]https://a.com/y.png[/img]',
        noImg: true,
      );
      expect(
        noImgParsed,
        "<a href='https://a.com/x.png'>[图片]</a> "
        "<a href='https://a.com/y.png'>[图片]</a>",
      );
    });

    test('crypt becomes a password block carrying the cipher', () {
      // 由网页版算法（JS escape + RC4）独立生成的密文
      const cipher = 'h%9D%12%0BK%13^{~|=(:~';
      final parsed = NgaContentParser.parse('前[crypt]$cipher[/crypt]后');
      expect(
        parsed,
        "前<nga_crypt data='${NgaCrypt.toHex(cipher)}'></nga_crypt>后",
      );
      expect(NgaCrypt.fromHex(NgaCrypt.toHex(cipher)), cipher);
      // 楼层参数一并带上，解密后按同样参数解析
      expect(
        NgaContentParser.parse(
          '[crypt]$cipher[/crypt]',
          authorId: 1,
          tid: 2,
          pid: 3,
        ),
        "<nga_crypt data='${NgaCrypt.toHex(cipher)}' author='1' tid='2' "
        "pid='3'></nga_crypt>",
      );
      expect(
        NgaContentParser.parse('[crypt]<b>[/crypt]'),
        '<nga_crypt></nga_crypt>',
      );
    });

    test('crypt decrypts like the web version', () {
      expect(NgaCrypt.decrypt('123456', 'h%9D%12%0BK%13^{~|=(:~'), 'hello 世界');
      expect(
        NgaCrypt.decrypt(
          '密码pw',
          '])})`(}=(!;,(,=!%D2E%0D=?{?^}#|%A7%83y%98y%ED%EC%81P',
        ),
        '隐藏内容[b]粗体[/b] abc!',
      );
      expect(
        NgaCrypt.decrypt('wrong', 'h%9D%12%0BK%13^{~|=(:~'),
        isNot('hello 世界'),
      );
      expect(NgaCrypt.decrypt('', 'abc'), isNull);
      expect(NgaCrypt.decrypt('pw', 'a<b'), isNull);
      const plain = '多行\n[url]https://a.com[/url] 😀';
      expect(NgaCrypt.decrypt('k', NgaCrypt.encrypt('k', plain)), plain);
    });

    test('headline merges slides and text items into one block', () {
      final parsed = NgaContentParser.parse(
        '正文<br/>[headline][img]https://a.com/1.jpg[/img]'
        '[url=https://a.com/p]标题一[/url][/headline]<br/>'
        '[headline][tid=123]标题二[/tid][/headline]'
        '[HEADLINE][hltxt]纯文字[collapse=图][img]https://a.com/2.jpg[/img]'
        '[/collapse][/hltxt][/HEADLINE]后文',
      );
      expect(
        parsed,
        startsWith(
          '正文<nga_headline><nga_headline_slides><nga_headline_slide>'
          "<img src='https://a.com/1.jpg' /><div>"
          "<a href='https://a.com/p'>标题一</a></div>"
          '</nga_headline_slide></nga_headline_slides><nga_headline_item>',
        ),
      );
      expect(
        parsed,
        contains(
          "read.php?tid=123'>标题二</a>"
          "<nga_topic_button tid='123'></nga_topic_button></nga_headline_item>",
        ),
      );
      // 折叠内容里的图片不进轮播。
      expect(
        parsed,
        endsWith(
          "<nga_headline_item>纯文字<collapse title='图'>"
          "<img src='https://a.com/2.jpg' /></collapse></nga_headline_item>"
          '</nga_headline>后文',
        ),
      );
    });

    test('lessernuke at the start folds the whole post', () {
      expect(
        NgaContentParser.parse('[lessernuke]违规内容[/lessernuke]'),
        "<collapse title='用户因此帖中的发言被处罚'>违规内容</collapse>",
      );
      expect(
        NgaContentParser.parse('<br/>[lessernuke2][b]x[/b][/lessernuke2] '),
        "<collapse title='用户在主题中被处罚'><b>x</b></collapse>",
      );
      expect(
        NgaContentParser.parse('[LESSERNUKE3]y'),
        "<collapse title='被锁定账号发布的内容无法查看'>y</collapse>",
      );
      // 不在开头的标签直接去掉
      expect(NgaContentParser.parse('a[lessernuke]b[/lessernuke]'), 'ab');
      expect(
        NgaContentParser.extractQuoteSnippet('[lessernuke]被引用[/lessernuke]'),
        '被引用',
      );
    });

    test('iframe degrades to a link', () {
      final parsed = NgaContentParser.parse(
        '[iframe=300,500]http://a.com/page?x=1[/iframe] '
        '[iframe]https://b.com[/iframe] [iframe]javascript:x[/iframe]',
      );
      expect(
        parsed,
        contains(
          "<a href='https://a.com/page?x=1'>[网页] http://a.com/page?x=1</a>",
        ),
      );
      expect(
        parsed,
        contains("<a href='https://b.com'>[网页] https://b.com</a>"),
      );
      expect(parsed, endsWith(' [iframe]javascript:x[/iframe]'));
    });

    test('a tag name in a heading does not pair with a later closing tag', () {
      const url = 'http://wow.178.com/legion700/';
      final iframe = NgaContentParser.parse(
        '[quote][size=150%][b][iframe]嵌 入[/b][/size]<br/>[h][/h]<br/>示例<br/>'
        '[collapse=点此查看][iframe=300,1200]$url[/iframe][/collapse][/quote]',
      );
      expect(iframe, contains('[iframe]嵌 入'));
      expect(iframe, contains('[网页] $url</a>'));
      expect(iframe, isNot(contains('&lt;')));

      final attach = NgaContentParser.parse(
        '[b][attach]附 件[/b]<br/>示例<br/>[attach]./mon_200001/01/a.zip[/attach]',
      );
      expect(attach, startsWith('<b>[attach]附 件</b><br/>示例<br/>'));
      expect(attach, contains("class='nga-attach'"));
      expect(attach, contains('/mon_200001/01/a.zip'));
    });

    test('l / r float beside the line they are written in', () {
      expect(
        NgaContentParser.parse('前文<br/>[l]左<br/>[/l]<br/>[r]右[/r]<br/>后文'),
        '<nga_floats><nga_float side="left">左</nga_float>'
        '<nga_float side="right">右</nga_float>'
        '<div>前文后文</div></nga_floats>',
      );
      // 同名嵌套由内到外配对
      expect(
        NgaContentParser.parse('[r]外[r]内[/r]尾[/r]'),
        '<nga_floats><nga_float side="right"><nga_floats>'
        '<nga_float side="right">内</nga_float><div>外尾</div></nga_floats>'
        '</nga_float></nga_floats>',
      );
      // 带参数的保留原文（与网页版一致），未闭合的不处理
      expect(NgaContentParser.parse('[l=50]x[/l]'), '[l=50]x[/l]');
      expect(NgaContentParser.parse('a<br/>[l]x'), 'a<br/>[l]x');
    });

    test('upup is bold', () {
      expect(
        NgaContentParser.parse('[upup]顶[/upup] [UPUP]x[/UPUP]'),
        '<b>顶</b> <b>x</b>',
      );
    });
  });

  testWidgets('headline renders as a block with a clickable link', (
    tester,
  ) async {
    final parsed = NgaContentParser.parse(
      '[headline][url=https://a.com/p]头条标题[/url][/headline]正文',
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NgaHtml(parsed))));

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.label), findsOneWidget);
    expect(find.textContaining('头条标题', findRichText: true), findsOneWidget);
    expect(find.textContaining('正文', findRichText: true), findsOneWidget);
  });

  testWidgets('crypt block decrypts with the right password', (tester) async {
    final cipher = NgaCrypt.encrypt('pw', '[b]秘密[/b]内容');
    final parsed = NgaContentParser.parse('前文[crypt]$cipher[/crypt]');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: NgaHtml(parsed))),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('输入正确的密码以浏览加密的内容'), findsOneWidget);
    expect(find.textContaining('秘密', findRichText: true), findsNothing);

    await tester.enterText(find.byType(TextField), 'pw');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(find.textContaining('秘密', findRichText: true), findsOneWidget);
    expect(find.text('重新输入密码'), findsOneWidget);

    await tester.tap(find.text('重新输入密码'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('lessernuke renders as collapse', (tester) async {
    final parsed = NgaContentParser.parse('[lessernuke]违规内容[/lessernuke]');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NgaHtml(parsed))));

    expect(tester.takeException(), isNull);
    expect(find.text('用户因此帖中的发言被处罚'), findsOneWidget);
  });

  testWidgets('nested color tags render inner and outer colors distinctly', (
    tester,
  ) async {
    final parsed = NgaContentParser.parse(
      '[color=teal][color=green]内层绿色[/color]外层青色[/color]',
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NgaHtml(parsed))));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('[color', findRichText: true), findsNothing);
    expect(find.textContaining('[/color]', findRichText: true), findsNothing);

    final colorsByText = <String, Color?>{};
    for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
      richText.text.visitChildren((span) {
        if (span is TextSpan && span.text != null) {
          if (span.text!.contains('内层绿色')) {
            colorsByText['inner'] = span.style?.color;
          }
          if (span.text!.contains('外层青色')) {
            colorsByText['outer'] = span.style?.color;
          }
        }
        return true;
      });
    }
    expect(colorsByText['inner'], const Color(0xFF3D9F0E));
    expect(colorsByText['outer'], const Color(0xFF008080));
  });

  testWidgets('nested collapse blocks expand outer then inner content', (
    tester,
  ) async {
    final parsed = NgaContentParser.parse(
      '[collapse=外层]外层正文[collapse=内层]内层正文[/collapse][/collapse]',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: NgaHtml(parsed))),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('外层'), findsOneWidget);
    expect(find.textContaining('外层正文', findRichText: true), findsNothing);
    expect(find.text('内层'), findsNothing);

    await tester.tap(find.text('外层'));
    await tester.pumpAndSettle();

    expect(find.textContaining('外层正文', findRichText: true), findsOneWidget);
    expect(find.text('内层'), findsOneWidget);
    expect(find.textContaining('内层正文', findRichText: true), findsNothing);

    await tester.tap(find.text('内层'));
    await tester.pumpAndSettle();

    expect(find.textContaining('内层正文', findRichText: true), findsOneWidget);
  });

  test('noImg mode renders image and video tags as links with isolated cache', () {
    NgaContentParser.clearCache();
    const raw =
        '正文[img]./mon_202612/15/demo.jpg[/img][img]./mon_202612/15/abc.mp4[/img]结束';
    final withImages = NgaContentParser.parse(raw);
    final withoutImages = NgaContentParser.parse(raw, noImg: true);
    expect(withImages, contains("<img src='"));
    expect(withImages, contains("<nga_video src='"));
    expect(withoutImages, isNot(contains('<img')));
    expect(withoutImages, isNot(contains('<nga_video')));
    expect(withoutImages, contains('>[图片]</a>'));
    expect(withoutImages, contains('>[视频]</a>'));
  });
}
