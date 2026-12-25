/// 把 Markdown 正文转换为 BBCode，正文里混写的 BBCode 原样保留。
///
/// 网页版不解析 Markdown（`js_bbscode_core.js` 中的开关处于注释状态），所以
/// 只能在提交前转换。流程：把 BBCode 换成占位符 → 用 `markdown` 包解析 →
/// 输出 BBCode → 放回占位符。
library;

import 'package:markdown/markdown.dart';
import 'package:flutter_nga/utils/bbcode_builder.dart';

/// 占位符：`起始符 + 序号 + _markEnd`，用私有区字符，不会被当成标点或空白。
const _inlineMark = '\uE010';

/// 列表、引用等块级标签的占位符，用来避免标签所在的行被并入前面的列表项。
const _blockMark = '\uE011';
const _markEnd = '\uE012';
final _markRegex = RegExp('[$_inlineMark$_blockMark](\\d+)$_markEnd');

/// 表格行最后一个 `|` 后面的块级标签。超出表头列数的单元格会被丢弃，所以
/// `|甲|[/quote]` 里的闭标签要另起一行。
final _rowEndRegex = RegExp(
  '^([ \\t>]*\\|[^\\n]*\\|)[ \\t]*($_blockMark\\d+$_markEnd[^|\\n]*)\$',
  multiLine: true,
);

/// 整段保留的标签，内容不当作 Markdown。
const _verbatimTags =
    r'code|img-?\d{0,3}|flash|media|attach|iframe|crypt|dice|album|'
    r'customachieve|hsdeck|lordeck|template|dict|url|uid|pid|tid|fid|stid|'
    r'item|spell|quest|npc|achieve';

/// 只保留标签本身，内容照常转换。
const _blockTags =
    r'quote|collapse|list|table|tr|td|align|randomblock|l|r|h|headline|'
    r'lessernuke\d?';
const _inlineTags = 'b|i|u|del|sup|sub|upup|color|size|font|hltxt|stripbr';

/// 标签参数：`[size=120%]`、`[size 120%]`、`[td20]`。
const _tagArgument = r'(?:[=\s\d][^\[\]\n]*)?';

/// 链接括号里的地址：`https://…`、`./…`、`read.php…`、`a.com…`。
const _addressStart =
    r'\s*<?(?:https?://|mailto:|\.?/|[\w-]+\.php|[\w-]+(?:\.[\w-]+)*\.[a-z]{2,})';

/// 不含引用标签的文字。
const _unquoted = r'(?:(?!\[/?quote)[\s\S])*';

final _protectRegex = RegExp(
  // Markdown 代码块、转义先占住位置，里面的 BBCode 不算标签。
  r'(?<markdown>'
  r'^(?:[ \t]|>)*(?<fence>`{3,}(?=[^`\n]*\n)|~{3,})[^\n]*\n'
  r'[\s\S]*?(?:^(?:[ \t]|>)*\k<fence>[`~]*[ \t]*$|(?![\s\S]))'
  r'|\\[!-/:-@\[-`{-~]'
  // 链接的目标地址会被编码，里面不能有占位符。
  '|(?<=\\])\\((?=$_addressStart)(?:[^\\s()]|\\([^\\s()]*\\))*(?=[\\s)])'
  r'|<https?://[^\s<>]*>)'
  // 同一行内成对的反引号，连同内容原样保留。
  r'|(?<!`)(?<tick>`+)(?!`)[^\n]*?(?<!`)\k<tick>(?!`)'
  // 引用、回复别人时带入的原文，其中可能还有一层引用。
  '|(?<cited>\\[quote\\]\\[(?:pid|tid)=$_unquoted'
  '(?:\\[quote[^\\]]*\\]$_unquoted\\[/quote\\]$_unquoted)*\\[/quote\\])'
  r'|^\[b\]Reply to \[(?:pid|tid)=[^\n]*?\[/b\]'
  '|(?<verbatim>'
  '\\[(?<tag>$_verbatimTags)(?:[=\\s][^\\[\\]\\n]*)?\\]'
  '[\\s\\S]*?\\[/\\k<tag>\\])'
  '|(?<block>\\[/?(?:$_blockTags)$_tagArgument\\]|\\[\\*\\])'
  '|\\[/?(?:$_inlineTags)$_tagArgument\\]'
  r'|\[@[^\]\n]{2,20}\]|\[s:[^\]\n]{1,20}\]'
  r'|\[(?:(?:cn|tw|us|eu)(?:d3)?|(?:cn|us|kr|eu|xb|ps)ow|cnwot|(?:cn)?jn)'
  r'armory [^\]\n]+\]'
  r'|\[skzy-?armory-?[a-z0-9]{1,32}\]'
  // 数据库链接：`[wow,item,cn[名称]]`、`[item=1234[名称]]`。
  r'|\[(?:wow|wowdb|lol|hscard|d3db|crdb|item|spell|quest|npc|achieve)'
  r'(?:[=,][^\[\]\n]*)?\[[^\[\]\n]+\]\]'
  // `[狗头](手动)` 括号里不是地址，不当链接。
  '|\\](?=\\((?!$_addressStart))'
  // 裸地址里的 `_`、`*` 不是强调。
  r'|https?://[^\s\[\]<>()|`\u3000-\u303F\u4E00-\u9FFF\uFF00-\uFFEF]+(?<![*_~])',
  multiLine: true,
  caseSensitive: false,
);

