import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/markdown_to_bbcode.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

/// 零宽空格，用于让代码里的标签按原文显示。
const _zwsp = '\u200B';

void _expectConverted(Map<String, String> cases) {
  for (final MapEntry(key: source, value: bbcode) in cases.entries) {
    expect(convertMarkdownToBbcode(source), bbcode, reason: source);
  }
}

void _expectUnchanged(List<String> sources) =>
    _expectConverted({for (final source in sources) source: source});

void main() {
  test('游戏标签的名称和说明不当作 Markdown', () {
    _expectUnchanged([
      '[wow,item,cn[*长剑*]] [item=12[_长剑_]]',
      '[item=12]*长剑*[/item]',
      '[xbowarmory *Foo* _Bar_]',
      '[cnd3armory 昵称#57 _109_]',
      '[skzy-armory-abc](https://example.com)',
      '[hsdeck]\n1,*激活*,KAR_030_a,0,2,2\n[/hsdeck]',
      '[lordeck]*代码*[/lordeck]',
    ]);
  });

  group('Markdown 语法', () {
    test('文字样式', () {
      _expectConverted({
        '**粗** *斜* _斜_ ~~删~~': '[b]粗[/b] [i]斜[/i] [i]斜[/i] [del]删[/del]',
        '***粗斜***': '[i][b]粗斜[/b][/i]',
        '**粗*斜*粗**': '[b]粗[i]斜[/i]粗[/b]',
      });
    });

    test('标点紧邻中文时仍然生效', () {
      _expectConverted({
        '**注意：**这里': '[b]注意：[/b]这里',
        '这是**“重点”**内容': '这是[b]“重点”[/b]内容',
        '~~作废。~~改为': '[del]作废。[/del]改为',
      });
    });

    test('标题与分隔线', () {
      _expectConverted({
        '# 一\n## 二\n### 三\n###### 六':
            '[h][size=130%]一[/size][/h]\n[h]二[/h]\n[b]三[/b]\n[b]六[/b]',
        '上\n\n---\n\n下': '上\n\n======\n\n下',
        '上\n---\n下': '上\n======\n下',
        '***': '======',
      });
    });

    test('列表', () {
      _expectConverted({
        '- 甲\n- 乙\n  - 丙\n    - 丁':
            '[list]\n[*]甲\n[*]乙\n[list]\n[*]丙\n[list]\n[*]丁\n[/list]\n'
            '[/list]\n[/list]',
        '1. 甲\n2. 乙\n3. 丙': '[list=1]\n[*]甲\n[*]乙\n[*]丙\n[/list]',
        '- 甲\n  1. 乙\n  2. 丙':
            '[list]\n[*]甲\n[list=1]\n[*]乙\n[*]丙\n[/list]\n[/list]',
        '- [ ] 待办\n- [x] 完成': '[list]\n[*][ ] 待办\n[*][x] 完成\n[/list]',
        '说明\n- 甲\n\n\n- 乙\n\n\n后文': '说明\n[list]\n[*]甲\n[*]乙\n[/list]\n\n\n后文',
        '- 甲\n  > 引用\n  后文': '[list]\n[*]甲\n[quote]引用[/quote]\n后文\n[/list]',
        '1. 甲\n   ```\n   code\n   ```\n2. 乙':
            '[list=1]\n[*]甲\n[code]code[/code]\n[*]乙\n[/list]',
      });
    });

    test('引用：后面不带 > 的行不属于引用', () {
      _expectConverted({
        '> 甲\n> 乙\n\n后': '[quote]甲\n乙[/quote]\n\n后',
        '> 甲\n我的回复': '[quote]甲[/quote]\n我的回复',
        '> 甲\n>> 乙': '[quote]甲\n[quote]乙[/quote][/quote]',
        '> **粗**\n> - 列': '[quote][b]粗[/b]\n[list]\n[*]列\n[/list][/quote]',
      });
    });

    test('代码块', () {
      _expectConverted({
        '```js\nif (a) {\n\n  b();\n}\n```':
            '[code=js]if (a) {\n\n  b();\n}[/code]',
        '```python\nx\n```': '[code=py]x[/code]',
        '~~~\n**x**\n~~~': '[code]**x**[/code]',
        '```\n没有结束': '[code]没有结束[/code]',
      });
    });

    test('链接与图片', () {
      _expectConverted({
        '[链接](https://a.com/a_b_c?x=1&y=2)':
            '[url=https://a.com/a_b_c?x=1&y=2]链接[/url]',
        '<https://a.com/a_b>': '[url]https://a.com/a_b[/url]',
        '[https://a.com/a_b](https://a.com/a_b)':
            '[url]https://a.com/a_b[/url]',
        '![图](./mon_1/a_b_c.png)': '[img]./mon_1/a_b_c.png[/img]',
        '[![](https://a.com/1.png)](https://a.com)':
            '[url=https://a.com][img]https://a.com/1.png[/img][/url]',
        '[帖子](/read.php?tid=1) [楼](read.php?pid=2)':
            '[url=/read.php?tid=1]帖子[/url] [url=read.php?pid=2]楼[/url]',
        '[x](https://a.com/?q[]=1)': '[url=https://a.com/?q%5B%5D=1]x[/url]',
        '**https://a.com/a_b**': '[b]https://a.com/a_b[/b]',
      });
    });

    test('表格', () {
      _expectConverted({
        '|A|B|C|\n|:--|:-:|--:|\n|1|**2**||':
            '[table]\n'
            '[tr][td][b]A[/b][/td][td][align=center][b]B[/b][/align][/td]'
            '[td][align=right][b]C[/b][/align][/td][/tr]\n'
            '[tr][td]1[/td][td][align=center][b]2[/b][/align][/td]'
            '[td][align=right][/align][/td][/tr]\n'
            '[/table]',
        '|网址|\n|--|\n|https://a.com/x_y_z|':
            '[table]\n[tr][td][b]网址[/b][/td][/tr]\n'
            '[tr][td]https://a.com/x_y_z[/td][/tr]\n[/table]',
      });
    });

    test('转义', () {
      _expectConverted({
        r'\*甲\* \# \`x\`': '*甲* # `x`',
        r'\[b\]甲\[/b\]': '[${_zwsp}b]甲[$_zwsp/b]',
        r'\[注\]': '[注]',
      });
    });
  });

  group('混写 BBCode', () {
    test('BBCode 原样保留', () {
      _expectUnchanged([
        '[b]标题[/b](补充说明)',
        '[*]甲[*]乙',
        '正文\n======\n后文',
        '正文\n------\n后文',
        '正文\n---小标题---\n===标题===',
        '[code]\n# include <a>\n**x**\n[/code]',
        '[code=js]\na = b * c * d\n\n\n- x\n[/code]',
        '[img]https://a.com/*x*/b.png[/img]',
        '[img]./mon_202402/17/a_b_c.png[/img]',
        '[url=https://a.com/a_b_c]x_y_z[/url]',
        '[list]\n[*]甲\n[*]乙\n[/list]\n后文',
        '[list=1]\n[*]a[list][*]b[/list]\n[/list]',
        '[table]\n[tr][td20]甲[/td][td]乙[/td][/tr]\n[/table]',
        '[album=相册]\n./mon_1/_a_.png\n./mon_1/_b_.png\n[/album]',
        '[s:ac:哭笑][@用户_a_b]你好',
        '[collapse=提要]\n内容\n\n内容\n[/collapse]',
        '[dice]2d6+1d4[/dice] [cnarmory 服_务_器 名_字_]',
        '[size=120%]大[/size][color=red]红[/color][align=center]中[/align]',
        '没有闭合的 [url=https://a.com 和 [img]',
      ]);
    });

    test('引用、回复他人时带入的原文不转换', () {
      const header =
          '[pid=1,2,1]Reply[/pid] [b]Post by [uid=3]丙[/uid] '
          '(2024-02-17 10:00):[/b]';
      _expectConverted({
        '[quote]$header\n[quote]甲[/quote]\n2*3*4=24[/quote]\n**我**':
            '[quote]$header\n[quote]甲[/quote]\n2*3*4=24[/quote]\n[b]我[/b]',
        '[quote]$header\n\n- 他写的 **星号**\n1. a\n[/quote]\n\n**我**':
            '[quote]$header\n\n- 他写的 **星号**\n1. a\n[/quote]\n\n[b]我[/b]',
      });
      _expectUnchanged([
        '[b]Reply to [pid=1,2,1]Reply[/pid] Post by [uid=3]_a_[/uid] '
            '(2024-02-17 10:00)[/b]\n回复',
      ]);
    });

    test('标签内外的 Markdown 照常转换', () {
      _expectConverted({
        '**[color=red]红[/color]** [b]*x*[/b]':
            '[b][color=red]红[/color][/b] [b][i]x[/i][/b]',
        '[quote]\n- 甲\n- 乙\n[/quote]':
            '[quote]\n[list]\n[*]甲\n[*]乙\n[/list]\n[/quote]',
        '[collapse=x]\n**粗**\n```js\na[b]\n```\n[/collapse]':
            '[collapse=x]\n[b]粗[/b]\n[code=js]a[b][/code]\n[/collapse]',
        '[[b]粗[/b]](https://a.com)': '[url=https://a.com][b]粗[/b][/url]',
        '|A|\n|--|\n|[align=center]x[/align]|\n|y|':
            '[table]\n[tr][td][b]A[/b][/td][/tr]\n'
            '[tr][td][align=center]x[/align][/td][/tr]\n'
            '[tr][td]y[/td][/tr]\n[/table]',
      });
    });

    test('闭标签所在的行不会并入前面的列表', () {
      _expectConverted({
        '[quote]说明\n- 甲\n**完**[/quote]':
            '[quote]说明\n[list]\n[*]甲\n[/list]\n[b]完[/b][/quote]',
      });
    });

    test('代码里的标签显示为原文', () {
      _expectConverted({
        '```\n[b]x[/b][/code]\n```': '[code][b]x[/b][ /code][/code]',
        '```\n[code]x[/code]\n```': '[code][code]x[ /code][/code]',
        '> ```\n> [/code]\n> ```': '[quote][code][ /code][/code][/quote]',
      });
    });
  });

  test('表格后面的块级标签不会被并入表格', () {
    const table =
        '[table]\n[tr][td][b]甲[/b][/td][/tr]\n[tr][td]1[/td][/tr]\n[/table]';
    _expectConverted({
      '[quote]\n|甲|\n|--|\n|1|\n[/quote]\n后文': '[quote]\n$table\n[/quote]\n后文',
      '[collapse=乙]\n|甲|\n|--|\n|1|[/collapse]后文':
          '[collapse=乙]\n$table\n[/collapse]后文',
      '|甲|\n|--|\n|[align=center]1[/align]|':
          '[table]\n[tr][td][b]甲[/b][/td][/tr]\n'
          '[tr][td][align=center]1[/align][/td][/tr]\n[/table]',
    });
  });

  test('地址里带有另一个地址', () {
    const url = 'https://a.com/go?url=https://b.com/x_y_';
    _expectConverted({
      '[甲]($url)后文 *乙*': '[url=$url]甲[/url]后文 [i]乙[/i]',
      '![甲]($url)': '[img]$url[/img]',
      '<$url>': '[url]$url[/url]',
      '[甲](/read.php?u=https://b.com)':
          '[url=/read.php?u=https://b.com]甲[/url]',
    });
    _expectUnchanged([url]);
  });

  test('反引号之间的内容原样保留', () {
    _expectUnchanged([
      '`**kwargs**` ``a ` *b* `` `~~x~~`',
      '`[a](https://a.com)` `<https://a.com>` `\\*`',
      '`[b]粗体[/b]`',
      '```**x**```\n[url=https://a.com]*a*[/url]',
    ]);
    _expectConverted({
      '**用 `a**b` 调用**': '[b]用 `a**b` 调用[/b]',
      '- `*甲*` *乙*': '[list]\n[*]`*甲*` [i]乙[/i]\n[/list]',
      '[`*x*`](https://a.com)': '[url=https://a.com]`*x*`[/url]',
      '|甲|\n|--|\n|`a|*b*`|':
          '[table]\n[tr][td][b]甲[/b][/td][/tr]\n'
          '[tr][td]`a|*b*`[/td][/tr]\n[/table]',
      r'`\[b\]` `\[a-z\]`': '`[${_zwsp}b]` `\\[a-z\\]`',
      // 单独一个反引号、跨行的反引号不算。
      '`甲 **乙**\n丙` **丁**': '`甲 [b]乙[/b]\n丙` [b]丁[/b]',
      r'\`**甲**\`': '`[b]甲[/b]`',
    });
  });

  test('普通文字不被误当成 Markdown', () {
    _expectUnchanged([
      '',
      '  ',
      '第一行\n第二行',
      '行内代码不转换：`flutter run`、``x``',
      '甲\n\n\n\n乙',
      '尾部空行\n\n',
      '　　全角缩进\n　　第二段\n\n　　第三段',
      '    四空格缩进',
      '好~呀~ 谢谢~~~',
      '>_<\n>.<\n> _ <',
      '3. 第三点',
      '甲\n2026. 年度总结',
      '#1楼 说得对\n#',
      '-\n+\n*',
      '[1]: 参考',
      '[狗头](手动)',
      '[B 站] 推荐',
      'https://a.com/_x_/a*b*c?q=1',
      'a < b && c > d &amp; <b>x</b> &#9744;',
      'snake_case_name',
      '😀 表情',
    ]);
  });

  test('转换结果能被正文解析器正常显示', () {
    final html = NgaContentParser.parse(
      convertMarkdownToBbcode(
        '# 标题\n**粗**\n- 甲\n- 乙\n\n---\n\n```js\nx\n```\n\\[b\\]',
      ).replaceAll('\n', '<br/>'),
    );
    expect(html, contains("<h3><span style='font-size:130%;'>标题</span></h3>"));
    expect(html, contains('<b>粗</b>'));
    expect(html, contains('<ul><li>甲'));
    expect(html, contains('<hr/>'));
    expect(html, contains("<pre data-lang='js'><code>x</code></pre>"));
    expect(html, contains('[${_zwsp}b]'));
  });

  test('异常输入不报错，长文转换不超时', () {
    for (final source in [
      '>' * 500,
      '[' * 5000,
      '*' * 5000,
      '**a ' * 5000,
      '~~a ' * 5000,
      '`' * 5001,
      '` ' * 5000,
      '[quote]' * 2000,
      '[code]' * 2000,
      '- ' * 1000,
      'https://a.com/${'_*' * 5000}',
      '\uE0100\uE012 \uE0119999\uE012',
      '第一段 **粗** [b]x[/b] `c` https://a.com\n- 甲\n- 乙\n\n' * 1000,
    ]) {
      final watch = Stopwatch()..start();
      convertMarkdownToBbcode(source);
      expect(
        watch.elapsedMilliseconds,
        lessThan(3000),
        reason: source.substring(0, 20.clamp(0, source.length)),
      );
    }
  });
}
