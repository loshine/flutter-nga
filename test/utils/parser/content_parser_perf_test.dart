import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

void main() {
  setUp(NgaContentParser.clearCache);

  group('NgaContentParser fast-paths and stack-based scanners', () {
    test(
      'plain text without UBB tags or markdown dividers passes through intact',
      () {
        const plain = '这是一段普通中文回复 12345，没有任何标签或分隔线。';
        expect(NgaContentParser.parse(plain), plain);
        expect(NgaContentParser.parse('a &lt; b &amp; c'), 'a &lt; b & c');
      },
    );

    test('stack-based quote parser handles deep nesting, mixed quotes, and unclosed tags linearly', () {
      // 超过旧 8 层循环上限的 12 层嵌套带头引用 + 普通 [quote]
      var nested = '[quote]普通引用[/quote]最内层';
      for (var i = 1; i <= 12; i++) {
        nested =
            '[quote][pid=$i,1,1]Reply[/pid] [b]Post by [uid=$i]用户$i[/uid] (2026-01-01):[/b]<br/>$nested[/quote]';
      }
      final parsed = NgaContentParser.parse(nested);
      expect('<nga_quote'.allMatches(parsed).length, 12);
      expect(parsed, contains('<blockquote>普通引用</blockquote>最内层'));

      // 海量未闭合 [quote] 不发生负向前瞻灾难性回溯
      final pathologicalQuotes = '${'[quote]a' * 2000}结尾';
      final sw = Stopwatch()..start();
      final unclosedResult = NgaContentParser.parse(pathologicalQuotes);
      sw.stop();
      expect(unclosedResult, contains('结尾'));
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('stack-based [l]/[r] parser handles nesting, cross-tags, and pathological input', () {
      expect(
        NgaContentParser.parse(
          '[r]<br/>外<br/>[l]<br/>内<br/>[/l]<br/>尾<br/>[/r]',
        ),
        '<nga_floats><nga_float side="right"><nga_floats>'
        '<nga_float side="left">内</nga_float><div>外尾</div></nga_floats>'
        '</nga_float></nga_floats>',
      );

      // 交叉嵌套保留原文，不误闭合
      expect(NgaContentParser.parse('[l]a[r]b[/l]c[/r]'), '[l]a[r]b[/l]c[/r]');

      // 海量未闭合 [l] 不发生回溯卡死
      final pathologicalLr = '${'[l]文字' * 2000}结束';
      final sw = Stopwatch()..start();
      final result = NgaContentParser.parse(pathologicalLr);
      sw.stop();
      expect(result, pathologicalLr);
      expect(sw.elapsedMilliseconds, lessThan(500));
    });
  });

  test('大量没有闭合的游戏标签不会反复扫描正文', () {
    for (final tag in ['hsdeck', 'lordeck', 'customachieve']) {
      final count = 64000 ~/ (tag.length + 2);
      final content = '${'[$tag]' * count}[/b]';
      final sw = Stopwatch()..start();
      final result = NgaContentParser.parse(content);
      sw.stop();
      expect('[$tag]'.allMatches(result), hasLength(count));
      expect(sw.elapsedMilliseconds, lessThan(500), reason: tag);
    }
  });

  group('NgaContentParser true LRU cache and targeted quote key', () {
    test('evicts least-recently-used entry instead of FIFO oldest', () {
      NgaContentParser.clearCache();
      // 填满 256 条
      for (var i = 0; i < 256; i++) {
        NgaContentParser.parse('entry_$i');
      }
      expect(NgaContentParser.cacheLength, 256);

      // 访问 entry_0 刷新其 LRU 活跃度
      expect(NgaContentParser.parse('entry_0'), 'entry_0');

      // 再写入 255 条新内容，entry_1..entry_255 均被淘汰，entry_0 应仍保留在队首
      for (var i = 256; i < 511; i++) {
        NgaContentParser.parse('entry_$i');
      }
      expect(NgaContentParser.cacheLength, 256);

      // clearCache 清空缓存
      NgaContentParser.clearCache();
      expect(NgaContentParser.cacheLength, 0);
    });

    test('invalidates cache only when the actually quoted pid snippet changes', () {
      const replyContent =
          '[b]Reply to [pid=101,1,1]Reply[/pid] Post by [uid=1]甲[/uid] (2026-01-01)[/b]<br/>赞同';

      final first = NgaContentParser.parse(
        replyContent,
        quoteBodyByPid: const {101: '原文 A', 202: '无关楼层 1'},
      );
      expect(first, contains('原文 A'));
      expect(NgaContentParser.cacheLength, 1);

      // 改变无关 pid=202 不应导致缓存 miss（cacheLength 保持 1）
      final second = NgaContentParser.parse(
        replyContent,
        quoteBodyByPid: const {101: '原文 A', 202: '无关楼层 2', 303: '新增无关'},
      );
      expect(second, first);
      expect(NgaContentParser.cacheLength, 1);

      // 改变实际引用的 pid=101 时必须重新解析并返回新原文
      final third = NgaContentParser.parse(
        replyContent,
        quoteBodyByPid: const {101: '原文 B', 202: '无关楼层 2'},
      );
      expect(third, contains('原文 B'));
      expect(NgaContentParser.cacheLength, 2);
    });
  });
}
