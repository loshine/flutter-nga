import 'dart:math';

import 'package:collection/collection.dart' show ListExtensions;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/emoticon.dart';
import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/data/entity/lor_deck.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dice_roller.dart';
import 'package:flutter_nga/utils/name_utils.dart';
import 'package:flutter_nga/utils/parser/float_groups.dart';
import 'package:flutter_nga/utils/parser/nga_crypt.dart';
import 'package:flutter_nga/utils/picture_utils.dart';

/// `[@用户]` 链接的 class，渲染层据此设置样式。
const ngaMentionClass = 'nga_mention';

final _htmlBreak = RegExp(r'<br\s*/?>', caseSensitive: false);
final _leadingBreaksRegex = RegExp(r'^(?:\s|<br\s*/?>)*', caseSensitive: false);
final _collapseTokenRegex = RegExp(
  r'\[collapse(?:=([^\]]{1,50}))?\]|\[/collapse\]',
  caseSensitive: false,
);

typedef _ParseCacheKey = ({
  bool isComment,
  String content,
  int? authorId,
  int? tid,
  int? pid,
  bool noImg,
  bool isSignature,
  String? quotedSnippet,
});

class NgaContentParser {
  static final Parser _lesserNukeParser = _LesserNukeParser();
  static final Parser _replyParser = _ReplyParser();
  static final Parser _commentParser = _CommentParser();
  static final Parser _templateParser = _TemplateParser();
  static final Parser _randomBlockParser = _RandomBlockParser();
  static final Parser _albumParser = _AlbumParser();
  static final Parser _tableParser = _TableParser();
  static final Parser _headlineParser = _HeadlineParser();
  static final Parser _emoticonParser = _EmoticonParser();
  static final Parser _contentParser = _ContentParser();
  static final Parser _noImgContentParser = _ContentParser(noImg: true);
  static final Parser _signatureContentParser = _ContentParser(
    isSignature: true,
  );
  static final Parser _fallbackParser = _UnsupportedTagFallbackParser();

  // 真 LRU 缓存（Dart Map 默认为 LinkedHashMap，命中时移到队尾，超限淘汰队首）
  static final _parseCache = <_ParseCacheKey, String>{};
  static const _maxCacheSize = 256;

  @visibleForTesting
  static int get cacheLength => _parseCache.length;

  /// 与官网一致：缓存每层正文前 250 字（去掉引用头），供 Reply to 补原文
  static const quoteSnippetMaxLength = 250;

  static final _partialHtmlTag = RegExp(r'<[^>]+$');
  static final _quoteBlockRegex = RegExp(
    r'\[quote\][\s\S]*?\[/quote\]\x07*',
    caseSensitive: false,
  );
  static final _replyToLineRegex = RegExp(
    r'^\[b\]Reply to \[pid=\d+,\d+,\d+\]Reply\[/pid\] Post by .+?\[/b\][\s\x07]*',
    caseSensitive: false,
  );

  /// 原地解析各段；[head] 为引用 / 贴条头解析器。
  static void _parseSections(
    List<String> sections, {
    required Parser head,
    int? authorId,
    int? tid,
    int? pid,
    bool noImg = false,
    bool isSignature = false,
  }) {
    final codeBlocks = _CodeBlocks();
    for (var i = 0; i < sections.length; i++) {
      sections[i] = head.parse(codeBlocks.extract(sections[i]));
    }
    if (authorId != null && tid != null && pid != null) {
      _DiceParser.parseSections(
        sections,
        DiceContext(authorId: authorId, topicId: tid, postId: pid),
      );
    }
    _CryptParser? cryptParser;
    for (var i = 0; i < sections.length; i++) {
      var section = sections[i];
      if (section.isEmpty) continue;

      var hasBracket = section.contains('[');
      if (!hasBracket && !section.contains('===') && !section.contains('---')) {
        continue;
      }

      void apply(Parser parser) {
        final next = parser.parse(section);
        if (!identical(next, section)) {
          section = next;
          hasBracket = section.contains('[');
        }
      }

      if (hasBracket) {
        apply(
          cryptParser ??= _CryptParser(authorId: authorId, tid: tid, pid: pid),
        );
        if (hasBracket) apply(_templateParser);
        if (hasBracket) apply(_randomBlockParser);
        if (hasBracket) apply(_GameParser(noImg: noImg, authorId: authorId));
        if (hasBracket) apply(_albumParser);
        if (hasBracket) apply(_tableParser);
        if (hasBracket) apply(_headlineParser);
      }

      apply(switch ((noImg, isSignature)) {
        (true, _) => _noImgContentParser,
        (_, true) => _signatureContentParser,
        _ => _contentParser,
      });

      if (hasBracket) apply(_emoticonParser);
      if (hasBracket) apply(_DictionaryParser(codeBlocks));
      if (hasBracket) apply(_fallbackParser);

      sections[i] = section;
    }
    for (var i = 0; i < sections.length; i++) {
      sections[i] = codeBlocks.restore(sections[i]);
    }
  }

  /// 从同页楼层构建 pid → 可引用正文片段（对齐官网 contentQuoteCache）
  static Map<int, String> buildQuoteBodyCache(
    Iterable<({int? pid, String content})> posts,
  ) {
    final map = <int, String>{};
    for (final post in posts) {
      final pid = post.pid;
      if (pid == null || pid == 0) continue;
      final snippet = extractQuoteSnippet(post.content);
      if (snippet.isNotEmpty) {
        map[pid] = snippet;
      }
    }
    return map;
  }

  /// 去掉引用 / Reply to 头后取前 [quoteSnippetMaxLength] 字
  static String extractQuoteSnippet(String content) {
    // 与网页版一致，截取前将 HTML 换行压为一个字符，避免截出半个 <br/>。
    var text = content.replaceAll(_htmlBreak, '\x07');
    // 多层 [quote] 由内到外剥掉
    for (var i = 0; i < 8; i++) {
      final next = text.replaceAll(_quoteBlockRegex, '');
      if (next == text) break;
      text = next;
    }
    text = text.replaceFirst(_replyToLineRegex, '');
    text = text.replaceAll(_LesserNukeParser._tagRegex, '');
    text = text.trim();
    if (text.length > quoteSnippetMaxLength) {
      text = text.substring(0, quoteSnippetMaxLength);
    }
    return text.replaceFirst(_partialHtmlTag, '').replaceAll('\x07', '<br/>');
  }

  static String? _readCache(_ParseCacheKey key) {
    final cached = _parseCache.remove(key);
    if (cached == null) return null;
    _parseCache[key] = cached;
    return cached;
  }

  static void _writeCache(_ParseCacheKey key, String value) {
    _parseCache.remove(key);
    _parseCache[key] = value;
    if (_parseCache.length > _maxCacheSize) {
      _parseCache.remove(_parseCache.keys.first);
    }
  }

  /// [isSignature] 为用户签名：对齐网页版，`.gif` 图片换成点击后加载的按钮。
  static String parse(
    String? content, {
    int? authorId,
    int? tid,
    int? pid,
    Map<int, String>? quoteBodyByPid,
    bool noImg = false,
    bool isSignature = false,
  }) {
    if (content == null || content.isEmpty) return '';

    final (
      :snippet,
      :preprocessedText,
      :quote,
    ) = _ReplyParser.resolveCachedReplyForKey(
      content,
      quoteBodyByPid,
      preprocess: (raw) => _lesserNukeParser.parse(_decodeContent(raw)),
    );
    final cacheKey = (
      isComment: false,
      content: content,
      authorId: authorId,
      tid: authorId != null ? tid : null,
      pid: authorId != null ? pid : null,
      noImg: noImg,
      isSignature: isSignature,
      quotedSnippet: snippet,
    );
    final cached = _readCache(cacheKey);
    if (cached != null) {
      return cached;
    }

    final text =
        preprocessedText ?? _lesserNukeParser.parse(_decodeContent(content));
    final resolvedQuote = preprocessedText != null
        ? quote
        : _ReplyParser.cachedReply(text, quoteBodyByPid);
    // 摘要可能截断在任意 UBB 内。两段分别配对、闭合标签，最后才拼接 HTML。
    final reply = resolvedQuote == null
        ? text
        : text.substring(resolvedQuote.header.match.end);
    final sections = [if (resolvedQuote != null) resolvedQuote.body, reply];
    _parseSections(
      sections,
      head: _replyParser,
      authorId: authorId,
      tid: tid,
      pid: pid,
      noImg: noImg,
      isSignature: isSignature,
    );
    final parseContent = groupNgaFloats(
      _restoreMarks(
        resolvedQuote == null
            ? sections.single
            : _ReplyParser.renderQuote(resolvedQuote.header, sections.first) +
                  sections.last,
      ),
    );

    _writeCache(cacheKey, parseContent);
    return parseContent;
  }

  static String parseComment(
    String? content, {
    int? authorId,
    int? tid,
    int? pid,
  }) {
    if (content == null || content.isEmpty) return '';

    final cacheKey = (
      isComment: true,
      content: content,
      authorId: authorId,
      tid: authorId != null ? tid : null,
      pid: authorId != null ? pid : null,
      noImg: false,
      isSignature: false,
      quotedSnippet: null,
    );
    final cached = _readCache(cacheKey);
    if (cached != null) {
      return cached;
    }

    final text = _lesserNukeParser.parse(_decodeContent(content));
    final sections = [text];
    _parseSections(
      sections,
      head: _commentParser,
      authorId: authorId,
      tid: tid,
      pid: pid,
    );
    final parseContent = groupNgaFloats(_restoreMarks(sections.single));

    _writeCache(cacheKey, parseContent);
    return parseContent;
  }

  // 清理缓存（内存紧张时调用）
  static void clearCache() {
    _parseCache.clear();
  }
}

abstract class Parser {
  String parse(String? content);
}

/// `[code]`：对齐网页版 `codeTag.parse`，先于其他标签取出代码并换成占位符，
/// 全部解析完再放回，代码里的 UBB、`===`、`------` 都按原文显示。
class _CodeBlocks {
  static final _codeRegex = RegExp(
    r'\[code(?:=([^\]]*))?\]([\s\S]*?)\[/code\]',
    caseSensitive: false,
  );

  /// `[code=js]` 的语言名，不像语言名的参数忽略。
  static final _languageRegex = RegExp(r'^[\w+#.\-]{1,20}$');
  static final _edgeBreakRegex = RegExp(r'^\n|\n$');
  static final _placeholderRegex = RegExp(r'\uE000NGA_CODE_(\d{1,6})\uE001');

  final _blocks = <String>[];

  String extract(String text) {
    if (!text.contains('[/')) return text;
    return text.replaceAllMapped(_codeRegex, (m) {
      final language = (m.group(1) ?? '').trim().toLowerCase();
      final attribute = _languageRegex.hasMatch(language)
          ? " data-lang='$language'"
          : '';
      final code = m
          .group(2)!
          .replaceAll(_htmlBreak, '\n')
          // 紧贴标签的换行只是书写习惯，不算代码内容。
          .replaceAll(_edgeBreakRegex, '')
          // 与网页版一致，两个 EM 空格（U+2003）还原成四个普通空格的缩进。
          .replaceAll('\u2003\u2003', '    ');
      _blocks.add('<pre$attribute><code>${_escapeHtmlText(code)}</code></pre>');
      return '\uE000NGA_CODE_${_blocks.length - 1}\uE001';
    });
  }

  String restore(String html) {
    if (_blocks.isEmpty) return html;
    return html.replaceAllMapped(_placeholderRegex, (m) {
      final index = int.parse(m.group(1)!);
      return index < _blocks.length ? _blocks[index] : m.group(0)!;
    });
  }
}

/// `[template=chartqa]` 问答模板：网页版画成图片，每格上面是回答、下面是问题，
/// 每行的格数取总数的平方根。这里改写成表格，交给 [_TableParser]。
class _TemplateParser implements Parser {
  static final _templateRegex = RegExp(
    r'\[template=[^\]]*chartqa[^\]]*\]([\s\S]*?)\[/template\]',
  );
  static final _itemRegex = RegExp(r'\[(question|answer)\]([\s\S]*?)\[/\1\]');

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/template]')) return content;
    // 网页版只处理第一个模板。
    return content.replaceFirstMapped(_templateRegex, (m) {
      final items = <({String question, String answer})>[];
      for (final item in _itemRegex.allMatches(m.group(1)!)) {
        final text = item
            .group(2)!
            .replaceAll(_htmlBreak, '\n')
            .trim()
            .replaceAll('\n', '<br/>');
        if (item.group(1) == 'question') {
          if (text.isNotEmpty) items.add((question: text, answer: ''));
        } else if (items.isNotEmpty) {
          items.last = (question: items.last.question, answer: text);
        }
      }
      if (items.isEmpty) return m.group(0)!;

      final columns = sqrt(items.length).ceil();
      String row(Iterable<String> cells) =>
          '[tr]${cells.map((cell) => '[td]$cell[/td]').join()}[/tr]';
      final rows = [
        for (final group in items.slices(columns)) ...[
          row([
            for (final (:answer, question: _) in group)
              '[b]${answer.isEmpty ? 'N/A' : answer}[/b]',
          ]),
          row([for (final item in group) item.question]),
        ],
      ];
      return '[table]${rows.join()}[/table]';
    });
  }
}

/// `[randomblock]`：随机保留一段，与网页版一样显示在第一段的位置，
/// 标签两侧的换行一并去掉。
class _RandomBlockParser implements Parser {
  static final _randomBlockRegex = RegExp(
    r'((?:<br\s*/?>\s*){0,2})\[randomblock\]([\s\S]*?)\[/randomblock\]'
    r'((?:\s*<br\s*/?>){0,2})',
    caseSensitive: false,
  );
  static final _firstBreakRegex = RegExp(r'^<br\s*/?>', caseSensitive: false);
  static final _lastBreakRegex = RegExp(r'<br\s*/?>$', caseSensitive: false);

