import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';

void main() {
  setUp(NgaContentParser.clearCache);

  test('strips UBB styling tags and keeps line breaks', () {
    expect(
      ngaContentToPlainText(
        '[b]加粗[/b] [color=red]红字[/color]<br/>第二行[size=120%]大字[/size]',
      ),
      '加粗 红字\n第二行大字',
    );
  });

  test('decodes html entities', () {
    expect(ngaContentToPlainText('a &amp; b &quot;c&quot;'), 'a & b "c"');
  });

  test('drops quoted floors and Reply to headers', () {
    const content =
        '[quote][pid=2,1,1]Reply[/pid] [b]Post by [uid=3]别人[/uid] '
        '(2026-01-01 10:00):[/b]<br/><br/>被引用的话[/quote]<br/>我的回复';
    expect(ngaContentToPlainText(content), '我的回复');

    const replyTo =
        '[b]Reply to [pid=2,1,1]Reply[/pid] Post by [uid=3]别人[/uid] '
        '(2026-01-01 10:00)[/b]<br/>回复正文';
    expect(ngaContentToPlainText(replyTo), '回复正文');
  });

  test('images become placeholders, links keep their text', () {
    expect(
      ngaContentToPlainText(
        '看图[img]./mon_202601/01/a.jpg[/img]'
        '[img0]./mon_202601/01/b.jpg[/img]<br/>'
        '[url=https://example.com]示例链接[/url]',
      ),
      '看图[图片][图片]\n示例链接',
    );
  });

  test('collapse blocks output title and body', () {
    expect(
      ngaContentToPlainText('前文[collapse=剧透]隐藏内容[/collapse]后文'),
      '前文\n剧透\n隐藏内容\n后文',
    );
  });

  test('code blocks output only the code', () {
    expect(
      ngaContentToPlainText(
        '前文[code=lua]<br/>if a &lt; b then<br/>  print("[b]")<br/>end<br/>'
        '[/code]后文',
      ),
      '前文\nif a < b then\n  print("[b]")\nend\n后文',
    );
  });

  test('dice blocks output official ROLL format', () {
    expect(
      ngaContentToPlainText(
        '判定：[dice]3d1[/dice]结束',
        authorId: 100,
        tid: 200,
        pid: 300,
      ),
      '判定：\nROLL : 3d1=d1(1)+d1(1)+d1(1)=3\n结束',
    );
  });

  test('成就、英雄榜、头条和左右浮动各占一行', () {
    expect(
      ngaContentToPlainText(
        '前[customachieve][title]成就[/title][txt]说明[/txt][/customachieve]'
        '[usarmory Area 52 Foo]后[headline][hltxt]头条[/hltxt][/headline]',
      ),
      '前\n成就\n说明\nArea 52 Foo\n后\n头条',
    );
    expect(ngaContentToPlainText('[l]左[/l]正文[r]右[/r]'), '左\n右\n正文');
  });

  test('主题链接后面的按钮不出现在文字里', () {
    expect(ngaContentToPlainText('看[tid=1]主题[/tid]吧'), '看主题吧');
  });

  test('empty content yields empty string', () {
    expect(ngaContentToPlainText(''), '');
    expect(ngaContentToPlainText(null), '');
  });
}
