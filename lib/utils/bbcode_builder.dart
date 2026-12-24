/// 按网页版编辑器（`js_bbscode_core.js` 的 `ubbcode.codeHelpCommon`、
/// `js_bbscode_smiles.js` 的 `ubbcode.codeHelpSpecial`）的格式生成 BBCode，
/// 以及读取提交时要用到的 `[@用户]` 和问答模板。
library;

/// 生成结果：成功时只有 [code]，参数不合法时只有 [error]。
typedef BbcodeResult = ({String? code, String? error});

BbcodeResult _ok(String code) => (code: code, error: null);
BbcodeResult _fail(String error) => (code: null, error: error);

final _httpRegex = RegExp(r'^https?://\S+$', caseSensitive: false);
final _mediaUrlRegex = RegExp(r'^(?:https?://|\./)\S+$', caseSensitive: false);
final _digitsRegex = RegExp(r'^\d+$');
final _cellSeparatorRegex = RegExp(r'[|｜]');

/// 网页版只识别这两种地址，且必须是 `http://` 并以 `#armory` 结尾。
final _d3ProfileRegex = RegExp(
  r'^https?://((?:tw|eu|us|cn)\.battle\.net/d3/[^/\s]+/profile/[^\-/\s]+-\d+/hero/\d+'
  r'|www\.diablo3\.com\.cn/profile/[^\-/\s]+-\d+/\d+)',
  caseSensitive: false,
);

bool isHttpUrl(String text) => _httpRegex.hasMatch(text.trim());

/// 方括号会提前结束标签，地址里的按 URL 编码写入。
String escapeBbcodeUrl(String url) =>
    url.trim().replaceAll('[', '%5B').replaceAll(']', '%5D');

List<String> _nonBlankLines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

/// 标签参数写在方括号里，不能包含 `]` 或换行。
String? _checkArgument(String name, String value, int maxLength) {
  if (value.length > maxLength) return '$name不能超过 $maxLength 个字';
  if (value.contains(']') || value.contains('\n')) return '$name不能包含 ] 或换行';
  return null;
}

/// 没有链接文字时目标写在标签内，否则写进参数。
BbcodeResult _linkTag(String tag, String target, String text) {
  final title = text.trim();
  return _ok(
    title.isEmpty ? '[$tag]$target[/$tag]' : '[$tag=$target]$title[/$tag]',
  );
}

BbcodeResult buildLinkCode(String url, String text) {
  final address = escapeBbcodeUrl(url);
  if (address.isEmpty) return _fail('请输入链接地址');
  return _linkTag('url', address, text);
}

BbcodeResult buildImageCode(String url) {
  final address = escapeBbcodeUrl(url);
  if (!_mediaUrlRegex.hasMatch(address)) {
    return _fail('请输入 http(s):// 开头的图片地址，本地图片请用「附件」上传');
  }
  return _ok('[img]$address[/img]');
}

BbcodeResult buildAlbumCode(String title, String images) {
  final name = title.trim();
  final error = _checkArgument('标题', name, 50);
  if (error != null) return _fail(error);
  final lines = _nonBlankLines(images);
  if (!lines.any((line) => line.contains('://') || line.contains('./'))) {
    return _fail('请输入图片地址，每行一个');
  }
  final arg = name.isEmpty ? '' : '=$name';
  return _ok('[album$arg]\n${lines.join('\n')}\n[/album]');
}

BbcodeResult buildVideoCode(String url) {
  final address = escapeBbcodeUrl(url);
  if (!_mediaUrlRegex.hasMatch(address)) {
    return _fail('请输入 http(s):// 开头的视频地址');
  }
  return _ok('[flash]$address[/flash]');
}

/// 网页版最多解析 6 层嵌套列表，更深的会残留标签。
const _maxListDepth = 6;
final _indentRegex = RegExp(r'^\s*');