  /// 列表项、表格行列外面不能套 `<div>`。
  static final _itemTagRegex = RegExp(
    r'\[(?:\*\]|/?t[rd])',
    caseSensitive: false,
  );
  static final _random = Random();

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/')) return content;

    final matches = _randomBlockRegex.allMatches(content).toList();
    if (matches.isEmpty) return content;

    // 首尾换行在这里去掉，写进正则会让未闭合的标签触发灾难性回溯。
    final body = matches[_random.nextInt(matches.length)]
        .group(2)!
        .trim()
        .replaceFirst(_firstBreakRegex, '')
        .replaceFirst(_lastBreakRegex, '');
    final hasItems = _itemTagRegex.hasMatch(body);
    return content.replaceAllMapped(_randomBlockRegex, (m) {
      if (m.start != matches.first.start) return '';
      return hasItems ? '${m.group(1)}$body${m.group(3)}' : '<div>$body</div>';
    });
  }
}

/// `[lessernuke]` / `[lessernuke1]`…`[lessernuke9]`：被处罚的发言，网页版只认
/// 正文开头的开标签和结尾的闭标签，整段内容折叠成「点击查看」。这里复用
/// `collapse` 渲染；不在首尾的标签直接去掉，不露出原文。
class _LesserNukeParser implements Parser {
  static final _openRegex = RegExp(
    r'^(?:\s|<br\s*/?>)*\[lessernuke(\d)?\]',
    caseSensitive: false,
  );
  static final _closeRegex = RegExp(
    r'\[/lessernuke\d?\](?:\s|<br\s*/?>)*$',
    caseSensitive: false,
  );
  static final _tagRegex = RegExp(r'\[/?lessernuke\d?\]', caseSensitive: false);

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[')) return content;
    if (!_tagRegex.hasMatch(content)) return content;

    final open = _openRegex.firstMatch(content);
    if (open == null) return content.replaceAll(_tagRegex, '');
    final body = content
        .substring(open.end)
        .replaceFirst(_closeRegex, '')
        .replaceAll(_tagRegex, '');
    final title = switch (open.group(1)) {
      '2' => '用户在主题中被处罚',
      '3' => '被锁定账号发布的内容无法查看',
      _ => '用户因此帖中的发言被处罚',
    };
    return "<collapse title='$title'>$body</collapse>";
  }
}

/// `[crypt]密文[/crypt]`：网页版输入密码后用 RC4 解密（见 [NgaCrypt]）。
/// 这里输出 `<nga_crypt data='…'>`，由渲染层提供密码输入框；密文按十六进制
/// 存放，避免后续 Parser（如 `===`、`------`）误改。
///
/// 明文要按所在楼层的参数重新解析（`[dice]` 掷骰），所以把楼层参数一并写进
/// 属性（`author` / `tid` / `pid`），渲染层原样传回 [NgaContentParser.parse]。
/// 这些参数都已在解析缓存的 key 里。
class _CryptParser implements Parser {
  _CryptParser({this.authorId, this.tid, this.pid});

  final int? authorId;
  final int? tid;
  final int? pid;

  static final _cryptRegex = RegExp(
    r'\[crypt\]([\s\S]*?)\[/crypt\]',
    caseSensitive: false,
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/')) return content;
    return content.replaceAllMapped(_cryptRegex, (m) {
      final cipher = (m.group(1) ?? '').trim();
      if (!NgaCrypt.isValidCipher(cipher)) return '<nga_crypt></nga_crypt>';
      final buffer = StringBuffer(
        "<nga_crypt data='${NgaCrypt.toHex(cipher)}'",
      );
      void writeAttr(String key, int? value) {
        if (value != null) buffer.write(" $key='$value'");
      }

      writeAttr('author', authorId);
      writeAttr('tid', tid);
      writeAttr('pid', pid);
      buffer.write('></nga_crypt>');
      return buffer.toString();
    });
  }
}

/// 与游戏相关的标签，规则取自网页版 `js_bbscode_smiles.js`：
///
/// - `[customachieve]`：自定义成就框，标题和说明缺一个时按原文显示。
/// - `[item=1234]名称[/item]`、`[wow,item,cn[名称]]` 等：数据库链接
///   （`commonui.dbLinkGen`），地址里有编号时指向条目，否则指向搜索页。
/// - `[cnarmory 服务器 角色]` 等，以及 `#armory` 结尾的暗黑 3 人物页 `[url]`：
///   角色卡片，每段最多 5 张，多出的只显示名称。
/// - `[skzy-armory-密钥]`：深空之眼玩家卡片，与上面共用 5 张的上限。数据由楼层
///   作者的用户编号决定，不知道作者或超出上限时按原文显示。
/// - `[hsdeck]` / `[lordeck]`：卡组的牌表，牌太多时按原文显示。
///
/// [noImg] 时不显示图片，也不为角色卡片请求数据：角色只显示名称，牌表只有文字。
class _GameParser implements Parser {
  const _GameParser({this.noImg = false, this.authorId});

  final bool noImg;
  final int? authorId;

  static const _maxArmories = 5;

  /// 每段正文的所有卡组合计最多显示多少种牌，避免一次创建过多的行。
  static const _maxTotalDeckCards = 600;

  static final _achieveTagRegex = RegExp(
    r'\[(/?)(customachieve)\]',
    caseSensitive: false,
  );
  static final _achieveTitleRegex = RegExp(
    r'\[title\]([\s\S]{1,40}?)\[/title\]',
    caseSensitive: false,
  );
  static final _achieveTextRegex = RegExp(
    r'\[txt\]([\s\S]{1,100}?)\[/txt\]',
    caseSensitive: false,
  );
  static final _achieveIconRegex = RegExp(
    r'\[img\](https?://[^\s<>\[\]]+?\.[a-z]{1,4})\[/img\]',
    caseSensitive: false,
  );

  static final _pairedLinkRegex = RegExp(
    r'\[(item|spell|quest|npc|achieve)(?:=([^\]<>]{1,20}))?\]'
    r'([^\r\n]{1,100}?)\[/\1\]',
    caseSensitive: false,
  );
  static final _nestedLinkRegex = RegExp(
    r'\[(?:wowdb|(item|spell|quest|npc|achieve)(?:=([^\[\]<>]{1,20}))?'
    r'|(wow|lol|hscard|d3db|crdb)(?:,([a-z0-9,]+))?)'
    r'\[([^\[\]<>]{2,100})\]\]',
    caseSensitive: false,
  );
  static final _linkImageRegex = RegExp(
    r'\[img\][\s\S]+?\[/img\]',
    caseSensitive: false,
  );
  static final _digitsRegex = RegExp(r'^\d+$');
  static const _linkTypes = {
    'achievement', 'item', 'spell', 'quest', 'npc', 'gem', 'hscard', //
    'rune', 'skin', 'building', 'hero',
  };
  static const _linkTypeAliases = {
    'achieve': 'achievement',
    'petspell': 'battlepetability',
  };
  static const _linkLanguages = {'cn', 'tw', 'en', 'us'};

  static final _deckTagRegex = RegExp(
    r'\[(/?)(hsdeck|lordeck)\]',
    caseSensitive: false,
  );
  static final _lorDeckCodeRegex = RegExp(
    r'^(?:\s|<br\s*/?>)*([a-z2-7=\-]{1,500})(?:\s|<br\s*/?>)*$',
    caseSensitive: false,
  );

  // 不匹配前面的空白：正则从每个空格开始各试一次，空白很长时非常慢。标签前的
  // 换行由 [_trimBeforeCard] 去掉。参数里不能有 [_CodeBlocks] 的占位符（`\uE000`、
  // `\uE001`）：它们最后还原成代码块，会撑坏属性。
  static final _armoryRegex = RegExp(
    r'\[(?:'
    r'(us|cn|tw|eu)(armory) ([^\[\]<>\uE000\uE001]{1,50}?) ([^\s\[\]<>\uE000\uE001]{1,50})'
    r'|(us|cn|tw|eu)(d3armory) ([^\[\]<>\uE000\uE001]{1,50}?)'
    r'|(us|cn|kr|eu|xb|ps)(owarmory) ([^\[\]<>\uE000\uE001]{1,50}?)'
    r'|(cn)(wotarmory) ([^\[\]<>\uE000\uE001]{1,100}?)'
    r'|(cn)?(jnarmory) ([^\[\]<>\uE000\uE001]{1,100}?)'
    r')\s*\]'
    // 暗黑 3 人物页，网页版只认 http 地址。
    r'|\[url\]http://(?:'
    r'www\.diablo3\.com\.(cn)/profile/([^\-/\s\[\]<>\uE000\uE001]+-\d+)/(\d+)'
    r'|(tw|eu|us|cn)\.battle\.net/d3/[^/\s\[\]<>\uE000\uE001]+'
    r'/profile/([^\-/\s\[\]<>\uE000\uE001]+-\d+)/hero/(\d+)'
    r')#armory\[/url\]'
    r'|\[skzy-?armory-?([a-z0-9]{1,32})\]',
    caseSensitive: false,
  );
  static final _trailingBreakRegex = RegExp(
    r'<br\s*/?>$',
    caseSensitive: false,
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    var result = content;
    if (result.contains('[/')) {
      result = _replacePaired(
        result,
        _achieveTagRegex,
        (_, body) => _achieve(body),
      );
      result = result.replaceAllMapped(
        _pairedLinkRegex,
        (m) => _databaseLink(
          source: m.group(0)!,
          database: 'wow',
          arguments: [m.group(1)!, ...?m.group(2)?.split(',')],
          name: m.group(3)!,
        ),
      );
      var remaining = _maxTotalDeckCards;
      result = _replacePaired(result, _deckTagRegex, (tag, body) {
        final limit = min(remaining, HsDeckCard.maxCards);
        final (html, count) = tag == 'hsdeck'
            ? _hsDeck(body, limit)
            : _lorDeck(body, limit);
        remaining -= count;
        return html;
      });
    }
    if (result.contains(']]')) {
      result = result.replaceAllMapped(_nestedLinkRegex, (m) {
        return _databaseLink(
          source: m.group(0)!,
          database: m.group(3)?.toLowerCase() ?? 'wow',
          arguments: [?m.group(1), ...?(m.group(2) ?? m.group(4))?.split(',')],
          name: m.group(5)!,
        );
      });
    }
    if (result.toLowerCase().contains('armory')) {
      result = _replaceArmories(result);
    }
    return result;
  }

  /// 把成对的标签换成 [replace] 的结果，返回 null 时保留原文。
  ///
  /// [tagRegex] 匹配开始和结束标签，两组捕获是 `/` 和标签名。只扫描一遍，结束标签
  /// 与离它最近的开始标签配对；用 `开始([\s\S]+?)结束` 这样的正则时，每个没有闭合
  /// 的开始标签都会扫到正文末尾。
  static String _replacePaired(
    String content,
    RegExp tagRegex,
    String? Function(String tag, String body) replace,
  ) {
    final buffer = StringBuffer();
    var copied = 0;
    Match? open;
    for (final m in tagRegex.allMatches(content)) {
      if (m.group(1)!.isEmpty) {
        open = m;
        continue;
      }
      final tag = m.group(2)!.toLowerCase();
      if (open == null || open.group(2)!.toLowerCase() != tag) continue;
      final html = replace(tag, content.substring(open.end, m.start));
      if (html != null) {
        buffer
          ..write(content.substring(copied, open.start))
          ..write(html);
        copied = m.end;
      }
      open = null;
    }
    if (copied == 0) return content;
    buffer.write(content.substring(copied));
    return buffer.toString();
  }

  String? _achieve(String body) {
    final title = _achieveTitleRegex.firstMatch(body)?.group(1);
    final text = _achieveTextRegex.firstMatch(body)?.group(1);
    if (title == null || text == null) return null;
    final icon = noImg ? null : _achieveIconRegex.firstMatch(body)?.group(1);
    final attribute = icon == null
        ? ''
        : " icon='${_escapeHtmlAttribute(_ContentParser._normalizeAttachmentUrl(icon))}'";
    return "<nga_achieve$attribute><div class='title'>$title</div>"
        '<div>$text</div></nga_achieve>';
  }

  String get _noImgAttribute => noImg ? ' noimg' : '';

  /// 返回牌表和牌的种数，超过 [limit] 种时返回 null 和 0。
  ///
  /// 网页版按 `<br>` 分行，但新版解析核心已把换行换成别的字符，现在只显示第一张
  /// 牌；这里显示整套卡组。没有一张牌时与网页版一样只去掉标签。
  (String?, int) _hsDeck(String body, int limit) {
    final cards = HsDeckCard.parseAll(body).take(limit + 1).toList();
    if (cards.isEmpty) return (body, 0);
    if (cards.length > limit) return (null, 0);
    final attribute = _escapeHtmlAttribute(HsDeckCard.encode(cards));
    return (
      "<nga_hs_deck$_noImgAttribute cards='$attribute'></nga_hs_deck>",
      cards.length,
    );
  }

  /// 代码有误或有不认识的牌时，网页版什么都不显示，这里保留标签原文。
  (String?, int) _lorDeck(String body, int limit) {
    final code = _lorDeckCodeRegex.firstMatch(body)?.group(1);
    final cards = code == null ? null : LorDeck.decode(code);
    if (cards == null || cards.length > limit) return (null, 0);
    return (
      "<nga_lor_deck$_noImgAttribute code='$code'></nga_lor_deck>",
      cards.length,
    );
  }