/// 反引号里转义的标签：`\[b\]`、`\[/b\]`、`\[*\]`。
final _escapedTagRegex = RegExp(
  '\\\\\\[(/?(?:$_verbatimTags|$_blockTags|$_inlineTags)$_tagArgument|'
  r'\*|(?:@|s:)[^\[\]\n]+)\\\]',
  caseSensitive: false,
);

/// NGA 没有转义写法，要按原文显示的标签在 `[` 后插入零宽空格。
const _zeroWidthSpace = '\u200B';
final _codeCloseRegex = RegExp(r'\[(?=/code\])', caseSensitive: false);

final _edgeLinesRegex = RegExp(r'^\n+|\n+$');
final _codeLanguageRegex = RegExp(r'^[\w+#.\-]{1,20}$');

/// 网页版高亮使用的语言名。
const _codeLanguages = {'python': 'py', 'html': 'xml', 'javascript': 'js'};

String convertMarkdownToBbcode(String source) {
  final kept = <String>[];
  String restore(String text) => text.replaceAllMapped(_markRegex, (m) {
    final index = int.parse(m.group(1)!);
    return index < kept.length ? kept[index] : m.group(0)!;
  });

  final text = source.replaceAll('\r\n', '\n').replaceAllMapped(_protectRegex, (
    match,
  ) {
    final m = match as RegExpMatch;
    final raw = m.group(0)!;
    if (m.namedGroup('markdown') != null) return raw;
    final isBlock =
        m.namedGroup('block') != null ||
        m.namedGroup('cited') != null ||
        (m.namedGroup('verbatim') != null && raw.contains('\n'));
    kept.add(
      m.namedGroup('tick') == null
          ? raw
          : raw.replaceAllMapped(
              _escapedTagRegex,
              (tag) => '[$_zeroWidthSpace${tag.group(1)}]',
            ),
    );
    return '${isBlock ? _blockMark : _inlineMark}'
        '${kept.length - 1}$_markEnd';
  });

  // 解析会丢掉末尾的空白，单独留出来。
  final trimmed = text.trimRight();
  final body = trimmed.replaceAllMapped(
    _rowEndRegex,
    (m) => restore(m.group(2)!).startsWith('[/')
        ? '${m.group(1)}\n${m.group(2)}'
        : m.group(0)!,
  );
  final nodes = Document(
    encodeHtml: false,
    withDefaultBlockSyntaxes: false,
    withDefaultInlineSyntaxes: false,
    blockSyntaxes: const [
      _BlankLineSyntax(),
      FencedCodeBlockSyntax(),
      _HeaderSyntax(),
      _BlockquoteSyntax(),
      _DividerSyntax(),
      TableSyntax(),
      _ListSyntax(),
      _TaggedLineSyntax(),
      ParagraphSyntax(),
    ],
    inlineSyntaxes: [
      _EscapedTagSyntax(),
      EscapeSyntax(),
      _PairSyntax.strong(),
      _PairSyntax.strikethrough(),
      LinkSyntax(),
      ImageSyntax(),
      AutolinkSyntax(),
      LineBreakSyntax(),
      EmphasisSyntax.asterisk(),
      EmphasisSyntax.underscore(),
    ],
  ).parse(body);
  return restore(_BbcodeWriter(restore).blocks(nodes)) +
      text.substring(trimmed.length);
}