/// 每行一条，行首缩进比上一条多的作为它的下一级。
BbcodeResult buildListCode(String items, {bool ordered = false}) {
  final openTag = ordered ? '[list=1]\n' : '[list]\n';
  final buffer = StringBuffer();
  final indents = <int>[]; // 各层列表的缩进宽度
  for (final line in items.split('\n')) {
    final text = line.trim();
    if (text.isEmpty) continue;
    final indent = _indentRegex
        .stringMatch(line)!
        .replaceAll('\t', '    ')
        .replaceAll('\u3000', '  ')
        .length;
    // 缩进介于两层之间时留在较深的一层。
    while (indents.length > 1 && indent <= indents[indents.length - 2]) {
      indents.removeLast();
      buffer.write('[/list]\n');
    }
    if (indents.isEmpty ||
        (indent > indents.last && indents.length < _maxListDepth)) {
      indents.add(indent);
      buffer.write(openTag);
    } else if (indent < indents.last) {
      indents.last = indent;
    }
    buffer.write('[*]$text\n');
  }
  if (indents.isEmpty) return _fail('请输入列表内容，每行一条');
  buffer.write(List.filled(indents.length, '[/list]').join('\n'));
  return _ok(buffer.toString());
}

/// 每行一行表格。内容含 Tab（从表格软件复制）时按 Tab 分列，否则按 `|` 分列；
/// 列数不足的行补空单元格。
BbcodeResult buildTableCode(String content) {
  final separator = content.contains('\t') ? '\t' : _cellSeparatorRegex;
  final rows = [
    for (final line in content.split('\n'))
      if (line.trim().isNotEmpty)
        [for (final cell in line.split(separator)) cell.trim()],
  ];
  if (rows.isEmpty) return _fail('请输入表格内容');
  final columns = rows.map((row) => row.length).reduce((a, b) => a > b ? a : b);
  final buffer = StringBuffer('[table]\n');
  for (final row in rows) {
    buffer.write('[tr]');
    for (var i = 0; i < columns; i++) {
      buffer.write('[td]${i < row.length ? row[i] : ''}[/td]');
    }
    buffer.write('[/tr]\n');
  }
  buffer.write('[/table]');
  return _ok(buffer.toString());
}

/// [type] 为 `tid`（主题）或 `pid`（回复）。
BbcodeResult buildPostLinkCode(String type, String id, String text) {
  final value = id.trim();
  if (!_digitsRegex.hasMatch(value)) return _fail('请输入数字 ID');
  return _linkTag(type, value, text);
}

/// 上限与网页版解析一致：每组最多 10 个骰子，面数最多 100000。
BbcodeResult buildDiceCode(String expression) {
  final value = expression.replaceAll(RegExp(r'\s'), '').toLowerCase();
  if (!value.contains('d')) return _fail('请输入骰子，如 d100、2d6+1d4');
  for (final term in value.split('+')) {
    final match = RegExp(r'^(?:(\d*)d)?(\d+)$').firstMatch(term);
    if (match == null) return _fail('格式不正确，如 d100、2d6+1d4');
    final countText = match.group(1);
    if (countText == null) continue; // 不带 d 的纯数字加值
    final count = countText.isEmpty ? 1 : int.tryParse(countText);
    final faces = int.tryParse(match.group(2)!);
    if (count == null || count < 1 || count > 10) {
      return _fail('每组骰子数量为 1～10 个');
    }
    if (faces == null || faces < 1 || faces > 100000) {
      return _fail('骰子面数为 1～100000');
    }
  }
  return _ok('[dice]$value[/dice]');
}

/// 只生成开标签，正文由编辑器包裹选中文字。
BbcodeResult buildCollapseOpenTag(String title) {
  final value = title.trim();
  final error = _checkArgument('提要', value, 50);
  if (error != null) return _fail(error);
  return _ok(value.isEmpty ? '[collapse]' : '[collapse=$value]');
}

/// 同一页内的相同词共用一份注解，因此注解内容可以留空。
BbcodeResult buildDictCode(String term, String explanation) {
  final word = term.trim();
  if (word.isEmpty) return _fail('请输入词语');
  final error = _checkArgument('词语', word, 20);
  if (error != null) return _fail(error);
  return _ok('[dict][$word]${explanation.trim()}[/dict]');
}