  String _replaceArmories(String content) {
    final buffer = StringBuffer();
    var copied = 0;
    var count = 0;
    for (final m in _armoryRegex.allMatches(content)) {
      final skzyKey = m.group(23);
      final String html;
      if (skzyKey != null) {
        final userId = authorId ?? 0;
        if (noImg || userId <= 0 || ++count > _maxArmories) continue;
        html = _armoryHtml(
          game: 'skzy',
          region: '',
          realm: skzyKey,
          name: '$userId',
          collapsed: false,
        );
      } else {
        html = _armoryCard(m, collapsed: noImg || ++count > _maxArmories);
      }
      buffer
        ..write(
          content.substring(copied, _trimBeforeCard(content, copied, m.start)),
        )
        ..write(html);
      copied = m.end;
    }
    if (copied == 0) return content;
    buffer.write(content.substring(copied));
    return buffer.toString();
  }

  /// 去掉 [end] 前面的空白和至多一个换行，不越过 [start]，返回新的结束位置。
  static int _trimBeforeCard(String content, int start, int end) {
    final trimmed = content.substring(start, end).trimRight();
    final lineBreak = _trailingBreakRegex.firstMatch(trimmed);
    return start + (lineBreak?.start ?? trimmed.length);
  }

  /// 网页版 `commonui.dbLinkGen.linkGen`；拼不出地址时返回 [source]。
  static String _databaseLink({
    required String source,
    required String database,
    required List<String> arguments,
    required String name,
  }) {
    var type = '';
    var language = 'cn';
    var id = 0;
    for (final raw in arguments) {
      final argument = raw.trim().toLowerCase();
      final linkType =
          _linkTypeAliases[argument] ??
          (_linkTypes.contains(argument) ? argument : null);
      if (linkType != null) {
        type = linkType;
      } else if (_linkLanguages.contains(argument)) {
        language = argument;
      } else if (_digitsRegex.hasMatch(argument)) {
        id = int.tryParse(argument) ?? 0;
      }
    }
    final label = name.trim();
    if (_digitsRegex.hasMatch(label)) id = int.tryParse(label) ?? 0;
    final isImage = _linkImageRegex.hasMatch(label);
    final key = id > 0 || isImage ? '' : Uri.encodeComponent(_unmark(label));
    final hasEntry = id > 0 && type.isNotEmpty;

    const base = 'http://db.178.com';
    final url = switch (database) {
      'wow' when hasEntry => '$base/wow/$language/$type/$id.html',
      'hscard' when id > 0 => '$base/wow/$language/hscard/$id.html',
      'wow' || 'hscard' when key.isNotEmpty =>
        '$base/wow/$language/search.html?name=$key',
      'lol' when hasEntry => '$base/lol/$type-$id',
      'lol' when key.isNotEmpty =>
        '$base/lol/search/s/na:$key&item:on&rune:on&spell:on&hero:on&skin:on',
      'd3db' when hasEntry => '$base/d3/$language/$type-$id',
      'd3db' when key.isNotEmpty =>
        '$base/d3/$language/search/s/na:$key&item:on&spell:on&rune:on',
      'crdb' when key.isNotEmpty => 'http://cr.ptbus.com/db/',
      _ => null,
    };
    if (url == null) return source;
    return "<b>&#91;<a href='${_escapeHtmlAttribute(url)}'>$label</a>&#93;</b>";
  }

  static String _armoryCard(Match m, {required bool collapsed}) {
    for (final start in const [17, 20]) {
      if (m.group(start) case final region?) {
        return _armoryHtml(
          game: 'd3',
          region: region.toLowerCase(),
          realm: _decodeBattleTag(m.group(start + 1)!),
          name: m.group(start + 2)!,
          collapsed: collapsed,
        );
      }
    }
    // 每种游戏的标签在正则里占一组连续的捕获：地区、标签名、参数。
    final start = const [
      1,
      5,
      8,
      11,
      14,
    ].firstWhere((index) => m.group(index + 1) != null);
    final region = (m.group(start) ?? 'cn').toLowerCase();
    final game = switch (m.group(start + 1)!.toLowerCase()) {
      'armory' => 'wow',
      final tag => tag.replaceFirst('armory', ''),
    };
    final String realm;
    final String name;
    if (game == 'wow') {
      realm = m.group(3)!.trim();
      name = m.group(4)!;
    } else {
      final argument = m.group(start + 2)!.trim();
      final space = argument.indexOf(' ');
      // 守望先锋只有战网昵称，其余是「服务器 / 战网昵称 + 角色」；暗黑 3 可以
      // 不写角色。
      if (game != 'ow' && space > 0) {
        realm = argument.substring(0, space);
        name = argument.substring(space + 1).trim();
      } else {
        (realm, name) = game == 'd3' ? (argument, '') : ('', argument);
      }
    }
    return _armoryHtml(
      game: game,
      region: region,
      realm: realm,
      name: name,
      collapsed: collapsed,
    );
  }

  /// 地址里的战网昵称一般经过 URL 编码，编码不合法时按原文显示。
  static String _decodeBattleTag(String text) {
    try {
      return Uri.decodeComponent(text);
    } on ArgumentError {
      return text;
    } on FormatException {
      return text;
    }
  }

  static String _armoryHtml({
    required String game,
    required String region,
    required String realm,
    required String name,
    required bool collapsed,
  }) {
    if (collapsed) {
      final label = [realm, name].where((text) => text.isNotEmpty).join(' ');
      return ' <b>&#91;${_escapeUbbText(label)}&#93;</b>';
    }
    return "<nga_armory game='$game' region='$region'"
        " realm='${_escapeHtmlAttribute(realm)}'"
        " name='${_escapeHtmlAttribute(name)}'></nga_armory>";
  }
}

/// `[headline]…[/headline]`：帖子头条，内容一般是 `[img]` 加 `[url]` /
/// `[tid]` / `[hltxt]` 标题。网页版把所有头条合并到第一处：带图片的轮流显示，
/// 标题叠在图上；没有图片的逐条列出。这里输出同样的结构，里面的 UBB 交给后续
/// Parser。
class _HeadlineParser implements Parser {
  static final _headlineRegex = RegExp(
    r'(?:\s|<br\s*/?>)*\[headline\]([\s\S]*?)\[/headline\](?:\s|<br\s*/?>)*',
    caseSensitive: false,
  );
  static final _hltxtTagRegex = RegExp(r'\[/?hltxt\]', caseSensitive: false);
  static final _collapseRegex = RegExp(
    r'\[collapse(?:=[^\]]*)?\][\s\S]*?\[/collapse\]',
    caseSensitive: false,
  );
  static final _imageRegex = RegExp(
    r'\[img\][^<>\r\n]+?\[/img\]',
    caseSensitive: false,
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/')) return content;
    final matches = _headlineRegex.allMatches(content).toList();
    if (matches.isEmpty) return content;

    final slides = StringBuffer();
    final items = StringBuffer();
    for (final match in matches) {
      final item = (match.group(1) ?? '').replaceAll(_hltxtTagRegex, '');
      // 折叠内容里的图片不进轮播。
      final image = _imageRegex
          .firstMatch(item.replaceAll(_collapseRegex, ''))
          ?.group(0);
      final text = (image == null ? item : item.replaceFirst(image, ''))
          .replaceFirst(_leadingBreaksRegex, '')
          .trim();
      if (image != null) {
        slides.write(
          '<nga_headline_slide>$image<div>$text</div></nga_headline_slide>',
        );
      } else if (text.isNotEmpty) {
        items.write('<nga_headline_item>$text</nga_headline_item>');
      }
    }
    final block = slides.isEmpty && items.isEmpty
        ? ''
        : '<nga_headline>'
              '${slides.isEmpty ? '' : '<nga_headline_slides>$slides</nga_headline_slides>'}'
              '$items</nga_headline>';

    final result = StringBuffer();
    var cursor = 0;
    for (var index = 0; index < matches.length; index++) {
      final match = matches[index];
      result.write(content.substring(cursor, match.start));
      if (index == 0) result.write(block);
      cursor = match.end;
    }
    result.write(content.substring(cursor));
    return result.toString();
  }
}

/// `[album=标题]`：图片可以用 `[img]` / `[url]` 包裹，也可以像网页版说明那样
/// 每行直接写一个 `http(s)://` 或 `./` 地址。
class _AlbumParser implements Parser {
  static final _albumRegex = RegExp(
    r'\[album(?:=([^\]]{0,50}))?\]([\s\S]*?)\[/album\]',
    caseSensitive: false,
  );
  static final _urlRegex = RegExp(
    r'\[url\]([\s\S]*?)\[/url\]',
    caseSensitive: false,
  );
  static final _imageTagRegex = RegExp(
    r'\[(?:img-?\d{0,3}|url)\]',
    caseSensitive: false,
  );
  static final _plainUrlRegex = RegExp(
    r'(?<![\w\-+=.$;/?:@&#%])(?:https?://|\./)[\w\-+=.$;/?:@&#%]+',
    caseSensitive: false,
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/')) return content;
    return content.replaceAllMapped(_albumRegex, (match) {
      final title = (match.group(1) ?? '').trim();
      final safeTitle = title.isEmpty ? '相册' : title;
      final body = _wrapImages(match.group(2) ?? '');
      return "<album title='${_escapeHtmlAttribute(safeTitle)}'>$body</album>";
    });
  }

  static String _wrapImages(String body) {
    String wrap(String url) => '[img]$url[/img]<br/>';
    if (_imageTagRegex.hasMatch(body)) {
      return body.replaceAllMapped(_urlRegex, (m) => wrap(m.group(1)!));
    }
    final images = _plainUrlRegex
        .allMatches(body)
        .map((m) => wrap(m.group(0)!));
    return images.isEmpty ? body : images.join();
  }
}

/// 表格：对齐网页版 `parseTable`。
///
/// - 标签可带选项：`[table noborder]`、`[tr th]`（表头行）、
///   `[td20]` / `[td width50]`（列宽）、`[td colspan2 rowspan=3]`（`=` 可省略）、
///   `[td top]`（顶端对齐）。
/// - 按栈配对：`[td]` 前缺 `[tr]` 时补开一行，`[/tr]`、`[/table]` 会先关掉未闭合的
///   单元格 / 行；没有对应开标签的闭标签丢弃，表格外的 `[tr]`、`[td]` 原样保留，
///   保证输出的 HTML 始终配对。
/// - 嵌套超过 [_maxDepth] 层的表格展开成文字：每行另起一行，单元格以空格隔开。
class _TableParser implements Parser {
  /// 渲染时每个单元格要按不同宽度排版两次，耗时随嵌套层数翻倍，不限制的话
  /// 一百多字的帖子就能卡死页面。网页版不限制层数。
  static const _maxDepth = 5;

  /// 展开的表格里行、单元格的边界，解析完再连同两侧换行合并成一个分隔。
  static const _flatRowMark = '\uE005';
  static const _flatCellMark = '\uE006';
  static final _flatMarksRegex = RegExp(
    '(?:<br/>)?[$_flatRowMark$_flatCellMark]'
    '(?:<br/>|[$_flatRowMark$_flatCellMark])*',
  );

  /// 选项须以空白、`=` 或数字开头，避免把 `[trick]` 之类当成 `[tr]`。
  static final _tokenRegex = RegExp(
    r'\[(/?)(table|tr|td)((?:[\s=\d][^\]\[]*)?)\]',
    caseSensitive: false,
  );
  static final _leadingWidthRegex = RegExp(r'^\s*(\d{1,3})(?!\d)');
  static final _namedWidthRegex = RegExp(
    r'(?:^|\s)width\s*=?\s*(\d{1,3})(?!\d)',
    caseSensitive: false,
  );
  static final _tableWidthRegex = RegExp(
    r'(?:^|\s)width\s*=?\s*(auto|\d{1,3})(em)?',
    caseSensitive: false,
  );
  static final _tdSpanAttrRegex = RegExp(
    r'(rowspan|colspan)\s*=?\s*(\d{1,2})',
    caseSensitive: false,
  );
  static final _optionWordRegex = RegExp(r'[a-zA-Z]+');
  static final _tagBrRegex = RegExp(
    r'<(/?(?:table|tbody|tr|td)(?:\s[^>]*)?)><br/>',
  );

  /// 单元格末尾和表格前面的一个换行不占行。
  static final _innerBrRegex = RegExp(r' ?<br/>(?=</td>|<div><table[\s>])');