/// 保留空行，连续的空行也不合并。
class _BlankLineSyntax extends EmptyBlockSyntax {
  const _BlankLineSyntax();

  @override
  Node? parse(BlockParser parser) {
    super.parse(parser);
    return Element.empty('blank');
  }
}

/// `#` 后没有文字时按原文显示，否则会输出空标题（显示为分隔线）。
class _HeaderSyntax extends HeaderSyntax {
  const _HeaderSyntax();

  static final _contentRegex = RegExp(r'^ {0,3}#{1,6}[ \t].*[^#\s]');

  @override
  bool canParse(BlockParser parser) =>
      super.canParse(parser) && parser.matches(_contentRegex);
}

/// 与标准不同：没有 `>` 的下一行不并入引用，方便引用后直接换行回复；
/// `>_<` 之类的颜文字不当引用。
class _BlockquoteSyntax extends BlockquoteSyntax {
  const _BlockquoteSyntax();

  static final _pattern = RegExp(
    r'^ {0,3}>(?!\s*[_.\-/\\~wo]+\s*[<>])[ \t]?(.*)$',
    caseSensitive: false,
  );

  @override
  RegExp get pattern => _pattern;

  @override
  List<Line> parseChildLines(BlockParser parser) {
    final lines = <Line>[];
    while (!parser.isDone) {
      final match = pattern.firstMatch(parser.current.content);
      if (match == null) break;
      lines.add(Line(match.group(1)!));
      parser.advance();
    }
    return lines;
  }
}

/// `------` 本来就是 NGA 的分隔线，不转换。
class _DividerSyntax extends HorizontalRuleSyntax {
  const _DividerSyntax();

  static final _nativeRegex = RegExp(r'^\s*-{6,}\s*$');

  @override
  bool canParse(BlockParser parser) =>
      super.canParse(parser) && !parser.matches(_nativeRegex);
}

/// NGA 的有序列表只能从 1 编号，其他数字开头的行保留原文。
class _ListSyntax extends ListSyntax {
  const _ListSyntax();

  static final _pattern = RegExp(r'^ {0,3}(?:(1)[.)]|[*+-])[ \t]+(\S.*)$');

  @override
  RegExp get pattern => _pattern;

  @override
  Node parse(BlockParser parser) {
    final list = super.parse(parser);
    // 列表解析会吞掉后面的空行，退回去交给 [_BlankLineSyntax]。
    do {
      parser.retreat();
    } while (parser.current.isBlankLine);
    parser.advance();
    return list;
  }
}

/// 含块级标签的行单独成段，避免 `[/quote]` 被并入前面的列表项或表格；单元格
/// 里的标签除外。
class _TaggedLineSyntax extends BlockSyntax {
  const _TaggedLineSyntax();

  static final _pattern = RegExp(_blockMark);

  @override
  RegExp get pattern => _pattern;

  @override
  bool canEndBlock(BlockParser parser) =>
      parser.currentSyntax is! TableSyntax ||
      !parser.current.content.contains('|');

  @override
  Node? parse(BlockParser parser) {
    final line = parser.current.content;
    parser.advance();
    return Element('p', [UnparsedContent(line)]);
  }
}

/// `\[b\]`：转义后的标签按原文显示。
class _EscapedTagSyntax extends InlineSyntax {
  _EscapedTagSyntax()
    : super(r'\\\[(?=[a-z/*@])', startCharacter: 0x5C, caseSensitive: false);

  @override
  bool onMatch(InlineParser parser, Match match) {
    parser.addNode(Text('[$_zeroWidthSpace'));
    return true;
  }
}

/// 同一行内成对的 `**` / `~~`。
///
/// 标准规则要求标点外侧有空白，中文的 `**注意：**这里` 会失效；`~~` 也不用
/// 包里的实现，因为它把 `好~呀~` 里的单个 `~` 也当删除线。
class _PairSyntax extends InlineSyntax {
  _PairSyntax.strong()
    : _tag = 'strong',
      super(
        r'(?<!\*)\*\*(?![\s*])((?:(?!\*\*)[^\n])+)(?<![\s*])\*\*(?!\*)',
        startCharacter: 0x2A,
      );

  _PairSyntax.strikethrough()
    : _tag = 'del',
      super(
        r'(?<!~)~~(?![\s~])((?:(?!~~)[^\n])+)(?<![\s~])~~(?!~)',
        startCharacter: 0x7E,
      );