BbcodeResult buildIframeCode(String url, String height, String width) {
  final address = escapeBbcodeUrl(url);
  if (!isHttpUrl(address)) return _fail('请输入 http(s):// 开头的网页地址');
  final h = height.trim();
  final w = width.trim();
  if ([h, w].any((v) => v.isNotEmpty && !_digitsRegex.hasMatch(v))) {
    return _fail('高度和宽度只能填数字');
  }
  if (h.isEmpty && w.isNotEmpty) return _fail('填写宽度时需要同时填写高度');
  final arg = h.isEmpty ? '' : (w.isEmpty ? '=$h' : '=$h,$w');
  return _ok('[iframe$arg]$address[/iframe]');
}

BbcodeResult buildAchievementCode(String title, String text, String icon) {
  final name = title.trim();
  final description = text.trim();
  if (name.isEmpty || name.length > 40) return _fail('成就名字为 1～40 个字');
  if (description.isEmpty || description.length > 100) {
    return _fail('成就说明为 1～100 个字');
  }
  final image = escapeBbcodeUrl(icon);
  if (image.isNotEmpty && !isHttpUrl(image)) {
    return _fail('图标需要是 http(s):// 开头的完整地址');
  }
  return _ok(
    '[customachieve]\n[title]$name[/title]\n[txt]$description[/txt]\n'
    '${image.isEmpty ? '' : '[img]$image[/img]\n'}[/customachieve]',
  );
}

// 提交时以 Tab 分隔用户名，所以名字里不能含 Tab。
final _mentionRegex = RegExp(r'\[@([^\]\r\n\t]{2,30})\]');

/// 正文里 `[@用户]` 的用户名；与网页版一致，去重后最多 5 个。
List<String> extractMentions(String content) => _mentionRegex
    .allMatches(content)
    .map((m) => m.group(1)!.trim())
    .where((name) => name.isNotEmpty)
    .toSet()
    .take(5)
    .toList();

/// 问答模板的一个问题及其回答，没有回答时 [answer] 为空。
typedef QuestionAnswer = ({String question, String answer});

final _answerTemplateRegex = RegExp(r'\[template=[^\]]*chartqa');
final _questionRegex = RegExp(r'\[question\]([\s\S]*?)\[/question\]');

/// 主题回帖模板里的问题，只支持问答模板。
List<String> parseTemplateQuestions(String template) => [
  if (template.contains(_answerTemplateRegex))
    for (final m in _questionRegex.allMatches(template))
      if (m.group(1)!.trim() case final question when question.isNotEmpty)
        question,
];

/// 问答模板的回答，附在回帖正文末尾；一个都没回答时为空。
String buildAnswerTemplate(List<QuestionAnswer> items) {
  if (items.every((item) => item.answer.trim().isEmpty)) return '';
  final buffer = StringBuffer('\n[template=chartqa]\n');
  for (final (:question, :answer) in items) {
    buffer.write(
      '[question]$question[/question]\n[answer]${answer.trim()}[/answer]\n\n',
    );
  }
  return (buffer..write('[/template]')).toString();
}

/// [region] 为 `cn` / `tw` / `us` / `eu`。
BbcodeResult buildArmoryCode(String region, String realm, String player) {
  final server = realm.trim();
  final name = player.trim();
  if (server.isEmpty || name.isEmpty) return _fail('请输入服务器名和玩家名');
  final error =
      _checkArgument('服务器名', server, 50) ?? _checkArgument('玩家名', name, 50);
  if (error != null) return _fail(error);
  if (name.contains(' ')) return _fail('玩家名不能包含空格');
  return _ok('[${region}armory $server $name]');
}

BbcodeResult buildD3ArmoryCode(String url) {
  final match = _d3ProfileRegex.firstMatch(url.trim());
  if (match == null) return _fail('请输入战网 Diablo3 人物页面的地址');
  return _ok('[url]http://${match.group(1)}#armory[/url]');
}