  /// 行、单元格之间的换行网页版全部去掉，留着会被挤到表格外面变成空行。
  static final _structureBrRegex = RegExp(
    r'(?:\s*<br/>)+\s*(?=<(?:tr|td|/tr|/tbody)[\s>])',
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[')) return content;
    if (!_tokenRegex.hasMatch(content)) return content;

    final output = StringBuffer();
    final stack = <_TableState>[];
    var cursor = 0;

    void closeCell(_TableState table) {
      if (!table.cellOpen) return;
      output.write('</td>');
      table.cellOpen = false;
    }

    void closeRow(_TableState table) {
      closeCell(table);
      if (!table.rowOpen) return;
      output.write('</tr>');
      table.rowOpen = false;
    }

    void closeTable() {
      if (stack.length > _maxDepth) {
        stack.removeLast();
        output.write(_flatRowMark);
        return;
      }
      closeRow(stack.removeLast());
      output.write('</tbody></table></div>');
    }

    for (final match in _tokenRegex.allMatches(content)) {
      output.write(content.substring(cursor, match.start));
      cursor = match.end;

      final isClose = match.group(1)!.isNotEmpty;
      final tag = match.group(2)!.toLowerCase();
      final options = match.group(3) ?? '';
      if (tag != 'table' && stack.isEmpty) {
        output.write(match.group(0));
        continue;
      }
      if (tag != 'table' && stack.length > _maxDepth) {
        // 行首多出的单元格标记会并入相邻的行标记。
        if (tag == 'tr') {
          output.write(_flatRowMark);
        } else if (!isClose) {
          output.write(_flatCellMark);
        }
        continue;
      }

      switch ((tag, isClose)) {
        case ('table', false):
          stack.add(_TableState());
          if (stack.length > _maxDepth) {
            output.write(_flatRowMark);
            continue;
          }
          final noBorder = _hasOption(options, 'noborder');
          output.write(
            "<div><table${noBorder ? " class='noborder'" : ''}"
            '${_tableWidthAttribute(options)}><tbody>',
          );
        case ('table', true):
          if (stack.isNotEmpty) closeTable();
        case ('tr', false):
          final table = stack.last;
          closeRow(table);
          output.write(_hasOption(options, 'th') ? "<tr class='th'>" : '<tr>');
          table.rowOpen = true;
        case ('tr', true):
          closeRow(stack.last);
        case ('td', false):
          final table = stack.last;
          closeCell(table);
          if (!table.rowOpen) {
            output.write('<tr>');
            table.rowOpen = true;
          }
          output.write(_buildCellTag(options));
          table.cellOpen = true;
        case ('td', true):
          closeCell(stack.last);
      }
    }
    output.write(content.substring(cursor));
    while (stack.isNotEmpty) {
      closeTable();
    }

    return output
        .toString()
        .replaceAllMapped(
          _flatMarksRegex,
          (match) => match.group(0)!.contains(_flatRowMark) ? '<br/>' : ' ',
        )
        .replaceAllMapped(_tagBrRegex, (match) => '<${match.group(1)}>')
        .replaceAll(_structureBrRegex, '')
        .replaceAll(_innerBrRegex, '');
  }

  static bool _hasOption(String options, String name) => _optionWordRegex
      .allMatches(options)
      .any((m) => m.group(0)!.toLowerCase() == name);

  /// 表格默认占满一行；指定了比例时输出 `data-width='60'`，`auto`、`20em` 或
  /// 超过 100 的数字输出 `data-width='auto'`，按内容收缩。
  static String _tableWidthAttribute(String options) {
    final leading = _leadingWidthRegex.firstMatch(options);
    final named = _tableWidthRegex.firstMatch(options);
    final value = leading?.group(1) ?? named?.group(1);
    final percent = int.tryParse(value ?? '');
    if (named?.group(2) != null || named?.group(1)?.toLowerCase() == 'auto') {
      return " data-width='auto'";
    }
    if (percent == null || percent == 0 || percent == 100) return '';
    return " data-width='${percent > 100 ? 'auto' : value}'";
  }

  static String _buildCellTag(String options) {
    final raw = options.trim();
    if (raw.isEmpty) return '<td>';

    final widthMatch =
        _leadingWidthRegex.firstMatch(raw) ?? _namedWidthRegex.firstMatch(raw);
    final widthPercent = int.tryParse(widthMatch?.group(1) ?? '');

    final attrs = <String, String>{};
    for (final spanMatch in _tdSpanAttrRegex.allMatches(raw)) {
      final value = int.tryParse(spanMatch.group(2)!);
      if (value != null && value > 0) {
        attrs[spanMatch.group(1)!.toLowerCase()] = '$value';
      }
    }

    final buffer = StringBuffer('<td');
    final style = [
      if (widthPercent != null && widthPercent > 0)
        'width:${widthPercent.clamp(1, 100)}%;',
      if (_hasOption(options, 'top')) 'vertical-align:top;',
    ].join();
    if (style.isNotEmpty) buffer.write(" style='$style'");
    if (attrs.containsKey('rowspan')) {
      buffer.write(" rowspan='${attrs['rowspan']}'");
    }
    if (attrs.containsKey('colspan')) {
      buffer.write(" colspan='${attrs['colspan']}'");
    }
    buffer.write('>');
    return buffer.toString();
  }
}

class _TableState {
  bool rowOpen = false;
  bool cellOpen = false;
}

class _ReplyParser implements Parser {
  /// 单遍栈式扫描 `[quote]` / `[/quote]`，避免负向前瞻在长帖中的回溯开销。
  static final _quoteTokenRegex = RegExp(r'\[quote\]|\[/quote\]');

  // 引用头：匹配「引用」类（带原文 body，通常包在 [quote] 内）
  static final _topicRegex = RegExp(
    r'\[tid=(\d+)?\]Topic\[/tid\] \[b\]Post by \[uid=(\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\):\[/b\]',
  );
  static final _replyRegex = RegExp(
    r'\[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] \[b\]Post by \[uid=(\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\):\[/b\]',
  );
  static final _anonyRegex = RegExp(
    r'\[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] \[b\]Post by \[uid\]#anony_([0-9a-zA-Z]*)\[/uid\]\[color=gray\]\((\d+)?楼\)\[/color\] \(([\s\S]*?)\):\[/b\]',
  );
  // 引用头：「回复」类（通常无原文，仅指向原帖）
  static final _replyTopicRegex = RegExp(
    r'\[b\]Reply to \[tid=(\d+)?\]Topic\[/tid\] Post by \[uid=(\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\)\[/b\]',
  );
  static final _replyPostRegex = RegExp(
    r'\[b\]Reply to \[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] Post by \[uid=(\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\)\[/b\]',
  );
  static final _anonyReplyTopicRegex = RegExp(
    r'\[b\]Reply to \[tid=(\d+)?\]Topic\[/tid\] Post by \[uid\]#anony_([0-9a-zA-Z]*)\[/uid\]\[color=gray\]\((\d+)?楼\)\[/color\] \(([\s\S]*?)\)\[/b\]',
  );
  static final _anonyReplyPostRegex = RegExp(
    r'\[b\]Reply to \[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] Post by \[uid\]#anony_([0-9a-zA-Z]*)\[/uid\]\[color=gray\]\((\d+)?楼\)\[/color\] \(([\s\S]*?)\)\[/b\]',
  );

  static const _cachedReplyPrefix = '[b]Reply to [pid=';

  static int? _parseLeadingDigits(String text, int start) {
    var end = start;
    while (end < text.length) {
      final code = text.codeUnitAt(end);
      if (code < 0x30 || code > 0x39) break;
      end++;
    }
    if (end == start) return null;
    return int.tryParse(text.substring(start, end));
  }

  /// 判断原文是否可能在 `_decodeContent + _LesserNukeParser` 后以 `[_cachedReplyPrefix]` 开头：
  /// 仅放行首字符为 `&`（实体转义 `[`）或 `[b]` / `[&` / `[/lessernuke` 等极少数前缀，
  /// 避免含普通 HTML 实体（如 `&amp;`、`&quot;`）的正文在命中缓存前触发整串解码。
  static bool _mightStartWithCachedReply(String content) {
    if (content.startsWith('&') || content.startsWith('[&')) return true;
    if (content.startsWith('[b]')) {
      return content.startsWith('[b]R') ||
          content.startsWith('[b]&') ||
          content.startsWith('[b][');
    }
    if (content.startsWith('[b&')) return true;
    return content.length >= 12 &&
        content.startsWith('[/') &&
        content.substring(2, 12).toLowerCase() == 'lessernuke';
  }

  /// 供 [NgaContentParser.parse] 在查缓存前按 O(1) 提取本楼层实际引用的单条原文片段，
  /// 慢路径同时返回已解析的 [quote] 与 [preprocessedText] 供缓存未命中时直接复用。
  static ({
    String? snippet,
    String? preprocessedText,
    ({_QuoteHeader header, String body})? quote,
  })
  resolveCachedReplyForKey(
    String content,
    Map<int, String>? cache, {
    required String Function(String raw) preprocess,
  }) {
    if (cache == null || cache.isEmpty) {
      return (snippet: null, preprocessedText: null, quote: null);
    }
    if (content.startsWith(_cachedReplyPrefix)) {
      final quotedPid = _parseLeadingDigits(content, _cachedReplyPrefix.length);
      final snippet = quotedPid == null ? null : cache[quotedPid];
      return (
        snippet: (snippet != null && snippet.isNotEmpty) ? snippet : null,
        preprocessedText: null,
        quote: null,
      );
    }
    if (!_mightStartWithCachedReply(content)) {
      return (snippet: null, preprocessedText: null, quote: null);
    }
    final text = preprocess(content);
    final quote = cachedReply(text, cache);
    return (snippet: quote?.body, preprocessedText: text, quote: quote);
  }

  /// 仅在楼层开头补原文。正文、显式引用及摘要中的回复头不再查缓存。
  static ({_QuoteHeader header, String body})? cachedReply(
    String text,
    Map<int, String>? cache,
  ) {
    if (cache == null ||
        cache.isEmpty ||
        !text.startsWith(_cachedReplyPrefix)) {
      return null;
    }
    final header = _matchHeaderAtStart(text);
    if (header == null) return null;
    final pid = int.tryParse(header.pid ?? '');
    if (pid == null) return null;
    final body = cache[pid];
    if (body == null || body.isEmpty) return null;
    return (
      header: header,
      body: _decodeContent(body).replaceFirst(_leadingBreaksRegex, ''),
    );
  }

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[')) return content;

    // 1) 单遍栈式由内到外处理 [quote] 块：带头的引用把原文 body 收进 <nga_quote>
    final result = _rewriteQuoteBlocks(content);

    // 2) 剩余独立引用头（Reply to / 无 [quote] 包裹）→ 仅标题条
    return _replaceStandaloneHeaders(result);
  }

  static String _rewriteQuoteBlocks(String content) {
    if (!content.contains('[quote]') || !content.contains('[/quote]')) {
      return content;
    }
    final iter = _quoteTokenRegex.allMatches(content).iterator;
    if (!iter.moveNext()) return content;

    final frames = <StringBuffer>[StringBuffer()];
    var cursor = 0;

    do {
      final match = iter.current;
      frames.last.write(content.substring(cursor, match.start));
      cursor = match.end;

      if (content.startsWith('[/', match.start)) {
        if (frames.length == 1) {
          frames.last.write('[/quote]');
        } else {
          final inner = frames.removeLast().toString();
          final converted = _convertQuoteBlock(inner);
          if (converted != null) {
            frames.last.write(converted);
          } else {
            // 未识别出引用头 → 保留 [quote] 交给 ContentParser 转 blockquote
            frames.last
              ..write('[quote]')
              ..write(inner)
              ..write('[/quote]');
          }
        }
      } else {
        frames.add(StringBuffer());
      }
    } while (iter.moveNext());

    frames.last.write(content.substring(cursor));
    while (frames.length > 1) {
      final unclosed = frames.removeLast().toString();
      frames.last
        ..write('[quote]')
        ..write(unclosed);
    }
    return frames.single.toString();
  }

  /// 尝试把 quote 内部「引用头 + 原文」合成一个 nga_quote；识别失败返回 null
  static String? _convertQuoteBlock(String inner) {
    final trimmed = inner.replaceFirst(_leadingBreaksRegex, '');
    final header = _matchHeaderAtStart(trimmed);
    if (header == null) return null;

    // 去掉引用头后的 body（原文），保留后续 UBB 给下游 Parser
    final body = trimmed.substring(header.match.end);
    return renderQuote(header, body.replaceFirst(_leadingBreaksRegex, ''));
  }

  static String renderQuote(_QuoteHeader header, String body) {
    return _buildQuoteTag(
      pid: header.pid,
      tid: header.tid,
      uid: header.uid,
      author: header.author,
      floor: header.floor,
      date: header.date,
      body: body,
    );
  }

  static String _replaceStandaloneHeaders(String content) {
    if (!content.contains('[pid=') && !content.contains('[tid=')) {
      return content;
    }
    return content
        .replaceAllMapped(
          _topicRegex,
          (m) => _buildQuoteTag(
            tid: m.group(1),
            uid: m.group(2),
            author: m.group(3),
            date: m.group(4),
          ),
        )
        .replaceAllMapped(
          _replyRegex,
          (m) => _buildQuoteTag(
            pid: m.group(1),
            uid: m.group(4),
            author: m.group(5),
            date: m.group(6),
          ),
        )
        .replaceAllMapped(
          _anonyRegex,
          (m) => _buildQuoteTag(
            pid: m.group(1),
            author: getShowName("#anony_${m.group(4)}"),
            floor: "${m.group(5)}楼",
            date: m.group(6),
          ),
        )
        .replaceAllMapped(
          _replyTopicRegex,
          (m) => _buildQuoteTag(
            tid: m.group(1),
            uid: m.group(2),
            author: m.group(3),
            date: m.group(4),
          ),
        )
        .replaceAllMapped(
          _replyPostRegex,
          (m) => _buildQuoteTag(
            pid: m.group(1),
            uid: m.group(4),
            author: m.group(5),
            date: m.group(6),
          ),
        )
        .replaceAllMapped(
          _anonyReplyTopicRegex,
          (m) => _buildQuoteTag(
            tid: m.group(1),
            author: getShowName("#anony_${m.group(2)}"),
            floor: "${m.group(3)}楼",
            date: m.group(4),
          ),
        )
        .replaceAllMapped(
          _anonyReplyPostRegex,
          (m) => _buildQuoteTag(
            pid: m.group(1),
            author: getShowName("#anony_${m.group(4)}"),
            floor: "${m.group(5)}楼",
            date: m.group(6),
          ),
        );
  }