  final String _tag;

  @override
  bool onMatch(InlineParser parser, Match match) {
    parser.addNode(Element(_tag, parser.document.parseInline(match.group(1)!)));
    return true;
  }
}

/// 把 Markdown 语法树写成 BBCode。
class _BbcodeWriter {
  const _BbcodeWriter(this._restore);

  /// 把占位符换回原文，用于代码、地址等需要真实内容的地方。
  final String Function(String text) _restore;

  static const _blockElements = {
    'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', //
    'blockquote', 'ul', 'ol', 'pre', 'table',
  };

  String blocks(List<Node> nodes) => nodes.map(_node).join('\n');

  String _children(Element element) =>
      (element.children ?? const []).map(_node).join();

  String _node(Node node) {
    if (node is! Element) return node.textContent;
    return switch (node.tag) {
      'h1' => '[h][size=130%]${_children(node)}[/size][/h]',
      'h2' => '[h]${_children(node)}[/h]',
      'h3' || 'h4' || 'h5' || 'h6' || 'strong' => '[b]${_children(node)}[/b]',
      'em' => '[i]${_children(node)}[/i]',
      'del' => '[del]${_children(node)}[/del]',
      'hr' => '======',
      'br' => '\n',
      'blockquote' =>
        '[quote]${blocks(node.children!).replaceAll(_edgeLinesRegex, '')}'
            '[/quote]',
      'ul' => _list('[list]', node),
      'ol' => _list('[list=1]', node),
      'pre' => _codeBlock(node.children!.first as Element),
      'table' => _table(node),
      'a' => _link(node),
      'img' => '[img]${_url(node.attributes['src'])}[/img]',
      _ => _children(node),
    };
  }

  String _url(String? address) => escapeBbcodeUrl(_restore(address ?? ''));

  String _link(Element link) {
    final url = _url(link.attributes['href']);
    final title = _children(link);
    return title.isEmpty || _restore(title) == url
        ? '[url]$url[/url]'
        : '[url=$url]$title[/url]';
  }

  String _codeBlock(Element code) {
    final name = (code.attributes['class'] ?? '')
        .replaceFirst('language-', '')
        .toLowerCase();
    final language = _codeLanguages[name] ?? name;
    final argument = _codeLanguageRegex.hasMatch(language) ? '=$language' : '';
    final text = code.textContent;
    final body = text.endsWith('\n')
        ? text.substring(0, text.length - 1)
        : text;
    // 代码里的 `[/code]` 会提前结束代码块。网页版不还原代码块里的数字编码，
    // 零宽空格会显示成 `&#8203;`，所以插入普通空格。
    final content = _restore(body).replaceAll(_codeCloseRegex, '[ ');
    return '[code$argument]$content[/code]';
  }

  String _list(String openTag, Element list) {
    final buffer = StringBuffer('$openTag\n');
    for (final item in list.children!) {
      buffer.write('[*]${_listItem(item as Element)}\n');
    }
    return (buffer..write('[/list]')).toString();
  }

  /// 条目里的文字与子列表、代码块等各占一行，空行去掉。
  String _listItem(Element item) {
    var output = '';
    var afterBlock = false;
    for (final child in item.children!) {
      if (child is Element && child.tag == 'blank') continue;
      final isBlock = child is Element && _blockElements.contains(child.tag);
      final text = _node(child);
      if ((isBlock || afterBlock) &&
          output.isNotEmpty &&
          !output.endsWith('\n') &&
          !text.startsWith('\n')) {
        output += '\n';
      }
      output += text;
      afterBlock = isBlock;
    }
    return output;
  }

  String _table(Element table) {
    final buffer = StringBuffer('[table]\n');
    for (final section in table.children!) {
      for (final row in (section as Element).children!) {
        buffer
          ..write('[tr]')
          ..writeAll((row as Element).children!.map(_tableCell))
          ..write('[/tr]\n');
      }
    }
    return (buffer..write('[/table]')).toString();
  }

  String _tableCell(Node node) {
    final cell = node as Element;
    var text = _children(cell);
    if (cell.tag == 'th' && text.isNotEmpty) text = '[b]$text[/b]';
    final align = cell.attributes['align'];
    if (align == 'center' || align == 'right') {
      text = '[align=$align]$text[/align]';
    }
    return '[td]$text[/td]';
  }
}
