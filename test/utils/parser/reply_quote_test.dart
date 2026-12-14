import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/parser/content_parser.dart';

const _header =
    '[b]Reply to [pid=2,1,1]Reply[/pid] Post by '
    '[uid=3]示例用户[/uid] (2000-01-01 00:00)[/b]';

String _reply(String snippet, String reply) =>
    NgaContentParser.parse('$_header$reply', quoteBodyByPid: {2: snippet});

void main() {
  group('web quote snippet', () {
    final snippet = NgaContentParser.extractQuoteSnippet;
    test('each break counts once and renders as a complete break', () {
      final prefix = '文' * 247;
      expect(snippet('$prefix<br><br /><br/>后文'), '$prefix<br/><br/><br/>');
      expect(snippet('$prefix<br/>甲乙丙'), '$prefix<br/>甲乙');
    });

    test('breaks after a stripped quote or reply header cost no space', () {
      final body = '文' * 250;
      for (final header in [_header, '[quote]原文[/quote]']) {
        expect(snippet('$header<br/><br/>$body尾'), body);
      }
    });

    test('drops partial HTML at the cut but keeps complete tags and UBB', () {
      final prefix = '文' * 248;
      expect(snippet('$prefix<em>文字</em>'), prefix);
      expect(snippet('${'文' * 246}<em>文字'), '${'文' * 246}<em>');
      expect(snippet('$prefix[img]图片[/img]'), '$prefix[i');
    });
  });

  for (final tag in ['img', 'noimg']) {
    test('truncated $tag in a cached reply cannot consume the next image', () {
      const path = './mon_200001/01/quoted.jpg';
      // #87：引用中图片的闭合标签只剩前三个字符。
      final prefix =
          '文' *
          (NgaContentParser.quoteSnippetMaxLength - '[$tag]$path'.length - 3);
      final cache = NgaContentParser.buildQuoteBodyCache([
        (pid: 2, content: '$prefix[$tag]$path[/$tag]'),
      ]);
      expect(cache[2], endsWith('[/${tag[0]}'));

      final html = NgaContentParser.parse(
        '$_header<br/>图片前正文<br/><br/>[$tag]./mon_200001/01/reply.jpg[/$tag]',
        quoteBodyByPid: cache,
      );
      expect(
        html,
        contains(
          '</nga_quote><br/>图片前正文<br/><br/>'
          "<img src='https://img.nga.cn/attachments/mon_200001/01/reply.jpg' />",
        ),
      );
    });
  }

  // 同页缓存可能截断在任意位置。本楼生成的 HTML 应与单独解析完全一致。
  for (final (open, body, close) in [
    ('[url]', 'https://example.org/link', '[/url]'),
    ('[url=https://example.org]', '链接', '[/url]'),
    ('[attach]', './mon_200001/01/file.zip', '[/attach]'),
    ('[uid=3]', '用户', '[/uid]'),
    ('[pid=4,1,1]', '楼层', '[/pid]'),
    ('[tid=1]', '主题', '[/tid]'),
    ('[crypt]', '01234567', '[/crypt]'),
    ('[code]', 'print(1)', '[/code]'),
    ('[flash]', 'https://example.org/video', '[/flash]'),
    ('[media=audio]', 'https://example.org/audio', '[/media]'),
    ('[iframe]', 'https://example.org/frame', '[/iframe]'),
    ('[collapse]', '折叠内容', '[/collapse]'),
    ('[album]', '[img]https://example.org/a.jpg[/img]', '[/album]'),
    ('[headline]', '标题', '[/headline]'),
    ('[list][*]', '列表项', '[/list]'),
    ('[table][tr][td]', '单元格', '[/td][/tr][/table]'),
  ]) {
    test('cached $open cannot consume a tag in the reply', () {
      final reply = '<br/>前文$open$body$close后文';
      final html = _reply('$open$body', reply);
      expect(html, endsWith('</nga_quote>${NgaContentParser.parse(reply)}'));
    });
  }

  test('only the leading Reply to gets a cached body', () {
    const cache = {2: '缓存原文'};
    final html = NgaContentParser.parse(
      '$_header回复$_header',
      quoteBodyByPid: cache,
    );
    expect('缓存原文'.allMatches(html), hasLength(1));
    expect(html, contains('缓存原文</nga_quote>回复<nga_quote'));
    expect(html, endsWith('></nga_quote>'));
    for (final input in ['正文$_header', '[quote]$_header显式原文[/quote]']) {
      expect(
        NgaContentParser.parse(input, quoteBodyByPid: cache),
        NgaContentParser.parse(input),
      );
    }
  });

  test('cached headers do not expand recursively', () {
    final html = _reply('$_header摘要', '回复');
    expect(html, endsWith('></nga_quote>摘要</nga_quote>回复'));
  });

  test('anonymous headers keep the floor when cached', () {
    final html = NgaContentParser.parse(
      '[b]Reply to [pid=2,1,1]Reply[/pid] Post by '
      '[uid]#anony_0123456789abcdef0123456789abcdef[/uid]'
      '[color=gray](1楼)[/color] (2000-01-01 00:00)[/b]回复',
      quoteBodyByPid: const {2: '摘要'},
    );
    expect(html, contains("floor='1楼'"));
    expect(html, endsWith('摘要</nga_quote>回复'));
  });

  const dice = '[dice]d100[/dice]';
  const folded = '[collapse]$dice[/collapse]';
  for (final (snippet, reply) in [
    (dice, dice),
    (folded, folded),
    (folded, dice),
  ]) {
    test('dice keep their order across $snippet and $reply', () {
      String parse(String text) => NgaContentParser.parse(
        text,
        authorId: 3,
        tid: 40000000,
        pid: 4,
        quoteBodyByPid: {2: snippet},
      );
      final html = parse('$_header$reply');
      expect(
        html.replaceAll(RegExp(r'</?nga_quote[^>]*>'), ''),
        parse('$snippet$reply'),
      );
    });
  }

  test('both sections use the post date', () {
    const part = '[noimg]file.jpg[/noimg]';
    final html = NgaContentParser.parse(
      '$_header$part',
      postDateTimestamp: 946684800,
      quoteBodyByPid: const {2: part},
    );
    expect('mon_200001/01/file.jpg'.allMatches(html), hasLength(2));
  });
}