  static _QuoteHeader? _matchHeaderAtStart(String text) {
    Match? m;
    m = _replyRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        pid: m.group(1),
        uid: m.group(4),
        author: m.group(5),
        date: m.group(6),
      );
    }
    m = _anonyRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        pid: m.group(1),
        author: getShowName("#anony_${m.group(4)}"),
        floor: "${m.group(5)}楼",
        date: m.group(6),
      );
    }
    m = _topicRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        tid: m.group(1),
        uid: m.group(2),
        author: m.group(3),
        date: m.group(4),
      );
    }
    m = _replyPostRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        pid: m.group(1),
        uid: m.group(4),
        author: m.group(5),
        date: m.group(6),
      );
    }
    m = _replyTopicRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        tid: m.group(1),
        uid: m.group(2),
        author: m.group(3),
        date: m.group(4),
      );
    }
    m = _anonyReplyPostRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        pid: m.group(1),
        author: getShowName("#anony_${m.group(4)}"),
        floor: "${m.group(5)}楼",
        date: m.group(6),
      );
    }
    m = _anonyReplyTopicRegex.matchAsPrefix(text);
    if (m != null) {
      return _QuoteHeader(
        match: m,
        tid: m.group(1),
        author: getShowName("#anony_${m.group(2)}"),
        floor: "${m.group(3)}楼",
        date: m.group(4),
      );
    }
    return null;
  }

  /// 构建 `<nga_quote>` 标签；[body] 为被引用原文
  static String _buildQuoteTag({
    String? pid,
    String? tid,
    String? uid,
    String? author,
    String? floor,
    String? date,
    String? body,
  }) {
    final buffer = StringBuffer('<nga_quote');
    void writeAttr(String key, String? value) {
      final trimmed = value?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        buffer.write(" $key='${_escapeHtmlAttribute(trimmed)}'");
      }
    }

    writeAttr('pid', pid);
    writeAttr('tid', tid);
    writeAttr('uid', uid);
    writeAttr('author', author);
    writeAttr('floor', floor);
    writeAttr('date', date);
    final bodyContent = body ?? '';
    if (bodyContent.trim().isEmpty) {
      buffer.write('></nga_quote>');
    } else {
      buffer.write('>$bodyContent</nga_quote>');
    }
    return buffer.toString();
  }
}

class _QuoteHeader {
  final Match match;
  final String? pid;
  final String? tid;
  final String? uid;
  final String? author;
  final String? floor;
  final String? date;

  const _QuoteHeader({
    required this.match,
    this.pid,
    this.tid,
    this.uid,
    this.author,
    this.floor,
    this.date,
  });
}

class _CommentParser implements Parser {
  static final _removePatterns = [
    RegExp(
      r'\[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] \[b\]Post by \[uid(=\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\):\[/b\]',
    ),
    RegExp(
      r'\[b\]Reply to \[pid=(\d+)?,(\d+)?,(\d+)?\]Reply\[/pid\] Post by \[uid=(\d+)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\)\[/b\]',
    ),
    RegExp(
      r'\[b\]Reply to \[tid=(\d+)?\]Topic\[/tid\] Post by \[uid(=(\d+)?)?\]([\s\S]*?)\[/uid\] \(([\s\S]*?)\)\[/b\]',
    ),
    RegExp(
      r'\[b\]Reply to \[tid=(\d+)?\]Topic\[/tid\] Post by \[uid\]([\s\S]*?)\[/uid\]\[color=gray\]\(([\s\S]*?)\)\[/color\] \(([\s\S]*?)\)\[/b\]',
    ),
  ];
  static final _trimBrRegex = RegExp(r'^(<br/>)+|(<br/>)+$');

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    var result = content;
    if (result.contains('[')) {
      result = result.replaceAll('[color=gray](楼)[/color]', '');
      if (result.contains('[pid=') || result.contains('[tid=')) {
        for (final pattern in _removePatterns) {
          result = result.replaceAll(pattern, '');
        }
      }
    }
    if (!result.contains('<br/>')) return result;
    return result.replaceAll(_trimBrRegex, '');
  }
}

class _ContentParser implements Parser {
  static const _ngaAttachmentBase = ngaAttachmentBase;
  final bool noImg;
  final bool isSignature;

  _ContentParser({this.noImg = false, this.isSignature = false});

  /// `[stripbr]`：只在 `[fixsize]` 排版里生效，去掉标签及其后的换行。
  static final _stripBrRegex = RegExp(
    r'\[stripbr\](?:\s|<br\s*/?>)*',
    caseSensitive: false,
  );

  // 复杂标签的预编译正则（需要捕获内容的）
  /// `[img]`、`[img0]`（点击展开按钮）、`[img1]`～`[img100]`（百分比宽度），
  /// 对齐网页版 `js_bbscode_core.js` `ubbcode.imgGen`。
  /// 引用摘要可能截断图片标签，地址不能跨过 `</nga_quote>` 或换行。
  static final _imgRegex = RegExp(
    r'\[img(-?\d{0,3})\]([^<>\r\n]*?)\[/img\]',
    caseSensitive: false,
  );
  static final _uidWithIdRegex = RegExp(
    r'\[uid=(\d{0,50})\]([\s\S]*?)\[/uid\]',
    caseSensitive: false,
  );
  static final _uidTextRegex = RegExp(
    r'\[uid\]([\s\S]*?)\[/uid\]',
    caseSensitive: false,
  );
  static final _anonymousNameRegex = RegExp(r'^#anony_[a-f0-9]{32}$');

  /// `[pid=回复,主题,页码]` / `[tid=主题]`；不带参数时内容即 ID，文字按网页版补
  /// 「回复」「主题」。
  static final _postLinkRegex = RegExp(
    r'\[(pid|tid)(?:=([\d,]*))?\]([\s\S]*?)\[/\1\]',
    caseSensitive: false,
  );

  /// `[fid=7]名称[/fid]` / `[stid=7]名称[/stid]`；不带参数时内容即 ID，
  /// 文字按网页版补「版面」「合集」前缀。ID 可为负数（如网事杂谈 fid=-7）。
  static final _forumLinkRegex = RegExp(
    r'\[(fid|stid)(?:=(-?\d*))?\]([\s\S]*?)\[/\1\]',
    caseSensitive: false,
  );
  static final _signedIdRegex = RegExp(r'^-?\d+$');
  static final _atRegex = RegExp(r'\[@([^\]\r\n]{2,20})\]');
  static final _atUidRegex = RegExp(r'^UID(\d+)$', caseSensitive: false);
  static final _urlWithTitleRegex = RegExp(
    r'\[url=([^\[\]]*)\]([\s\S]*?)\[/url\]',
    caseSensitive: false,
  );

  /// 首尾允许换行，地址本身不能跨过 HTML 标签，避免漏写闭标签时吞掉后面的正文。
  /// `(?!…)` 防止首尾两段反复争抢同一串换行，否则换行很多时会明显变慢。
  static final _urlRegex = RegExp(
    r'\[url\](?:\s*<br\s*/?>)*(?!\s*<br\s*/?>)([^<>]*?)(?:<br\s*/?>\s*)*\[/url\]',
    caseSensitive: false,
  );

  /// 地址不能跨过换行等 HTML，否则正文里单独写的 `[attach]` 会一直匹配到后面的
  /// 闭标签，吞掉中间的内容。
  static final _attachRegex = RegExp(
    r'\[attach\]([^<>]*?)\[/attach\]',
    caseSensitive: false,
  );

  /// `[flash]` 与 `[media]` 网页版同一套处理，可带 `=video` / `=audio`。
  static final _flashRegex = RegExp(
    r'\[(flash|media)(?:=(video|audio))?\](?!\[/\1\])(.{1,512}?)\[/\1\]',
    caseSensitive: false,
  );

  /// `[iframe]` / `[iframe=高,宽]`：App 里不嵌入网页，降级成链接。与网页版一样，
  /// 标签后面必须是网址，否则按原文显示。
  static final _iframeRegex = RegExp(
    r'\[iframe(?:=[\d,]*)?\]\s*(https?://[^\s<>]+?)\s*\[/iframe\]',
    caseSensitive: false,
  );
  static final _bareHostRegex = RegExp(
    r'^[^\s/?#:@.]+(?:\.[^\s/?#:@.]+)+(?::\d+)?(?:[/?#]|$)',
  );
  static final _relativePageRegex = RegExp(r'^\w+\.php\b');

  /// 引用、折叠内容首尾各去掉一个换行，否则标签独占一行时会多出空行。
  static final _blockOpenBreakRegex = RegExp(
    r'(\[(?:quote|collapse(?:=[^\]]*)?)\])\s*<br\s*/?>',
    caseSensitive: false,
  );
  static final _blockCloseBreakRegex = RegExp(
    r'<br\s*/?>\s*(\[/(?:quote|collapse)\])',
    caseSensitive: false,
  );

  /// 格式标签统一 token 正则（对齐网页版 `ubbcode.ubi` 栈式配对）：
  /// 捕获 `(isClose, tag, suffix)`，参数合法性与 HTML 映射由 `_openFormatTag` 统一处理。
  static final _formatTokenRegex = RegExp(
    r'\[(/?)(color|align|size|font|b|i|u|del|sup|sub|upup|quote)([=\s][^\[\]]*)?\]',
    caseSensitive: false,
  );

  /// 网页版参数可用 `=` 或空格分隔：`[size=120%]`、`[size 120%]`。
  static final _argSeparatorRegex = RegExp(r'^[=\s]+');
  static const _droppedFormatTag = (openTag: null, closeTag: null);
  static const _simpleFormatTags =
      <String, ({String? openTag, String? closeTag})>{
        'b': (openTag: '<b>', closeTag: '</b>'),
        'i': (openTag: '<i>', closeTag: '</i>'),
        'u': (openTag: '<u>', closeTag: '</u>'),
        'del': (openTag: '<del>', closeTag: '</del>'),
        'sup': (openTag: '<sup>', closeTag: '</sup>'),
        'sub': (openTag: '<sub>', closeTag: '</sub>'),
        'upup': (openTag: '<b>', closeTag: '</b>'),
        'quote': (openTag: '<blockquote>', closeTag: '</blockquote>'),
      };

  /// `[l]` / `[r]`：左右浮动，并吞掉标签两侧各一个换行；带参数的 `[l=…]`
  /// 保留原文。输出 `<nga_float>`，最后由 [groupNgaFloats] 圈出环绕的内容。
  /// 使用栈式单遍扫描由内到外配对，消除负向前瞻回溯。
  static final _lrTokenRegex = RegExp(r'\[(/?)([lr])\]', caseSensitive: false);
  static final _lrLeadingBreakRegex = RegExp(
    r'^\s*(?:<br\s*/?>)?',
    caseSensitive: false,
  );
  static final _lrTrailingBreakRegex = RegExp(
    r'\s*(?:<br\s*/?>)?\s*$',
    caseSensitive: false,
  );
  static final _lrAfterCloseBreakRegex = RegExp(
    r'(?:\s*<br\s*/?>\s*)?',
    caseSensitive: false,
  );
  static final _hRegex = RegExp(r'\[h\]([\s\S]*?)\[/h\]', caseSensitive: false);

  /// `===标题===`、`---小标题---`（网页版 `parseTitle`）：须独占一行，即前面是
  /// 行首 / 标签，后面是行尾 / 标签（`\uE000`、`\uE001` 为 [_CodeBlocks] 占位符的
  /// 首尾）；标题不能跨行，为空时是一条分隔线。
  static final _titleRegex = RegExp(
    r'(^|[>\]\n\uE001])\s*'
    r'(?:===((?:(?!<br\s*/?>)[^\n]){0,100}?)={3,}'
    r'|---((?:(?!<br\s*/?>)[^\n]){0,100}?)-{3,})'
    r'\s*(?=[<\[\n\uE000]|$)',
    caseSensitive: false,
  );
  static final _equalTrimRegex = RegExp(r'^=+|=+$');
  static final _dashTrimRegex = RegExp(r'^-+|-+$');

  /// 网页版 `[color=bgxxx]` 可用的底色（文字为白色的色块）。
  static const _backgroundColors = {
    'skyblue', 'royalblue', 'blue', 'darkblue', 'orange', 'orangered', //
    'crimson', 'red', 'firebrick', 'darkred', 'green', 'limegreen', //
    'seagreen', 'teal', 'deeppink', 'tomato', 'coral', 'purple', 'indigo', //
    'burlywood', 'sandybrown', 'sienna', 'chocolate', 'silver', 'gray',
  };

  /// 网页版样式表里重新定义过的文字颜色，比同名的 CSS 颜色更易读；底色仍用 CSS
  /// 颜色。网页版的 `gray` 是 `#555`，深色模式下看不清，保留 CSS 的灰色。
  static const _webTextColors = {
    'blue': '#0066bb',
    'red': '#dd0000',
    'orange': '#a06700',
    'green': '#3d9f0e',
    'silver': '#888888',
  };
  static final _namedColorRegex = RegExp(r'^[a-zA-Z]+$');
  static final _hexColorRegex = RegExp(
    r'^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$',
  );
  static final _rgbColorRegex = RegExp(
    r'^rgba?\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}(?:\s*,\s*(?:0|0?\.\d+|1(?:\.0+)?)\s*)?\)$',
    caseSensitive: false,
  );
  static final _listTokenRegex = RegExp(
    r'\[list(?:=([^\]]*))?\]|\[/list\]|\[\*\]',
    caseSensitive: false,
  );
  static const _orderedListTypes = {'1', 'a', 'A', 'i', 'I'};

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';

    var result = content;

