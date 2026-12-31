import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' show parseFragment;

/// 渲染时独占一行的标签。
const ngaBlockTags = {
  'address',
  'album',
  'article',
  'aside',
  'blockquote',
  'body',
  'center',
  'collapse',
  'dd',
  'details',
  'div',
  'dl',
  'dt',
  'figure',
  'footer',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'header',
  'hr',
  'li',
  'main',
  'nav',
  'nga_achieve',
  'nga_armory',
  'nga_audio',
  'nga_bilibili',
  'nga_crypt',
  'nga_dice',
  'nga_float',
  'nga_floats',
  'nga_headline',
  'nga_headline_item',
  'nga_headline_slide',
  'nga_headline_slides',
  'nga_hs_deck',
  'nga_lor_deck',
  'nga_quote',
  'nga_video',
  'ol',
  'p',
  'pre',
  'section',
  'table',
  'ul',
};

/// 网页版里带 `clear: both` 或占满整行、会把浮动内容挡在上方的标签。
const _clearingTags = {'h3', 'h5', 'hr', 'nga_headline', 'table'};

const _floatTag = 'nga_float';

/// 浮动排版会把跨过浮动底边的内容量多次，耗时按嵌套层数成倍增长，更深的浮动按
/// 普通内容显示。
const _maxFloatDepth = 4;

/// 把 `[l]` / `[r]` 生成的 `<nga_float>` 与排在它旁边的内容包进 `<nga_floats>`。
///
/// CSS 的浮动影响后面所有兄弟节点，而渲染层只能排版自己的子节点，所以这里按
/// 网页版的规则圈出范围：从浮动所在的那一行开始，到分隔线、标题、表格或父元素
/// 结束为止。范围内的文字按换行拆成一行一个 `<div>`，由渲染层决定每一行排在
/// 浮动旁边还是下方。
String groupNgaFloats(String html) {
  if (!html.contains('<$_floatTag')) return html;
  final fragment = parseFragment(html);
  _groupChildren(fragment, 0);
  return fragment.outerHtml;
}

/// [depth] 为外面已有的浮动层数。
void _groupChildren(dom.Node parent, int depth) {
  final hasFloats = depth < _maxFloatDepth && parent.nodes.any(_isFloat);
  for (final child in parent.nodes) {
    if (child is dom.Element) {
      _groupChildren(child, hasFloats ? depth + 1 : depth);
    }
  }
  if (!hasFloats) return;

  final output = <dom.Node>[];
  // 当前这一行里还没换行的内容：行中出现浮动时，整行都要排到它旁边。
  final line = <dom.Node>[];
  dom.Element? group;
  var afterBlock = false;

  void flushLine() {
    final target = group;
    if (target == null) {
      output.addAll(line);
    } else if (!line.every(_isBlankText)) {
      target.append(_wrapLine(line));
      afterBlock = false;
    }
    line.clear();
  }

  for (final node in parent.nodes.toList()) {
    node.remove();
    if (_isFloat(node)) {
      if (group == null) output.add(group = dom.Element.tag('nga_floats'));
      group.append(node);
    } else if (_isClearing(node)) {
      flushLine();
      group = null;
      output.add(node);
    } else if (node is dom.Element && node.localName == 'br') {
      final target = group;
      if (target == null) {
        line.add(node);
        flushLine();
      } else if (!line.every(_isBlankText)) {
        flushLine();
      } else {
        // 块元素后紧跟的第一个换行不占行，其余的保留成空行。
        line.clear();
        if (!afterBlock) target.append(_wrapLine([node]));
        afterBlock = false;
      }
    } else if (_isBlock(node)) {
      flushLine();
      (group?.append ?? output.add)(node);
      afterBlock = true;
    } else {
      line.add(node);
    }
  }
  flushLine();
  output.forEach(parent.append);
}

dom.Element _wrapLine(List<dom.Node> nodes) {
  final line = dom.Element.tag('div');
  nodes.forEach(line.append);
  return line;
}

bool _isFloat(dom.Node node) =>
    node is dom.Element && node.localName == _floatTag;

bool _isBlock(dom.Node node) =>
    node is dom.Element && ngaBlockTags.contains(node.localName);

/// 对齐用的 `<div>` 或引用框里有分隔线、表格时，整块排到浮动下方：网页版只把
/// 分隔线和表格往下推，渲染层不能把一个框拆开。
bool _isClearing(dom.Node node) =>
    node is dom.Element &&
    (_clearingTags.contains(node.localName) ||
        const {'div', 'blockquote'}.contains(node.localName) &&
            node.children.any((child) => _isClearing(child)));

bool _isBlankText(dom.Node node) =>
    node is dom.Text && node.text.trim().isEmpty;
