import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/data/entity/lor_deck.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/float_groups.dart';

/// 把楼层 UBB 正文转成适合复制的纯文本。
///
/// 先走与渲染相同的 [NgaContentParser.parse]，再把 HTML 拍平成文字：
/// - `<br>` 与块级元素边界换行，连续空行最多保留一行；
/// - 引用其他楼层的 `<nga_quote>`（含 Reply to 标题条）不复制，只保留本楼的话；
/// - 图片记作 `[图片]`，表情、加密块分别记作 `[表情]`、`[加密内容]`；
/// - 折叠块按展开后的正文输出，链接保留显示文字。
String ngaContentToPlainText(
  String? content, {
  int? authorId,
  int? tid,
  int? pid,
}) {
  if (content == null || content.isEmpty) return '';
  final html = NgaContentParser.parse(
    content,
    authorId: authorId,
    tid: tid,
    pid: pid,
  );
  return htmlToPlainText(html);
}

/// 从楼层 UBB 正文提取单行可读摘要（复用 [ngaContentToPlainText] 并按字素簇安全截断）。
String ngaContentToExcerpt(
  String? content, {
  int maxLength = 90,
  int? authorId,
  int? tid,
  int? pid,
}) {
  final plain = ngaContentToPlainText(
    content,
    authorId: authorId,
    tid: tid,
    pid: pid,
  );
  if (plain.isEmpty) return '';
  final singleLine = plain.replaceAll(RegExp(r'\s+'), ' ').trim();
  final chars = singleLine.characters;
  if (chars.length <= maxLength) return singleLine;
  return '${chars.take(maxLength)}…';
}

/// 把 [NgaContentParser] 输出的 HTML 转成纯文本，规则见 [ngaContentToPlainText]。
String htmlToPlainText(String html) {
  if (html.isEmpty) return '';
  final fragment = html_parser.parseFragment(html);
  final buffer = StringBuffer();
  _write(fragment.nodes, buffer);
  return buffer
      .toString()
      .replaceAll(' ', ' ')
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// [NgaContentParser] 输出的 HTML 中最外层文字的长度，不计引用、加粗等标签里的
/// 文字，与网页版 `postDispCalcContentLength` 一致。
int ngaTopLevelTextLength(String html) => html_parser
    .parseFragment(html)
    .nodes
    .whereType<dom.Text>()
    .fold(0, (length, node) => length + node.data.length);

const _skippedTags = {'nga_quote', 'script', 'style'};

void _write(List<dom.Node> nodes, StringBuffer buffer) {
  for (final node in nodes) {
    if (node is dom.Text) {
      buffer.write(node.text);
    } else if (node is dom.Element) {
      _writeElement(node, buffer);
    }
  }
}

void _writeElement(dom.Element element, StringBuffer buffer) {
  final tag = element.localName;
  if (_skippedTags.contains(tag)) return;
  switch (tag) {
    case 'br':
      buffer.write('\n');
      return;
    case 'hr':
      _newLine(buffer);
      return;
    case 'img' || 'nga_img_button':
      buffer.write('[图片]');
      return;
    case 'nga_audio':
      buffer.write('[音频]');
      return;
    case 'nga_video' || 'nga_bilibili':
      buffer.write('[视频]');
      return;
    case 'nga_emoticon':
      buffer.write('[表情]');
      return;
    case 'nga_crypt':
      _newLine(buffer);
      buffer.write('[加密内容]');
      _newLine(buffer);
      return;
    case 'nga_armory':
      _newLine(buffer);
      final realm = element.attributes['realm'] ?? '';
      final name = element.attributes['name'] ?? '';
      buffer.write(
        // 深空之眼的参数是密钥和用户编号，没有可读的名字，保留标签原文。
        element.attributes['game'] == 'skzy'
            ? '[skzy-armory-$realm]'
            : [realm, name].where((text) => text.isNotEmpty).join(' '),
      );
      _newLine(buffer);
      return;
    case 'nga_hs_deck':
      _newLine(buffer);
      final cards = HsDeckCard.decode(element.attributes['cards'] ?? '');
      for (final card in cards) {
        buffer.writeln('${card.cost} ${card.name} x${card.count}');
      }
      return;
    case 'nga_lor_deck':
      _newLine(buffer);
      final code = element.attributes['code'] ?? '';
      buffer.writeln(code);
      for (final card in LorDeck.decode(code) ?? const <LorDeckCard>[]) {
        buffer.writeln('${card.cost} ${card.name} x${card.count}');
      }
      return;
    case 'nga_dice':
      final original = element.attributes['original'] ?? '';
      final expanded = element.attributes['expanded'] ?? '';
      final total = element.attributes['total'] ?? '';
      if (original.isEmpty && expanded.isEmpty && total.isEmpty) return;
      _newLine(buffer);
      buffer.write('ROLL : $original=$expanded=$total');
      _newLine(buffer);
      return;
    case 'td' || 'th':
      _write(element.nodes, buffer);
      buffer.write('\t');
      return;
  }
  // 表格行只在纯文本里单独成行。
  final isBlock = tag == 'tr' || ngaBlockTags.contains(tag);
  if (isBlock) _newLine(buffer);
  if (tag == 'collapse' || tag == 'album') {
    final title = element.attributes['title']?.trim();
    if (title != null && title.isNotEmpty) {
      buffer.write(title);
      _newLine(buffer);
    }
  }
  _write(element.nodes, buffer);
  if (isBlock) _newLine(buffer);
}

/// 已在行首时不重复换行，避免块元素嵌套产生多余空行。
void _newLine(StringBuffer buffer) {
  if (buffer.isEmpty) return;
  final text = buffer.toString();
  if (!text.endsWith('\n')) buffer.write('\n');
}