    if (result.contains('[')) {
      if (result.contains('[fixsize')) {
        result = result.replaceAll(_stripBrRegex, '');
      }
      result = _rewriteListSyntax(result);

      if (result.contains('[/')) {
        result = result
            .replaceAllMapped(_imgRegex, _imgReplacer)
            .replaceAllMapped(_uidWithIdRegex, _uidWithIdReplacer)
            .replaceAllMapped(_uidTextRegex, _uidTextReplacer)
            .replaceAllMapped(_postLinkRegex, _postLinkReplacer)
            .replaceAllMapped(_forumLinkRegex, _forumLinkReplacer);
      }
      if (result.contains('[@')) {
        result = result.replaceAllMapped(_atRegex, _atReplacer);
      }
      if (result.contains('[/')) {
        result = result
            .replaceAllMapped(_urlWithTitleRegex, _urlWithTitleReplacer)
            .replaceAllMapped(_urlRegex, _urlReplacer)
            .replaceAllMapped(_attachRegex, _attachReplacer)
            .replaceAllMapped(_flashRegex, _flashReplacer)
            .replaceAllMapped(_iframeRegex, _iframeReplacer)
            .replaceAllMapped(_blockOpenBreakRegex, (m) => m.group(1)!)
            .replaceAllMapped(_blockCloseBreakRegex, (m) => m.group(1)!);
        result = _rewriteCollapseSyntax(result);
      }
    }

    // 与网页版顺序一致：在链接、图片之后，文字样式之前处理。
    if (result.contains('===') || result.contains('---')) {
      result = result.replaceAllMapped(_titleRegex, _titleReplacer);
    }

    if (result.contains('[')) {
      result = _rewriteFormatSyntax(result);
      if (result.contains('[/')) {
        result = _rewriteLrSyntax(result);
        result = result.replaceAllMapped(_hRegex, _hReplacer);
      }
    }

