import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/bbcode_builder.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

void main() {
  void expectError(BbcodeResult result) {
    expect(result.code, isNull);
    expect(result.error, isNotEmpty);
  }

  test('链接：有文字时地址写进参数，方括号按 URL 编码', () {
    expect(buildLinkCode(' https://a.cn ', '').code, '[url]https://a.cn[/url]');
    expect(
      buildLinkCode('https://a.cn/?x[0]=1', '说明').code,
      '[url=https://a.cn/?x%5B0%5D=1]说明[/url]',
    );
    expectError(buildLinkCode(' ', '说明'));
  });

  test('图片与视频只接受完整地址或附件相对地址', () {
    expect(
      buildImageCode('https://a.cn/1.jpg').code,
      '[img]https://a.cn/1.jpg[/img]',
    );
    expect(
      buildImageCode('./mon_202612/1.jpg').code,
      '[img]./mon_202612/1.jpg[/img]',
    );
    expectError(buildImageCode('1.jpg'));
    expect(
      buildVideoCode('https://v.qq.com/x').code,
      '[flash]https://v.qq.com/x[/flash]',
    );
    expectError(buildVideoCode(''));
  });

  test('相册', () {
    expect(
      buildAlbumCode('旅行', 'https://a.cn/1.jpg\n\n https://a.cn/2.jpg ').code,
      '[album=旅行]\nhttps://a.cn/1.jpg\nhttps://a.cn/2.jpg\n[/album]',
    );
    expect(
      buildAlbumCode('', '[img]./mon_1.jpg[/img]').code,
      '[album]\n[img]./mon_1.jpg[/img]\n[/album]',
    );
    expectError(buildAlbumCode('a]b', 'https://a.cn/1.jpg'));
    expectError(buildAlbumCode('', '没有地址'));
  });

  test('列表忽略空行', () {
    expect(buildListCode('甲\n\n乙').code, '[list]\n[*]甲\n[*]乙\n[/list]');
    expectError(buildListCode('\n '));
  });

  test('有序列表', () {
    expect(
      buildListCode('甲\n乙', ordered: true).code,
      '[list=1]\n[*]甲\n[*]乙\n[/list]',
    );
  });

  test('列表按行首缩进嵌套', () {
    expect(
      buildListCode('甲\n  乙\n\n\t丙\n 丁\n戊').code,
      '[list]\n[*]甲\n'
      '[list]\n[*]乙\n'
      '[list]\n[*]丙\n[/list]\n'
      '[*]丁\n[/list]\n'
      '[*]戊\n[/list]',
    );
    // 整体缩进不算下一级。
    expect(
      buildListCode('  甲\n  乙\n丙').code,
      '[list]\n[*]甲\n[*]乙\n[*]丙\n[/list]',
    );
    expect(
      NgaContentParser.parse(buildListCode('甲\n　乙', ordered: true).code!),
      contains("<ol type='1'><li>乙"),
    );
  });

  test('列表最多嵌套 6 层，更深的并入第 6 层', () {
    final items = [for (var i = 0; i < 8; i++) '${' ' * i}第$i行'];
    final code = buildListCode(items.join('\n')).code!;
    expect('[list]'.allMatches(code), hasLength(6));
    expect('[/list]'.allMatches(code), hasLength(6));
    expect('[*]'.allMatches(code), hasLength(8));
  });

  test('表格按竖线或 Tab 分列并补齐单元格', () {
    expect(
      buildTableCode('姓名|职业｜等级\n张三|法师').code,
      '[table]\n'
      '[tr][td]姓名[/td][td]职业[/td][td]等级[/td][/tr]\n'
      '[tr][td]张三[/td][td]法师[/td][td][/td][/tr]\n'
      '[/table]',
    );
    // 从表格软件复制的内容以 Tab 分列，单元格里的竖线是正文；首个空单元格保留。
    expect(
      buildTableCode('\ta|b\r\nc\td\r\n').code,
      '[table]\n'
      '[tr][td][/td][td]a|b[/td][/tr]\n'
      '[tr][td]c[/td][td]d[/td][/tr]\n'
      '[/table]',
    );
    expectError(buildTableCode(' \n'));
  });

  test('主题/回复链接', () {
    expect(buildPostLinkCode('tid', '123', '').code, '[tid]123[/tid]');
    expect(buildPostLinkCode('pid', '123', '这里').code, '[pid=123]这里[/pid]');
    expectError(buildPostLinkCode('tid', '12a', ''));
  });

  test('骰子校验格式与上限', () {
    expect(buildDiceCode('D100').code, '[dice]d100[/dice]');
    expect(buildDiceCode('2d6 + 1d4+3').code, '[dice]2d6+1d4+3[/dice]');
    for (final value in [
      '',
      '6',
      'd',
      '2d6+',
      '11d6',
      '0d6',
      'd0',
      'd100001',
    ]) {
      expectError(buildDiceCode(value));
    }
  });

  test('折叠提要与注解词语不能破坏标签', () {
    expect(buildCollapseOpenTag('').code, '[collapse]');
    expect(buildCollapseOpenTag('剧透').code, '[collapse=剧透]');
    expectError(buildCollapseOpenTag('a]'));
    expectError(buildCollapseOpenTag('长' * 51));
    expect(buildDictCode('T', '坦克').code, '[dict][T]坦克[/dict]');
    expect(buildDictCode('T', '').code, '[dict][T][/dict]');
    expectError(buildDictCode('', '坦克'));
    expectError(buildDictCode('长' * 21, ''));
  });

  test('嵌入网页的参数顺序为高度、宽度', () {
    const url = 'https://challonge.com/a';
    expect(buildIframeCode(url, '', '').code, '[iframe]$url[/iframe]');
    expect(buildIframeCode(url, '300', '').code, '[iframe=300]$url[/iframe]');
    expect(
      buildIframeCode(url, '300', '400').code,
      '[iframe=300,400]$url[/iframe]',
    );
    expectError(buildIframeCode(url, '', '400'));
    expectError(buildIframeCode(url, '30%', ''));
  });

  test('成就与人物信息', () {
    expect(
      buildAchievementCode('名字', '说明', '').code,
      '[customachieve]\n[title]名字[/title]\n[txt]说明[/txt]\n[/customachieve]',
    );
    expect(
      buildAchievementCode('名字', '说明', 'https://a.cn/1.jpg').code,
      contains('[img]https://a.cn/1.jpg[/img]'),
    );
    expectError(buildAchievementCode('名字', '', ''));
    expect(buildArmoryCode('cn', '影之哀伤', '张三').code, '[cnarmory 影之哀伤 张三]');
    expectError(buildArmoryCode('cn', '影之哀伤', '张 三'));
    expect(
      buildD3ArmoryCode(
        'https://tw.battle.net/d3/zh/profile/Yuee-3131/hero/344816',
      ).code,
      '[url]http://tw.battle.net/d3/zh/profile/Yuee-3131/hero/344816#armory[/url]',
    );
    expectError(buildD3ArmoryCode('https://tw.battle.net/d3/zh/'));
  });

  test('用户名含分隔符 Tab 时不提取，避免一处 @ 变成多个收件人', () {
    expect(extractMentions('[@张三\t李四] [@王五]'), ['王五']);
  });

  test('模板类型的识别与网页版一致，含有 chartqa 即可', () {
    const question = '[question]职业[/question]';
    expect(parseTemplateQuestions('[template=foo chartqa]$question'), ['职业']);
    expect(parseTemplateQuestions('[template=foo]$question chartqa'), isEmpty);
  });

  test('问答模板没有回答时不生成代码', () {
    expect(buildAnswerTemplate([]), '');
    expect(buildAnswerTemplate([(question: '甲', answer: ' ')]), '');
  });

  test('生成的代码能被正文解析器识别', () {
    for (final (code, html) in [
      (buildListCode('甲\n乙').code, '<li>甲'),
      (buildTableCode('甲|乙').code, '<table'),
      (buildAlbumCode('旅行', 'https://a.cn/1.jpg').code, "<album title='旅行'>"),
      (buildLinkCode('https://a.cn', '甲').code, "<a href='https://a.cn'"),
      (buildDictCode('T', '坦克').code, "<nga_dict term='T'"),
      (buildVideoCode('https://a.cn/x').code, '[站外视频]'),
      (buildIframeCode('https://a.cn', '300', '').code, '[网页]'),
      ('${buildCollapseOpenTag('剧透').code}结局[/collapse]', '<collapse'),
    ]) {
      expect(NgaContentParser.parse(code!), contains(html), reason: code);
    }
  });
}
