import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';

import 'package:flutter_nga/utils/parser/content_parser.dart';

/// 正文里的普通方括号不能破坏已经生成的 HTML。
void main() {
  setUp(NgaContentParser.clearCache);

  DocumentFragment dom(String content) =>
      parseFragment(NgaContentParser.parse(content));

  group('方括号文字里包含其他标签', () {
    test('颜色照常生效', () {
      final result = dom('[Tips：[color=red]重要[/color]]后');

      expect(result.text, '[Tips：重要]后');
      expect(result.querySelector('span[style]')?.text, '重要');
    });

    test('换行与图片照常显示', () {
      final result = dom(
        '[Boss 第一阶段<br/>说明[img]./mon_1/a.jpg[/img]<br/>注意[1]点',
      );

      expect(result.text, '[Boss 第一阶段说明注意[1]点');
      expect(result.querySelectorAll('br'), hasLength(2));
      expect(
        result.querySelector('img')?.attributes['src'],
        'https://img.nga.cn/attachments/mon_1/a.jpg',
      );
    });

    test('链接可以点击', () {
      final result = dom('[Source: [url=https://a.com]链接[/url]]');

      expect(result.text, '[Source: 链接]');
      expect(result.querySelector('a')?.attributes['href'], 'https://a.com');
    });
  });

  // 标题与网页版一致，取到第一个 `]` 为止。
  test('折叠标题以方括号开头时，不混入标签源码', () {
    final collapse = dom('[collapse=[S1]配装]正文[/collapse]').children.single;

    expect(collapse.localName, 'collapse');
    expect(collapse.attributes['title'], '[S1');
    expect(collapse.text, '配装]正文');
  });

  group('属性值里包含方括号', () {
    test('网址与图片地址保持不变，后文不受影响', () {
      const address = 'https://x.com/a?f[b]=1&g[status]=2';

      final link = dom('[url]$address[/url]后文');
      expect(link.querySelector('a')?.attributes['href'], address);
      expect(link.querySelector('a')?.text, address);
      expect(link.text, '$address后文');
      expect(link.querySelector('b'), isNull);

      final image = dom('[img]https://x.com/a[b][foo].jpg[/img]后文');
      expect(
        image.querySelector('img')?.attributes['src'],
        'https://x.com/a[b][foo].jpg',
      );
      expect(image.text, '后文');
      expect(image.querySelector('b'), isNull);
    });
  });

  group('链接标签里包含其他标签', () {
    test('帖子与版面链接里的图片照常显示', () {
      for (final tag in ['tid', 'pid', 'fid', 'stid']) {
        final link = dom('[$tag=123][img]./mon_1/a.jpg[/img]标题[/$tag]')
            .querySelector('a')!;

        expect(link.text, '标题', reason: tag);
        expect(
          link.querySelector('img')?.attributes['src'],
          'https://img.nga.cn/attachments/mon_1/a.jpg',
          reason: tag,
        );
      }
    });

    test('网址首尾的换行不进入链接', () {
      final link = dom('[url]<br/>https://a.com/x<br/>[/url]后文');

      expect(link.querySelector('a')?.attributes['href'], 'https://a.com/x');
      expect(link.text, 'https://a.com/x后文');
    });

    test('漏写闭标签的网址不吞掉后面的正文', () {
      final result = dom(
        '[url]https://a.com/x<br/>正文<br/>[url]https://b.com[/url]',
      );

      expect(result.text, '[url]https://a.com/x正文https://b.com');
      expect(result.querySelectorAll('br'), hasLength(2));
      expect(
        [for (final a in result.querySelectorAll('a')) a.attributes['href']],
        ['https://b.com'],
      );
    });
  });
}