    return result;
  }

  String _imgReplacer(Match m) {
    final rawOpt = m.group(1) ?? '';
    final mediaUrl = _normalizeAttachmentUrl(m.group(2) ?? '');
    final opt = rawOpt.isEmpty ? null : int.tryParse(rawOpt);
    return _buildMediaElement(mediaUrl, opt);
  }

  static String _uidWithIdReplacer(Match m) {
    final uid = (m.group(1) ?? '').trim();
    final displayText = (m.group(2) ?? '').trim();
    if (uid.isEmpty) {
      // 网页端允许省略参数值，此时从标签正文读取数字 UID。
      return _isDigits(displayText)
          ? _buildUserLink(displayText, displayText)
          : m.group(0)!;
    }
    return _buildUserLink(uid, displayText.isEmpty ? uid : displayText);
  }

  static String _uidTextReplacer(Match m) {
    final value = (m.group(1) ?? '').trim();
    if (value.isEmpty) return '';
    if (_anonymousNameRegex.hasMatch(value)) return getShowName(value);
    return _buildUserLink(value, value);
  }

  static String _postLinkReplacer(Match m) {
    final isPid = m.group(1)!.toLowerCase() == 'pid';
    final arg = m.group(2) ?? '';
    final text = m.group(3)!.trim();
    final ids = (arg.isEmpty ? text : arg).split(',');
    if (!ids.every((id) => id.isEmpty || _isDigits(id))) return m.group(0)!;
    final first = int.tryParse(ids.first);
    if (first == null) return m.group(0)!;
    // 同时给出主题和回复 ID 时，与网页版一样取较大的作为回复 ID。
    final second = ids.length > 1 ? int.tryParse(ids[1]) ?? 0 : 0;
    final isReply = isPid || second > 0;
    final link = _idLink(
      isReply
          ? '/read.php?searchpost=1&pid=${max(first, second)}'
          : '/read.php?tid=$first',
      title: arg.isEmpty ? '${isReply ? '回复' : '主题'}$text' : text,
      emptyTitle: isPid ? 'Reply' : 'Topic',
    );
    // 网页版在主题、回复链接后面都带快速浏览的按钮；App 里点回复链接本来就弹窗。
    return isReply
        ? link
        : "$link<nga_topic_button tid='$first'></nga_topic_button>";
  }

  /// [title] 可能包含已转换的图片等 HTML，不再转义。
  static String _idLink(
    String path, {
    required String title,
    required String emptyTitle,
  }) {
    final href = _resolveInternalUrl(path);
    return "<a href='${_escapeHtmlAttribute(href)}'>${title.isEmpty ? emptyTitle : title}</a>";
  }

  static String _atReplacer(Match m) {
    final user = (m.group(1) ?? '').trim();
    // 服务端用 HTML 换行，保留跨行的提及原文，避免把换行编码进用户链接。
    if (_htmlBreak.hasMatch(user)) return m.group(0)!;
    if (user.isEmpty) return '';
    final uid = _atUidRegex.firstMatch(user)?.group(1);
    // 与网页版一致，保留方括号。
    return _buildUserLink(uid ?? user, '[@$user]', className: ngaMentionClass);
  }

  static String _urlWithTitleReplacer(Match m) {
    final href = m.group(1)!;
    final text = m.group(2) ?? '';
    final normalized = _normalizeLinkUrl(href);
    if (normalized.isEmpty) return text;
    return "<a href='${_escapeHtmlAttribute(normalized)}'>$text</a>"
        '${_bilibiliButton(normalized)}';
  }

  static String _urlReplacer(Match m) {
    final raw = m.group(1)!.trim();
    final url = _normalizeLinkUrl(raw);
    if (url.isEmpty) return raw;
    return raw.startsWith('/')
        ? "<a href='${_escapeHtmlAttribute(url)}'>[站内链接]</a>"
        : "<a href='${_escapeHtmlAttribute(url)}'>${_escapeUbbText(raw)}</a>"
              '${_bilibiliButton(url)}';
  }

  /// 网页版在 B 站视频链接后面带一个弹窗播放的「▸」。
  static String _bilibiliButton(String url) {
    final video = BilibiliVideoRef.tryParse(url);
    if (video == null) return '';
    final src = _escapeHtmlAttribute(video.pageUrl);
    return "<nga_bilibili_button src='$src'></nga_bilibili_button>";
  }

  String _attachReplacer(Match m) {
    final url = _normalizeAttachmentUrl(m.group(1) ?? '');
    if (url.isEmpty) return '[附件]';
    final fileName = extractAttachmentFileNameFromUrl(
      url,
      checkQueryFilename: false,
    );
    final label = fileName.isNotEmpty ? '[$fileName]' : '[附件]';
    return " <a class='nga-attach' href='${_escapeHtmlAttribute(url)}'>${_escapeUbbText(label)}</a> ";
  }

  static String _forumLinkReplacer(Match m) {
    final tag = m.group(1)!.toLowerCase();
    final arg = m.group(2);
    final text = (m.group(3) ?? '').trim();
    final id = (arg != null && arg.isNotEmpty) ? arg : text;
    if (!_signedIdRegex.hasMatch(id)) return m.group(0)!;
    return _idLink(
      '/thread.php?$tag=$id',
      title: arg != null && arg.isNotEmpty
          ? text
          : '${tag == 'stid' ? '合集' : '版面'}$text',
      emptyTitle: id,
    );
  }

  /// `[flash]` / `[media]`：站内附件（`./mon_…`）按附件地址拼接，其余视为站外链接，
  /// 其中 B 站视频可以在楼层内播放。
  String _flashReplacer(Match m) {
    final flashType = (m.group(2) ?? '').toLowerCase();
    final raw = (m.group(3) ?? '').trim();
    final isAttachment =
        raw.startsWith('./') ||
        raw.startsWith('mon_') ||
        raw.startsWith('/attachments/');
    final url = isAttachment
        ? _normalizeAttachmentUrl(raw)
        : _normalizeGeneralUrl(raw);
    final mediaType = _resolveFlashMediaType(flashType: flashType, url: url);
    final isAudio = mediaType == _FlashMediaType.audio;
    final isInternalAttachment =
        isAttachment || url.startsWith('$_ngaAttachmentBase/');
    final label = isInternalAttachment
        ? (isAudio ? '[音频]' : '[视频]')
        : (isAudio ? '[站外音频]' : '[站外视频]');
    if (url.isEmpty) return label;
    if (!noImg) {
      final bilibiliRef = BilibiliVideoRef.tryParse(url);
      if (bilibiliRef != null) {
        final src = _escapeHtmlAttribute(bilibiliRef.pageUrl);
        return "<nga_bilibili src='$src'></nga_bilibili>";
      }
    }
    final escapedUrl = _escapeHtmlAttribute(url);
    if (isAudio && !noImg) {
      final external = isInternalAttachment ? '0' : '1';
      return "<nga_audio src='$escapedUrl' external='$external'></nga_audio>";
    }
    if (!isAudio && !noImg && isDirectVideoUrl(url)) {
      return _buildVideoTag(url, isInternalAttachment: isInternalAttachment);
    }
    return "<a href='$escapedUrl'>$label</a>";
  }

  static String _iframeReplacer(Match m) {
    final raw = m.group(1)!;
    final url = _normalizeGeneralUrl(raw);
    return "<a href='${_escapeHtmlAttribute(url)}'>[网页] ${_escapeHtmlText(raw)}</a>";
  }

  static String _resolveInternalUrl(String path) {
    final baseUrl = Data().baseUrl.endsWith('/')
        ? Data().baseUrl.substring(0, Data().baseUrl.length - 1)
        : Data().baseUrl;
    return '$baseUrl$path';
  }

  /// `[url]` 的地址：缺协议时补 `https://`，站外链接保留 `http://`。
  static String _normalizeLinkUrl(String raw) {
    final value = raw.trim();
    if (value.startsWith('//')) return 'https:$value';
    final host = value.startsWith('http://') ? Uri.tryParse(value)?.host : null;
    if (host != null && !isNgaHost(host)) return value;
    if (_bareHostRegex.hasMatch(value) && !_relativePageRegex.hasMatch(value)) {
      return 'https://$value';
    }
    return _normalizeGeneralUrl(value);
  }

  static String _normalizeGeneralUrl(String raw) {
    final value = normalizeNgaImageUrl(raw.trim());
    if (value.isEmpty) return '';
    if (value.startsWith('http://')) {
      return value.replaceFirst('http://', 'https://');
    }
    if (value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('/')) {
      return _resolveInternalUrl(value);
    }
    return value;
  }

  static String _normalizeAttachmentUrl(String raw) {
    final value = normalizeNgaImageUrl(raw.trim());
    if (value.isEmpty) return '';
    if (value.startsWith('http://')) {
      return value.replaceFirst('http://', 'https://');
    }
    if (value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('mon_')) {
      return '$_ngaAttachmentBase/$value';
    }
    if (value.startsWith('/attachments/')) {
      return '$ngaImageOrigin$value';
    }
    if (value.startsWith('./')) {
      return '$_ngaAttachmentBase${value.substring(1)}';
    }
    if (value.startsWith('//')) return 'https:$value';
    if (value.startsWith('/')) {
      return _resolveInternalUrl(value);
    }
    return 'https://$value';
  }

  String _buildMediaElement(String mediaUrl, int? imgOpt) {
    if (mediaUrl.isEmpty) return '';
    final isVideo = _isVideoUrl(mediaUrl);
    final resolvedUrl = isVideo ? stripNgaVideoThumbSuffix(mediaUrl) : mediaUrl;
    final escaped = _escapeHtmlAttribute(resolvedUrl);
    if (noImg) {
      final label = isVideo ? '[视频]' : '[图片]';
      return "<a href='$escaped'>$label</a>";
    }
    if (isVideo) {
      final isInternalAttachment = resolvedUrl.startsWith(
        '$_ngaAttachmentBase/',
      );
      return _buildVideoTag(
        resolvedUrl,
        isInternalAttachment: isInternalAttachment,
      );
    }
    if (imgOpt == 0 || (isSignature && mediaUrl.endsWith('.gif'))) {
      final sizeLabel = parseNgaAttachmentMeta(mediaUrl)?.formatSizeLabel();
      final sizeAttr = sizeLabel == null
          ? ''
          : " size='${_escapeHtmlAttribute(sizeLabel)}'";
      return "<nga_img_button src='$escaped'$sizeAttr></nga_img_button>";
    }
    if (imgOpt != null && imgOpt >= 1 && imgOpt <= 100) {
      // 对齐网页版 `opt - 0.1`%，避免并排两张 `[img50]` 因像素舍入换行。
      final widthPercent = (imgOpt - 0.1).toStringAsFixed(1);
      return "<img src='$escaped' style='width: $widthPercent%;' />";
    }
    return "<img src='$escaped' />";
  }

  static String _buildVideoTag(
    String rawUrl, {
    required bool isInternalAttachment,
  }) {
    final cleanUrl = stripNgaVideoThumbSuffix(rawUrl);
    final isExternal = !isInternalAttachment;
    final meta = isInternalAttachment ? parseNgaAttachmentMeta(cleanUrl) : null;
    final mode = resolveNgaVideoPlayMode(
      cleanUrl,
      isExternal: isExternal,
      meta: meta,
    );
    final poster = isInternalAttachment
        ? resolveNgaVideoPosterUrl(cleanUrl, meta: meta)
        : null;
    final buffer = StringBuffer(
      "<nga_video src='${_escapeHtmlAttribute(cleanUrl)}' "
      "external='${isExternal ? '1' : '0'}' "
      "mode='${mode.htmlAttr}'",
    );
    if (poster != null && poster.isNotEmpty) {
      buffer.write(" poster='${_escapeHtmlAttribute(poster)}'");
    }
    if (meta?.width != null && meta!.width! > 0) {
      buffer.write(" width='${meta.width}'");
    }
    if (meta?.height != null && meta!.height! > 0) {
      buffer.write(" height='${meta.height}'");
    }
    buffer.write('></nga_video>');
    return buffer.toString();
  }

  static bool _isVideoUrl(String url) => isDirectVideoUrl(url);

  static bool _isAudioUrl(String url) =>
      ngaAudioExtensions.contains(extractAttachmentExtension(url));

  static _FlashMediaType _resolveFlashMediaType({
    String? flashType,
    required String url,
  }) {
    final normalizedType = (flashType ?? '').trim().toLowerCase();
    if (normalizedType == 'audio') return _FlashMediaType.audio;
    if (normalizedType == 'video') return _FlashMediaType.video;
    if (_isAudioUrl(url)) return _FlashMediaType.audio;
    return _FlashMediaType.video;
  }

  static String _buildUserLink(
    String identity,
    String displayText, {
    String? className,
  }) {
    final query = _isDigits(identity)
        ? 'uid=$identity'
        : 'username=${Uri.encodeQueryComponent(_unmark(identity))}';
    final href = _resolveInternalUrl('/nuke.php?func=ucp&$query');
    final classAttribute = className == null ? '' : " class='$className'";
    return "<a href='${_escapeHtmlAttribute(href)}'$classAttribute>"
        '${_escapeHtmlText(displayText)}</a>';
  }

  static bool _isDigits(String value) {
    if (value.isEmpty) return false;
    for (final code in value.codeUnits) {
      if (code < 48 || code > 57) return false;
    }
    return true;
  }

  static String _rewriteCollapseSyntax(String input) {
    if (!input.contains('[/')) return input;
    final iter = _collapseTokenRegex.allMatches(input).iterator;
    if (!iter.moveNext()) return input;
    final first = iter.current;
    if (!iter.moveNext()) return input;

    final matches = <RegExpMatch>[first, iter.current];
    while (iter.moveNext()) {
      matches.add(iter.current);
    }

    final openStack = <int>[];
    final replacements = List<String?>.filled(matches.length, null);
    var hasPair = false;

    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      if (!input.startsWith('[/', match.start)) {
        openStack.add(i);
      } else if (openStack.isNotEmpty) {
        final openIndex = openStack.removeLast();
        final title = matches[openIndex].group(1);
        replacements[openIndex] = title == null
            ? '<collapse>'
            : "<collapse title='${_escapeHtmlAttribute(title)}'>";
        replacements[i] = '</collapse>';
        hasPair = true;
      }
    }

    if (!hasPair) return input;

    final output = StringBuffer();
    var cursor = 0;
    for (var i = 0; i < matches.length; i++) {
      final replacement = replacements[i];
      if (replacement == null) continue;
      final match = matches[i];
      output.write(input.substring(cursor, match.start));
      output.write(replacement);
      cursor = match.end;
    }
    output.write(input.substring(cursor));
    return output.toString();
  }

  /// 没有闭合的 `[B 站]`、`[size M]` 等的位置。网页版也当作标签，文字会消失且
  /// 样式一直延续到末尾；正文里这种写法很常见，这里按原文显示。
  static Set<int> _unclosedLooseTags(List<RegExpMatch> matches) {
    final loose = <String, List<int>>{};
    final strictCount = <String, int>{};
    for (final match in matches) {
      final tag = match.group(2)!.toLowerCase();
      final suffix = match.group(3);
      if (match.group(1)!.isNotEmpty) {
        if (suffix != null) continue;
        final strict = strictCount[tag] ?? 0;
        if (strict > 0) {
          strictCount[tag] = strict - 1;
        } else if (loose[tag] case final open? when open.isNotEmpty) {
          open.removeLast();
        }
      } else if (suffix != null &&
          (_simpleFormatTags.containsKey(tag) || !suffix.startsWith('='))) {
        (loose[tag] ??= []).add(match.start);
      } else {
        strictCount[tag] = (strictCount[tag] ?? 0) + 1;
      }
    }
    return {for (final open in loose.values) ...open};
  }

  /// 没有闭合的 `[sup]` / `[sub]`：网页版在遇到闭标签时才缩小文字，漏写闭标签
  /// 时后面的文字按正常大小显示。
  static Set<int> _unclosedScriptTags(List<RegExpMatch> matches) {
    final open = <String, List<int>>{};
    for (final match in matches) {
      final tag = match.group(2)!.toLowerCase();
      if (tag != 'sup' && tag != 'sub') continue;
      final starts = open[tag] ??= [];
      if (match.group(1)!.isEmpty) {
        starts.add(match.start);
      } else if (starts.isNotEmpty) {
        starts.removeLast();
      }
    }
    return {for (final starts in open.values) ...starts};
  }

  static String _rewriteFormatSyntax(String input) {
    if (!input.contains('[')) return input;
    final matches = _formatTokenRegex.allMatches(input).toList();
    if (matches.isEmpty) return input;

    final plainText = _unclosedLooseTags(matches);
    final unclosedScripts = _unclosedScriptTags(matches);
    final output = StringBuffer();
    final stack = <({String tag, String? closeTag})>[];
    var cursor = 0;

    for (final match in matches) {
      if (plainText.contains(match.start)) continue;
      final isClose = match.group(1)!.isNotEmpty;
      final tag = match.group(2)!.toLowerCase();
      final suffix = match.group(3);

      if (isClose) {
        if (suffix != null) continue;
        output.write(input.substring(cursor, match.start));
        for (var i = stack.length - 1; i >= 0; i--) {
          if (stack[i].tag == tag) {
            final entry = stack.removeAt(i);
            if (entry.closeTag != null) {
              output.write(entry.closeTag);
            }
            break;
          }
        }
      } else {
        final pair = unclosedScripts.contains(match.start)
            ? _droppedFormatTag
            : _openFormatTag(tag, suffix);
        if (pair == null) continue;
        output.write(input.substring(cursor, match.start));
        if (pair.openTag != null) {
          output.write(pair.openTag);
        }
        stack.add((tag: tag, closeTag: pair.closeTag));
      }

      cursor = match.end;
    }

    if (cursor == 0) return input;
    output.write(input.substring(cursor));
    for (var i = stack.length - 1; i >= 0; i--) {
      final closeTag = stack[i].closeTag;
      if (closeTag != null) {
        output.write(closeTag);
      }
    }
    return output.toString();
  }

  static ({String? openTag, String? closeTag})? _openFormatTag(
    String tag,
    String? suffix,
  ) {
    if (suffix?.length == 1) return null;
    final simple = _simpleFormatTags[tag];
    if (simple != null) {
      return tag == 'quote' && suffix != null ? null : simple;
    }

    if (suffix == null) return null;
    final rawArg = suffix.replaceFirst(_argSeparatorRegex, '');
    switch (tag) {
      case 'color':
        final openTag = _colorOpenTag(rawArg);
        return openTag == null
            ? _droppedFormatTag
            : (openTag: openTag, closeTag: '</span>');
      case 'align':
        final align = rawArg.trim().toLowerCase();
        if (!_supportedAligns.contains(align)) return _droppedFormatTag;
        return (
          openTag: "<div style='text-align:$align;'>",
          closeTag: '</div>',
        );
      case 'size':
        final cssValue = _normalizeFontSize(rawArg.trim().toLowerCase());
        if (cssValue == null) return _droppedFormatTag;
        return (
          openTag: "<span style='font-size:$cssValue;'>",
          closeTag: '</span>',
        );
      case 'font':
        final family = _resolveFontFamily(rawArg);
        return (
          openTag: "<span style='font-family:$family;'>",
          closeTag: '</span>',
        );
      default:
        return null;
    }
  }

  static String? _colorOpenTag(String rawArg) {
    final value = rawArg.trim();
    if (value.isEmpty) return null;
    if (_namedColorRegex.hasMatch(value)) {
      final lower = value.toLowerCase();
      if (lower.startsWith('bg')) {
        final bg = lower.substring(2);
        if (_backgroundColors.contains(bg)) {
          return "<span style='background-color:$bg;color:white;'>";
        }
      }
      return "<span style='color:${_webTextColors[lower] ?? lower};'>";
    }
    if (_hexColorRegex.hasMatch(value) || _rgbColorRegex.hasMatch(value)) {
      return "<span style='color:$value;'>";
    }
    return null;
  }

  static const _supportedAligns = {'left', 'center', 'right', 'justify'};

  static String _rewriteLrSyntax(String input) {
    final iter = _lrTokenRegex.allMatches(input).iterator;
    if (!iter.moveNext()) return input;
    final first = iter.current;
    if (!iter.moveNext()) return input;

    final frames = <_LrFrame>[_LrFrame()];
    var cursor = 0;
    var matchedAny = false;

    void handleMatch(RegExpMatch match) {
      if (match.start < cursor) return;
      if (match.start > cursor) {
        frames.last.appendText(input.substring(cursor, match.start));
      }
      cursor = match.end;

      final isClose = match.group(1)!.isNotEmpty;
      final tag = match.group(2)!.toLowerCase();

      if (!isClose) {
        frames.add(_LrFrame(tag: tag, rawOpenToken: match.group(0)!));
        return;
      }

      if (frames.length > 1 &&
          frames.last.tag == tag &&
          !frames.last.hasUnmatchedTag) {
        final frame = frames.removeLast();
        final parent = frames.last;
        parent.trimTrailingBreak(_lrTrailingBreakRegex);

        final body = frame.buildTrimmedBody(
          _lrLeadingBreakRegex,
          _lrTrailingBreakRegex,
        );
        final side = tag == 'l' ? 'left' : 'right';
        parent.appendProtected("<nga_float side='$side'>$body</nga_float>");
        matchedAny = true;

        final trailingMatch = _lrAfterCloseBreakRegex.matchAsPrefix(
          input,
          cursor,
        );
        if (trailingMatch != null) {
          cursor = trailingMatch.end;
        }
      } else {
        frames.last.hasUnmatchedTag = true;
        frames.last.appendText(match.group(0)!);
      }
    }

    handleMatch(first);
    do {
      handleMatch(iter.current);
    } while (iter.moveNext());

    if (!matchedAny) return input;

    if (cursor < input.length) {
      frames.last.appendText(input.substring(cursor));
    }
    while (frames.length > 1) {
      final unclosed = frames.removeLast();
      final parent = frames.last;
      parent.appendText(unclosed.rawOpenToken);
      for (final segment in unclosed.segments) {
        parent.appendText(segment);
      }
    }
    return frames.single.segments.join();
  }

  static String _hReplacer(Match m) {
    final title = m.group(1)!;
    return title.trim().isEmpty ? '<hr/>' : '<h3>$title</h3>';
  }

  static String _titleReplacer(Match m) {
    final isEqual = m.group(2) != null;
    final title = (m.group(2) ?? m.group(3)!)
        .replaceAll(isEqual ? _equalTrimRegex : _dashTrimRegex, '')
        .trim();
    final tag = isEqual ? 'h3' : 'h5';
    final html = title.isEmpty ? '<hr/>' : '<$tag>$title</$tag>';
    return '${m.group(1)}$html';
  }

  /// 与网页版 `parseList` 一致：条目前的换行去掉，空条目不输出；`[list=1]`
  /// 等带单个字符参数的是有序列表。
  static String _rewriteListSyntax(String input) {
    final matches = _listTokenRegex.allMatches(input).toList();
    if (matches.isEmpty) return input;

    final output = StringBuffer();
    final listStack = <_ListState>[];
    var cursor = 0;

    void openItem() {
      if (listStack.isEmpty || listStack.last.itemOpen) return;
      output.write('<li>');
      listStack.last.itemOpen = true;
    }

    void closeItem() {
      if (!listStack.last.itemOpen) return;
      output.write('</li>');
      listStack.last.itemOpen = false;
    }

    void closeList() {
      closeItem();
      output.write(listStack.removeLast().ordered ? '</ol>' : '</ul>');
    }

    void writeSegment(String segment) {
      if (listStack.isNotEmpty && !listStack.last.itemOpen) {
        segment = segment.replaceFirst(_leadingBreaksRegex, '');
        if (segment.isEmpty) return;
        openItem();
      }
      output.write(segment);
    }

    for (final match in matches) {
      writeSegment(input.substring(cursor, match.start));
      cursor = match.end;
      final token = match.group(0)!.toLowerCase();

      if (token.startsWith('[list')) {
        openItem();
        final type = match.group(1) ?? '';
        final ordered = type.length == 1;
        output.write(
          !ordered
              ? '<ul>'
              : _orderedListTypes.contains(type)
              ? "<ol type='$type'>"
              : '<ol>',
        );
        listStack.add(_ListState(ordered: ordered));
      } else if (listStack.isEmpty) {
        output.write(token);
      } else if (token == '[*]') {
        closeItem();
      } else {
        closeList();
      }
    }

    writeSegment(input.substring(cursor));

    while (listStack.isNotEmpty) {
      closeList();
    }

    return output.toString();
  }

  /// 网页版只有百分比，`[size=20]` 等同 `[size=20%]`；`[size=0]` 用来隐藏文字。
  static String? _normalizeFontSize(String raw) {
    if (raw.isEmpty) return null;
    if (raw.endsWith('px')) {
      final number = int.tryParse(raw.substring(0, raw.length - 2).trim());
      if (number == null || number <= 0) return null;
      return '${number.clamp(8, 64)}px';
    }
    final value = raw.endsWith('%') ? raw.substring(0, raw.length - 1) : raw;
    final number = int.tryParse(value.trim());
    if (number == null || number < 0) return null;
    return '${number.clamp(0, 400)}%';
  }

  /// 网页版 `[font]` 支持的西文字体，以及系统没有该字体时的替代。
  static const _webFonts = {
    'arial': 'Arial, sans-serif',
    'arial black': 'Arial Black, Arial, sans-serif',
    'book antiqua': 'Book Antiqua, Palatino, serif',
    'century gothic': 'Century Gothic, Arial, sans-serif',
    'comic sans ms': 'Comic Sans MS, cursive',
    'courier new': 'Courier New, monospace',
    'georgia': 'Georgia, serif',
    'impact': 'Impact, sans-serif',
    'lucida console': 'Lucida Console, monospace',
    'script mt bold': 'Script MT Bold, cursive',
    'stencil': 'Stencil, serif',
    'tahoma': 'Tahoma, sans-serif',
    'times new roman': 'Times New Roman, serif',
    'trebuchet ms': 'Trebuchet MS, sans-serif',
    'verdana': 'Verdana, sans-serif',
  };

  static String _resolveFontFamily(String raw) {
    final value = raw.trim().toLowerCase();
    if (_webFonts[value] case final family?) return family;
    if (value.contains('mono') || value.contains('courier')) {
      return 'monospace';
    }
    if (value.contains('song') ||
        value.contains('simsun') ||
        value.contains('times') ||
        value.contains('georgia') ||
        value.contains('宋体')) {
      return 'Times New Roman, SimSun, serif';
    }
    if (value.contains('kai') || value.contains('楷体')) {
      return 'Kaiti SC, STKaiti, serif';
    }
    if (value.contains('hei') ||
        value.contains('yahei') ||
        value.contains('arial') ||
        value.contains('verdana') ||
        value.contains('tahoma') ||
        value.contains('黑体') ||
        value.contains('微软雅黑')) {
      return 'PingFang SC, Microsoft YaHei, Arial, sans-serif';
    }
    return 'PingFang SC, Microsoft YaHei, sans-serif';
  }
}

enum _FlashMediaType { audio, video }

class _ListState {
  _ListState({required this.ordered});

  final bool ordered;

  /// `<li>` 是否已打开；遇到实际内容才打开，避免多出空条目。
  bool itemOpen = false;
}

class _LrFrame {
  _LrFrame({this.tag, this.rawOpenToken = ''});

  final String? tag;
  final String rawOpenToken;
  final List<String> segments = <String>[];
  int protectedSegmentCount = 0;
  bool hasUnmatchedTag = false;

  void appendText(String text) {
    if (text.isEmpty) return;
    segments.add(text);
  }

  void appendProtected(String html) {
    segments.add(html);
    protectedSegmentCount = segments.length;
  }

  void trimTrailingBreak(RegExp trailingBreakRegex) {
    if (segments.length <= protectedSegmentCount) return;
    final String tail;
    if (segments.length == protectedSegmentCount + 1) {
      tail = segments.removeLast();
    } else {
      tail = segments.sublist(protectedSegmentCount).join();
      segments.length = protectedSegmentCount;
    }
    final trimmed = tail.replaceFirst(trailingBreakRegex, '');
    if (trimmed.isNotEmpty) {
      segments.add(trimmed);
    }
  }

  String buildTrimmedBody(RegExp leadingBreakRegex, RegExp trailingBreakRegex) {
    if (segments.isEmpty) return '';
    return segments
        .join()
        .replaceFirst(leadingBreakRegex, '')
        .replaceFirst(trailingBreakRegex, '');
  }
}

abstract final class _DiceParser {
  /// 对齐官网 `js_bbscode_core.js`：只匹配数字、`d`/`D`、`+`、空白符。
  static final _diceRegex = RegExp(
    r'\[dice\]([\dd+\s]+?)\[/dice\]',
    caseSensitive: false,
  );
  static final _diceCheckRegex = RegExp(r'\[dice\]', caseSensitive: false);

  /// 同一楼层共用骰子序列和折叠块编号，但 collapse 只能在本段内配对。
  static void parseSections(List<String> sections, DiceContext context) {
    if (!sections.any((s) => s.contains('[') && _diceCheckRegex.hasMatch(s))) {
      return;
    }
    final blocks =
        <({int section, String openTag, String body, String closeTag})>[];
    for (var i = 0; i < sections.length; i++) {
      final outer = _extractCollapses(sections[i], (openTag, body, closeTag) {
        final index = blocks.length;
        blocks.add((
          section: i,
          openTag: openTag,
          body: body,
          closeTag: closeTag,
        ));
        return '\uE000NGA_COLLAPSE_DICE_$index\uE001';
      });
      sections[i] = _replaceDice(outer, context);
    }

    // 对齐官网：全部外层骰子先掷完，折叠块再继承外层种子。
    for (final (i, block) in blocks.indexed) {
      final nested = [block.body];
      parseSections(nested, context.forkForCollapse(i + 1));
      sections[block.section] = sections[block.section].replaceFirst(
        '\uE000NGA_COLLAPSE_DICE_$i\uE001',
        '${block.openTag}${nested.single}${block.closeTag}',
      );
    }
  }

  static String _extractCollapses(
    String input,
    String Function(String, String, String) replace,
  ) {
    final matches = _collapseTokenRegex.allMatches(input);
    if (matches.isEmpty) return input;

    final outerBuffer = StringBuffer();
    var cursor = 0;
    var depth = 0;
    var blockStart = 0;
    var bodyStart = 0;
    var openTag = '';

    for (final m in matches) {
      final token = m.group(0)!;
      final isClose = token.startsWith('[/');
      if (!isClose) {
        if (depth == 0) {
          outerBuffer.write(input.substring(cursor, m.start));
          blockStart = m.start;
          bodyStart = m.end;
          openTag = token;
        }
        depth++;
      } else if (depth > 0) {
        depth--;
        if (depth == 0) {
          outerBuffer.write(
            replace(openTag, input.substring(bodyStart, m.start), token),
          );
          cursor = m.end;
        }
      }
    }

    if (depth > 0) {
      // 未闭合的折叠块不拆出，保持原样参与外层解析。
      outerBuffer.write(input.substring(blockStart));
    } else {
      outerBuffer.write(input.substring(cursor));
    }

    return outerBuffer.toString();
  }

  static String _replaceDice(String input, DiceContext context) {
    return input.replaceAllMapped(_diceRegex, (m) {
      final expr = m.group(1) ?? '';
      final result = DiceRoller.roll(expr, context);
      return "<nga_dice original='${_escapeHtmlAttribute(result.original)}' "
          "expanded='${_escapeHtmlAttribute(result.expanded)}' "
          "total='${_escapeHtmlAttribute(result.total)}'"
          "${result.isError ? " error='true'" : ''}></nga_dice>";
    });
  }
}

class _EmoticonParser implements Parser {
  static EmoticonLookup? _lookup;

  EmoticonLookup? _ensureLookup() {
    if (_lookup != null) return _lookup;
    final groups = _loadGroupsSafely();
    if (groups == null) return null;
    return _lookup = EmoticonLookup(groups);
  }

  List<EmoticonGroup>? _loadGroupsSafely() {
    try {
      return Data().emoticonRepository.getEmoticonGroups();
    } catch (_) {
      return null;
    }
  }

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    return _ensureLookup()?.replace(content) ?? content;
  }
}

/// 把 `[s:...]` 表情代码替换为 `<nga_emoticon>`，规则对齐网页版
/// `js_bbscode_core.js`：匹配 `[s:内容]`（内容 1～10 个字符），按 `:` 拆成
/// 「分组代码:表情名」；没有 `:` 或分组代码为空（如 `[s::37]`）时属于默认分组。
/// 找不到的表情保留原文。
@visibleForTesting
class EmoticonLookup {
  EmoticonLookup(List<EmoticonGroup> groups) {
    for (final group in groups) {
      for (final emoticon in group.expressionList) {
        final body = emoticon.content.substring(3, emoticon.content.length - 1);
        final (code, name) = _split(body);
        (_htmlByGroup[code] ??= {})[name] =
            "<nga_emoticon src='${emoticon.url}' "
            "height='${emoticon.height.round()}' "
            "descent='${emoticon.descent.round()}'></nga_emoticon>";
      }
    }
  }

  static final _tagRegex = RegExp(r'\[s:(.{1,10}?)\]');

  /// 分组代码（默认分组为空串）→ 表情名 → HTML。
  final _htmlByGroup = <String, Map<String, String>>{};

  String replace(String content) {
    if (!content.contains('[s:')) return content;
    return content.replaceAllMapped(_tagRegex, (m) {
      final (code, name) = _split(m[1]!);
      return _htmlByGroup[code]?[name] ?? m[0]!;
    });
  }

  static (String, String) _split(String body) {
    final parts = body.split(':');
    return parts.length == 1 ? ('', body) : (parts[0], parts[1]);
  }
}

class _DictionaryParser implements Parser {
  _DictionaryParser(this._codeBlocks);

  final _CodeBlocks _codeBlocks;

  static final _dictionaryRegex = RegExp(
    r'\[dict\]\[([^\]\r\n]+)\]([\s\S]*?)\[/dict\]',
    caseSensitive: false,
  );

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[/')) return content;

    final matches = _dictionaryRegex.allMatches(content).toList();
    if (matches.isEmpty) return content;

    final definitions = <String, String>{};
    for (final match in matches) {
      final term = (match.group(1) ?? '').trim();
      final definition = (match.group(2) ?? '').trim();
      if (term.isNotEmpty && definition.isNotEmpty) {
        definitions.putIfAbsent(term, () => definition);
      }
    }

    return content.replaceAllMapped(_dictionaryRegex, (match) {
      final term = (match.group(1) ?? '').trim();
      if (term.isEmpty) return '';

      final definition = definitions[term];
      if (definition == null) return _escapeHtmlText(term);
      // 注释存进属性，点开后会再当作 HTML 解析一次，占位符要先还原再整体转义。
      final definitionHtml = _restoreMarks(_codeBlocks.restore(definition));

      return "<nga_dict term='${_escapeHtmlAttribute(term)}' "
          "definition='${_escapeHtmlAttribute(definitionHtml)}'>"
          "${_escapeHtmlText(term)}</nga_dict>";
    });
  }
}

class _UnsupportedTagFallbackParser implements Parser {
  /// 此时其他标签已转成 HTML，匹配范围不能跨过 `<` / `>`，否则会把 HTML 当成文字
  /// 转义；用户输入的 `<` / `>` 是占位符，不受影响。标签名后面只能是 `=`、`,`
  /// 或空白，`[NGA常用代码]`、`[a/b]` 是普通文字。
  static final _ubbTagRegex = RegExp(
    r'\[/?([a-zA-Z_][a-zA-Z0-9_]*)(?:[=,\s][^\[\]<>]*)?\]',
  );
  static const _knownTags = <String>{
    'album',
    'align',
    'attach',
    'b',
    'code',
    'collapse',
    'color',
    'crypt',
    'del',
    'dice',
    'dict',
    'fid',
    'flash',
    'font',
    'h',
    'headline',
    'hltxt',
    'i',
    'iframe',
    'img',
    'l',
    'lessernuke',
    'list',
    'media',
    'pid',
    'quote',
    'r',
    'randomblock',
    'size',
    'stid',
    'sub',
    'sup',
    'table',
    'tbody',
    'td',
    'tid',
    'tr',
    'u',
    'uid',
    'upup',
    'url',
  };

  /// 带数字后缀的已知标签：`[td20]`、`[img0]`、`[lessernuke1]`。
  static final _numberedTagRegex = RegExp(r'^(?:td|img|lessernuke)\d+$');

  @override
  String parse(String? content) {
    if (content == null || content.isEmpty) return '';
    if (!content.contains('[')) return content;
    return content.replaceAllMapped(_ubbTagRegex, (match) {
      final rawTag = match.group(0) ?? '';
      final tag = (match.group(1) ?? '').toLowerCase();
      if (_knownTags.contains(tag) || _numberedTagRegex.hasMatch(tag)) {
        return rawTag;
      }
      // 任务列表的 `[x]` 是普通文字，与 `[ ]` 显示一致。
      if (rawTag.toLowerCase() == '[x]') return rawTag;
      return "<span class='ubb-unknown'>${_escapeHtmlText(rawTag)}</span>";
    });
  }
}

/// 用户输入的 `<` / `>`（服务端转义为 `&lt;` / `&gt;`）在解析期间的占位符，
/// 避免解码后与 `<br/>` 等真正的 HTML 标签混淆，最后由 [_restoreMarks] 还原。
const _ltMark = '\uE002';
const _gtMark = '\uE003';

/// 解码后仍形如 `&lt;` 的内容是用户写的文字，用占位符代替其中的 `&`，
/// 避免渲染时被当成 HTML 实体再解码一次。
const _ampMark = '\uE004';
final _escapedAngleRegex = RegExp(
  r'&(?:(lt|#0*60|#x0*3c)|gt|#0*62|#x0*3e);',
  caseSensitive: false,
);

final _literalEntityRegex = RegExp(
  r'&(?=(?:#\d+|#x[0-9a-f]+|[a-z][a-z0-9]*);)',
  caseSensitive: false,
);

String _decodeContent(String content) {
  if (!content.contains('&')) return content;
  return code_utils
      .unescapeHtml(
        content.replaceAllMapped(
          _escapedAngleRegex,
          (m) => m.group(1) != null ? _ltMark : _gtMark,
        ),
      )
      .replaceAll(_literalEntityRegex, _ampMark);
}

/// 把占位符还原为转义后的 HTML 文字。
String _restoreMarks(String html) => html
    .replaceAll(_ltMark, '&lt;')
    .replaceAll(_gtMark, '&gt;')
    .replaceAll(_ampMark, '&amp;');

/// 把占位符换回用户输入的真实字符，用于拼 URL 等不经过 HTML 的场合。
String _unmark(String text) => text
    .replaceAll(_ltMark, '<')
    .replaceAll(_gtMark, '>')
    .replaceAll(_ampMark, '&');

String _escapeHtmlText(String text) {
  return text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}

/// 转义属性值，规则与 [_escapeUbbText] 相同。
String _escapeHtmlAttribute(String text) => _escapeUbbText(text);

/// 方括号一并转义，避免被后续解析器当成 UBB 标签。
String _escapeUbbText(String text) {
  return _escapeHtmlText(text)
      .replaceAll('[', '&#91;')
      .replaceAll(']', '&#93;');
}
