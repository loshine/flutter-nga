import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

/// NGA 网页版 `read.php` 返回明确错误页（含 `<!--msgcodestart-->` /
/// `<!--msginfostart-->`）时抛出的异常。
class TopicWebErrorException implements Exception {
  const TopicWebErrorException({required this.code, required this.message});

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 独立解析 NGA 网页版 `read.php` HTML，组装为 [TopicDetailData]。
///
/// 用作 JSON 接口（`__output=8` / `__output=11` / `lite=js`）均因风控或截断
/// 解析失败时的最终兜底通道。
class TopicWebHtmlParser {
  /// NGA 网页版错误/提示页共用标记正则。
  static final msgCodePattern = RegExp(
    r'<!--msgcodestart-->\s*(-?\d+)\s*<!--msgcodeend-->',
    caseSensitive: false,
  );
  static final msgInfoPattern = RegExp(
    r'<!--msginfostart-->([\s\S]*?)<!--msginfoend-->',
    caseSensitive: false,
  );
  static final htmlCommentOrTagPattern = RegExp(r'<!--[\s\S]*?-->|<[^>]+>');

  static final _brTagPattern = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final _whitespacePattern = RegExp(r'\s+');
  static final _currentFidPattern = RegExp(r'__CURRENT_FID\s*=\s*(-?\d+)');
  static final _currentTidPattern = RegExp(r'__CURRENT_TID\s*=\s*(\d+)');
  static final _currentPagePattern = RegExp(r'__CURRENT_PAGE\s*=\s*(\d+)');
  static final _pageObjectPattern = RegExp(r'var\s+__PAGE\s*=\s*\{');
  static final _setDefaultPattern = RegExp(
    r'commonui\.postArg\.setDefault\s*\(',
  );
  static final _userInfoPattern = RegExp(r'commonui\.userInfo\.setAll\s*\(');
  static final _postProcPattern = RegExp(r'commonui\.postArg\.proc\s*\(');
  static final _alertInfoPattern = RegExp(r'commonui\.loadAlertInfo\s*\(');
  static final _attachLoadPattern = RegExp(r'ubbcode\.attach\.load\s*\(');
  static final _titleSuffixPattern = RegExp(r'\s+NGA玩家社区\s*$');
  static final _unquotedKeyPattern = RegExp(r'([{,]\s*)([a-zA-Z0-9_$]+)(\s*:)');

  /// 将 `read.php` 网页 HTML 解析为 [TopicDetailData]。
  ///
  /// - 若页面是 NGA 明确错误提示页，抛出 [TopicWebErrorException]。
  /// - 若页面缺少必要的帖子结构（如防爬跳转页或截断 HTML），抛出 [FormatException]。
  static TopicDetailData parse(
    String html, {
    int? requestedPage,
    int? authorid,
  }) {
    final webError = _detectWebError(html);
    if (webError != null) {
      throw webError;
    }

    // 先校验内联楼层元数据，避免在防爬页或截断 HTML 上浪费全量 DOM 构建。
    final procEntries = _parsePostProcs(html);
    if (procEntries.isEmpty) {
      throw const FormatException('网页版帖子缺少楼层元数据');
    }

    final pageMeta = _parsePageMeta(html);
    final defaults = _parsePostDefaults(html);
    final usersPayload = _parseUsersPayload(html);
    final document = html_parser.parse(html);

    final fid = defaults?.fid ?? pageMeta.fid;
    final tid = defaults?.tid ?? pageMeta.tid;
    final actualPage = pageMeta.page;
    final pageOverflow =
        requestedPage != null &&
        actualPage != null &&
        actualPage < requestedPage;

    // 单遍遍历 DOM 构建 ID 索引，避免在楼层/贴条循环中重复 O(N) 全树查找。
    final domIndex = _buildDomIndex(document);
    final hotReplyPids = _extractHotReplyPids(
      domIndex.elementsById['hightlight_for_0'],
      procEntries,
    );

    final replyMap = <String, Reply>{};
    if (!pageOverflow) {
      final alerts = _parseAlertInfos(html);
      final attachmentsByKey = _parseAttachments(html);
      final commentIdsByFloor = _extractCommentIdsByFloor(
        domIndex.commentContainersByFloor,
      );
      final allCommentIds = <String>{
        for (final ids in commentIdsByFloor.values) ...ids,
      };
      final procByKey = <String, _PostProcMeta>{
        for (final entry in procEntries) entry.key: entry,
      };

      var index = 0;
      for (final proc in procEntries) {
        final floor = int.tryParse(proc.key);
        if (floor == null || allCommentIds.contains(proc.key)) {
          continue;
        }
        final contentEl = domIndex.elementsById['postcontent${proc.key}'];
        final subjectEl = domIndex.elementsById['postsubject${proc.key}'];
        final dateEl = domIndex.elementsById['postdate${proc.key}'];
        if (contentEl == null && subjectEl == null && dateEl == null) {
          continue;
        }

        final comments = <Reply>[];
        for (final commentKey in commentIdsByFloor[proc.key] ?? const []) {
          final commentReply = _buildCommentReply(
            elementsById: domIndex.elementsById,
            commentKey: commentKey,
            proc: procByKey[commentKey],
            fid: fid,
            tid: tid,
          );
          if (commentReply != null) {
            comments.add(commentReply);
          }
        }

        replyMap['$index'] = Reply(
          content: _normalizePostHtml(contentEl?.innerHtml ?? ''),
          alterInfo: alerts[proc.key],
          tid: tid,
          score: proc.score,
          score2: proc.score2,
          postDate: dateEl?.text.trim(),
          authorId: proc.authorId,
          subject: _cleanText(subjectEl?.text ?? ''),
          type: proc.type,
          fid: fid,
          pid: proc.pid,
          recommend: proc.recommend,
          lou: floor,
          contentLength: proc.contentLength,
          postDateTimestamp: proc.timestamp,
          commentList: comments,
          attachmentList: attachmentsByKey['postattach${proc.key}'] ?? const [],
        );
        index++;
      }
    }

    if (!pageOverflow && replyMap.isEmpty) {
      throw const FormatException('网页版帖子未解析到有效楼层内容');
    }

    final firstReply = replyMap['0'];
    final mainPost =
        (firstReply?.lou == 0 && (authorid == null || firstReply?.pid == 0))
        ? firstReply
        : null;
    final topicAuthorId = defaults?.authorId ?? mainPost?.authorId;
    final topicAuthorName = topicAuthorId != null
        ? usersPayload.users['$topicAuthorId']?.username
        : null;
    final subject = _extractTopicSubject(document, mainPost);
    final rowsPerPage =
        (pageMeta.rowsPerPage != null && pageMeta.rowsPerPage! > 0)
        ? pageMeta.rowsPerPage!
        : 20;
    final totalRows = _resolveTotalRows(
      defaults: defaults,
      pageMeta: pageMeta,
      rowsPerPage: rowsPerPage,
      replyCount: replyMap.length,
      requestedPage: requestedPage,
      authorid: authorid,
      pageOverflow: pageOverflow,
    );

    final topic = Topic(
      tid: tid,
      fid: fid,
      authorId: topicAuthorId,
      author: topicAuthorName,
      subject: subject,
      postDate: firstReply?.postDateTimestamp,
      lastPost: defaults?.lastPostTimestamp ?? firstReply?.postDateTimestamp,
      replies: defaults?.replies ?? (totalRows > 0 ? totalRows - 1 : 0),
    );

    return TopicDetailData(
      userList: usersPayload.users,
      replyList: replyMap,
      groupList: usersPayload.groups,
      medalList: usersPayload.medals,
      reputationList: usersPayload.reputations,
      rows: totalRows,
      currentRows: replyMap.length,
      replyPageRows: rowsPerPage,
      topic: topic,
      hotReplies: hotReplyPids,
    );
  }

  static _DomIndex _buildDomIndex(dom.Document document) {
    final elementsById = <String, dom.Element>{};
    final commentContainersByFloor = <String, dom.Element>{};

    void visit(dom.Node node) {
      for (final child in node.nodes) {
        if (child is dom.Element) {
          final id = child.id;
          if (id.isNotEmpty) {
            elementsById.putIfAbsent(id, () => child);
            if (id.startsWith('comment_for_')) {
              final floorKey = id.substring('comment_for_'.length);
              if (floorKey.isNotEmpty) {
                commentContainersByFloor.putIfAbsent(floorKey, () => child);
              }
            }
          }
          if (child.nodes.isNotEmpty) {
            visit(child);
          }
        }
      }
    }

    visit(document);
    return _DomIndex(
      elementsById: elementsById,
      commentContainersByFloor: commentContainersByFloor,
    );
  }

  static TopicWebErrorException? _detectWebError(String html) {
    final codeMatch = msgCodePattern.firstMatch(html);
    if (codeMatch == null) return null;
    final code = codeMatch.group(1)?.trim() ?? '';
    if (code.isEmpty) return null;

    for (final match in msgInfoPattern.allMatches(html)) {
      final raw = match.group(1) ?? '';
      final cleaned = _cleanText(raw.replaceAll(htmlCommentOrTagPattern, ' '));
      if (cleaned.isNotEmpty) {
        return TopicWebErrorException(code: code, message: cleaned);
      }
    }
    return null;
  }

  static _PageMeta _parsePageMeta(String html) {
    final fid = _firstInt(_currentFidPattern, html);
    final tid = _firstInt(_currentTidPattern, html);
    var page = _firstInt(_currentPagePattern, html);
    int? rowsPerPage;
    int? totalPages;

    final pageMatch = _pageObjectPattern.firstMatch(html);
    if (pageMatch != null) {
      final braceIndex = html.indexOf('{', pageMatch.start);
      final block = _extractBalancedBlock(html, braceIndex, '{', '}');
      if (block != null) {
        final decoded = _tryDecodeJsObject(block);
        if (decoded is Map) {
          totalPages = asJsonInt(decoded['1']) ?? totalPages;
          page = asJsonInt(decoded['2']) ?? page;
          rowsPerPage = asJsonInt(decoded['3']) ?? rowsPerPage;
        }
      }
    }

    return _PageMeta(
      fid: fid,
      tid: tid,
      page: page,
      totalPages: totalPages,
      rowsPerPage: rowsPerPage,
    );
  }

  static _PostDefaults? _parsePostDefaults(String html) {
    final match = _setDefaultPattern.firstMatch(html);
    if (match == null) return null;
    final args = _extractCallArgs(html, match.start);
    if (args == null || args.length < 4) return null;

    // 按 NGA js_read.js 签名固定位置取值：
    // setDefault(fid, stid, tid, tAid, ..., tReplies[11], tLastTime[12], thisPagePosts[13])
    return _PostDefaults(
      fid: _parseJsInt(args[0]),
      tid: _parseJsInt(args[2]),
      authorId: _parseJsInt(args[3]),
      replies: args.length > 11 ? _parseJsInt(args[11]) : null,
      lastPostTimestamp: args.length > 12 ? _parseJsInt(args[12]) : null,
    );
  }

  static TopicUsersPayload _parseUsersPayload(String html) {
    final match = _userInfoPattern.firstMatch(html);
    if (match == null) return const TopicUsersPayload();

    // 直接跳过 `(` 后的空白定位 `{`，避免对整段用户 JSON 做二次扫描与复制。
    final openParen = html.indexOf('(', match.start);
    if (openParen < 0) return const TopicUsersPayload();
    var cursor = openParen + 1;
    while (cursor < html.length && html.codeUnitAt(cursor) <= 0x20) {
      cursor++;
    }
    if (cursor >= html.length || html.codeUnitAt(cursor) != 0x7B) {
      return const TopicUsersPayload();
    }

    final objectBlock = _extractBalancedBlock(html, cursor, '{', '}');
    if (objectBlock == null) return const TopicUsersPayload();

    final decoded = _tryDecodeJsObject(objectBlock);
    if (decoded is! Map) return const TopicUsersPayload();

    final rawMap = decoded is Map<String, dynamic>
        ? decoded
        : Map<String, dynamic>.from(decoded);
    return TopicUsersPayload.fromJson(
      rawMap,
      pathPrefix: 'web.__U',
      lenient: true,
    );
  }

  static List<_PostProcMeta> _parsePostProcs(String html) {
    final result = <_PostProcMeta>[];
    for (final args in _allCallArgs(html, _postProcPattern)) {
      if (args.length < 16) continue;

      final key = _decodeJsStringOrRaw(args[0]);
      if (key.isEmpty) continue;

      final scoreRaw = _decodeJsStringOrRaw(args[15]);
      final scoreParts = scoreRaw.split(',');
      final recommend = scoreParts.isNotEmpty
          ? int.tryParse(scoreParts[0].trim())
          : null;
      final score = scoreParts.length > 1
          ? (int.tryParse(scoreParts[1].trim()) ?? 0)
          : 0;
      final score2 = scoreParts.length > 2
          ? int.tryParse(scoreParts[2].trim())
          : null;

      result.add(
        _PostProcMeta(
          key: key,
          pid: _parseJsInt(args[10]),
          type: _parseJsInt(args[11]),
          authorId: _parseJsInt(args[13]),
          timestamp: _parseJsInt(args[14]),
          recommend: recommend,
          score: score,
          score2: score2,
          contentLength: args.length > 16 ? _parseJsInt(args[16]) : null,
        ),
      );
    }
    return result;
  }

  static Map<String, String> _parseAlertInfos(String html) {
    final result = <String, String>{};
    for (final args in _allCallArgs(html, _alertInfoPattern)) {
      if (args.length < 2) continue;
      final info = _decodeJsStringOrRaw(args[0]).trim();
      final target = _decodeJsStringOrRaw(args[1]).trim();
      if (info.isEmpty || !target.startsWith('alertc')) continue;
      final key = target.substring('alertc'.length);
      if (key.isNotEmpty) {
        result[key] = info;
      }
    }
    return result;
  }

  static Map<String, List<Attachment>> _parseAttachments(String html) {
    final result = <String, List<Attachment>>{};
    for (final args in _allCallArgs(html, _attachLoadPattern)) {
      if (args.length < 3) continue;

      final containerId = _decodeJsStringOrRaw(args[0]).trim();
      if (containerId.isEmpty) continue;

      final rawItems = _tryDecodeJsObject(args[2]);
      if (rawItems is! List) continue;

      final attachments = <Attachment>[];
      for (final item in rawItems) {
        if (item is! Map) continue;
        final map = item is Map<String, dynamic>
            ? item
            : Map<String, dynamic>.from(item);
        attachments.add(Attachment.fromJson(map));
      }
      if (attachments.isNotEmpty) {
        result[containerId] = attachments;
      }
    }
    return result;
  }

  static List<int> _extractHotReplyPids(
    dom.Element? highlight,
    List<_PostProcMeta> procs,
  ) {
    final pids = <int>[];
    final seen = <int>{};

    if (highlight != null) {
      for (final el in highlight.querySelectorAll('[id^="postcomment__"]')) {
        final suffix = el.id.substring('postcomment__'.length);
        final pid = int.tryParse(suffix);
        if (pid != null && seen.add(pid)) {
          pids.add(pid);
        }
      }
    }

    if (pids.isEmpty) {
      for (final proc in procs) {
        if (proc.key.startsWith('__')) {
          final pid = proc.pid ?? int.tryParse(proc.key.substring(2));
          if (pid != null && seen.add(pid)) {
            pids.add(pid);
          }
        }
      }
    }

    return pids;
  }

  static Map<String, List<String>> _extractCommentIdsByFloor(
    Map<String, dom.Element> containersByFloor,
  ) {
    final result = <String, List<String>>{};
    for (final entry in containersByFloor.entries) {
      final commentKeys = <String>[];
      for (final el in entry.value.querySelectorAll('[id^="postcomment"]')) {
        final id = el.id;
        if (id.startsWith('postcommentcontainer') ||
            id.startsWith('postcommentsubject') ||
            id.startsWith('postcommentcontentandsubject')) {
          continue;
        }
        final suffix = id.substring('postcomment'.length);
        if (suffix.isNotEmpty && !suffix.startsWith('__')) {
          commentKeys.add(suffix);
        }
      }
      if (commentKeys.isNotEmpty) {
        result[entry.key] = commentKeys;
      }
    }
    return result;
  }

  static Reply? _buildCommentReply({
    required Map<String, dom.Element> elementsById,
    required String commentKey,
    required _PostProcMeta? proc,
    required int? fid,
    required int? tid,
  }) {
    final contentEl = elementsById['postcomment$commentKey'];
    if (contentEl == null) return null;
    final subjectEl = elementsById['postcommentsubject$commentKey'];
    final infoEl = elementsById['commentInfo$commentKey'];
    final dateEl = infoEl?.querySelector('span[title="reply time"]');

    return Reply(
      content: _normalizePostHtml(contentEl.innerHtml),
      tid: tid,
      fid: fid,
      pid: proc?.pid,
      authorId: proc?.authorId,
      score: proc?.score ?? 0,
      score2: proc?.score2,
      recommend: proc?.recommend,
      type: proc?.type,
      postDate: dateEl?.text.trim(),
      postDateTimestamp: proc?.timestamp,
      subject: _cleanText(subjectEl?.text ?? ''),
      commentList: const [],
      attachmentList: const [],
    );
  }

  static String _extractTopicSubject(dom.Document document, Reply? firstReply) {
    final fromFirst = firstReply?.subject?.trim() ?? '';
    if (fromFirst.isNotEmpty) return fromFirst;

    final h1Link = document.querySelector('.nav h1 a')?.text.trim() ?? '';
    if (h1Link.isNotEmpty) return _cleanText(h1Link);

    final h1 = document.querySelector('h1')?.text.trim() ?? '';
    if (h1.isNotEmpty) return _cleanText(h1);

    final title = document.querySelector('title')?.text.trim() ?? '';
    if (title.isNotEmpty) {
      return _cleanText(title.replaceFirst(_titleSuffixPattern, ''));
    }
    return '';
  }

  static int _resolveTotalRows({
    required _PostDefaults? defaults,
    required _PageMeta pageMeta,
    required int rowsPerPage,
    required int replyCount,
    required int? requestedPage,
    required int? authorid,
    required bool pageOverflow,
  }) {
    // 单楼查看（read.php?pid=...）仅返回当前楼层
    if (requestedPage == null && replyCount == 1) {
      return 1;
    }

    final actualPage = pageMeta.page ?? requestedPage ?? 1;
    final totalPages = pageMeta.totalPages;

    if (authorid != null) {
      // 只看他模式下 defaults.replies 仍是全帖总回复数，不能用于计算该作者的页数
      if (totalPages != null && totalPages > 0) {
        if (!pageOverflow && actualPage == totalPages && replyCount > 0) {
          return (totalPages - 1) * rowsPerPage + replyCount;
        }
        return totalPages * rowsPerPage;
      }
      // 服务端已明确回退到更小页码（越界），直接收敛到 actualPage，不再推测后续空白页
      if (pageOverflow) {
        return (actualPage > 0 ? actualPage : 1) * rowsPerPage;
      }
      if (totalPages != null && totalPages < 0) {
        // 对齐 NGA commonui.pageBtn：max < 0 表示至少还有 -max 页
        return (actualPage - totalPages) * rowsPerPage;
      }
      // totalPages == 0 或缺失时：若本页已满，保留下一页探测入口；否则当前页即末页
      if (replyCount >= rowsPerPage) {
        return (actualPage + 1) * rowsPerPage;
      }
      if (replyCount > 0) {
        return (actualPage > 1 ? (actualPage - 1) * rowsPerPage : 0) +
            replyCount;
      }
      return (actualPage > 0 ? actualPage : 1) * rowsPerPage;
    }

    final defaultTotalRows =
        (defaults?.replies != null && defaults!.replies! >= 0)
        ? defaults.replies! + 1
        : null;
    if (totalPages != null && totalPages > 0) {
      if (defaultTotalRows != null &&
          (defaultTotalRows / rowsPerPage).ceil() == totalPages) {
        return defaultTotalRows;
      }
      if (!pageOverflow && actualPage == totalPages && replyCount > 0) {
        return (totalPages - 1) * rowsPerPage + replyCount;
      }
      return totalPages * rowsPerPage;
    }
    if (defaultTotalRows != null) {
      return defaultTotalRows;
    }
    return replyCount;
  }

  static String _normalizePostHtml(String innerHtml) {
    return innerHtml.replaceAll(_brTagPattern, '<br/>').trim();
  }

  static String _cleanText(String raw) {
    if (raw.isEmpty) return '';
    return code_utils
        .unescapeHtml(raw)
        .replaceAll(_whitespacePattern, ' ')
        .trim();
  }

  static int? _firstInt(RegExp pattern, String source) {
    final match = pattern.firstMatch(source);
    return match == null ? null : int.tryParse(match.group(1) ?? '');
  }

  static int? _parseJsInt(String token) {
    final decoded = _decodeJsStringOrRaw(token).trim();
    if (decoded.isEmpty || decoded == 'null' || decoded == 'undefined') {
      return null;
    }
    return int.tryParse(decoded);
  }

  static Iterable<List<String>> _allCallArgs(
    String source,
    RegExp pattern,
  ) sync* {
    for (final match in pattern.allMatches(source)) {
      final args = _extractCallArgs(source, match.start);
      if (args != null) {
        yield args;
      }
    }
  }

  static List<String>? _extractCallArgs(String source, int matchStart) {
    final openParen = source.indexOf('(', matchStart);
    if (openParen < 0) return null;
    final block = _extractBalancedBlock(source, openParen, '(', ')');
    if (block == null || block.length < 2) return null;
    return _splitJsArgs(block.substring(1, block.length - 1));
  }

  /// 从 [startIndex] 处的开括号开始，扫描与之匹配的闭括号，自动跳过字符串字面量。
  static String? _extractBalancedBlock(
    String source,
    int startIndex,
    String openChar,
    String closeChar,
  ) {
    if (startIndex < 0 || startIndex >= source.length) return null;
    final openCode = openChar.codeUnitAt(0);
    final closeCode = closeChar.codeUnitAt(0);
    if (source.codeUnitAt(startIndex) != openCode) return null;

    var depth = 0;
    int? quoteCode;
    var escaped = false;

    for (var i = startIndex; i < source.length; i++) {
      final code = source.codeUnitAt(i);
      if (quoteCode != null) {
        if (escaped) {
          escaped = false;
        } else if (code == 0x5C) {
          escaped = true;
        } else if (code == quoteCode) {
          quoteCode = null;
        }
        continue;
      }

      if (code == 0x22 || code == 0x27) {
        quoteCode = code;
      } else if (code == openCode) {
        depth++;
      } else if (code == closeCode) {
        depth--;
        if (depth == 0) {
          return source.substring(startIndex, i + 1);
        }
      }
    }
    return null;
  }

  /// 按顶层逗号切分 JS 调用参数，忽略嵌套括号和引号内的逗号。
  static List<String> _splitJsArgs(String input) {
    final args = <String>[];
    var start = 0;
    var parenDepth = 0;
    var bracketDepth = 0;
    var braceDepth = 0;
    int? quoteCode;
    var escaped = false;

    for (var i = 0; i < input.length; i++) {
      final code = input.codeUnitAt(i);
      if (quoteCode != null) {
        if (escaped) {
          escaped = false;
        } else if (code == 0x5C) {
          escaped = true;
        } else if (code == quoteCode) {
          quoteCode = null;
        }
        continue;
      }

      if (code == 0x22 || code == 0x27) {
        quoteCode = code;
      } else if (code == 0x28) {
        parenDepth++;
      } else if (code == 0x29) {
        if (parenDepth > 0) parenDepth--;
      } else if (code == 0x5B) {
        bracketDepth++;
      } else if (code == 0x5D) {
        if (bracketDepth > 0) bracketDepth--;
      } else if (code == 0x7B) {
        braceDepth++;
      } else if (code == 0x7D) {
        if (braceDepth > 0) braceDepth--;
      } else if (code == 0x2C &&
          parenDepth == 0 &&
          bracketDepth == 0 &&
          braceDepth == 0) {
        args.add(input.substring(start, i).trim());
        start = i + 1;
      }
    }

    final tail = input.substring(start).trim();
    if (tail.isNotEmpty || args.isNotEmpty) {
      args.add(tail);
    }
    return args;
  }

  static String _decodeJsStringOrRaw(String token) {
    final trimmed = token.trim();
    if (trimmed.length >= 2) {
      final first = trimmed.codeUnitAt(0);
      final last = trimmed.codeUnitAt(trimmed.length - 1);
      if ((first == 0x27 && last == 0x27) || (first == 0x22 && last == 0x22)) {
        return _unescapeJsString(trimmed.substring(1, trimmed.length - 1));
      }
    }
    return trimmed;
  }

  static String _unescapeJsString(String raw) {
    if (!raw.contains(r'\')) return raw;

    final buffer = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final code = raw.codeUnitAt(i);
      if (code != 0x5C || i + 1 >= raw.length) {
        buffer.writeCharCode(code);
        continue;
      }
      final next = raw[++i];
      switch (next) {
        case 'n':
          buffer.write('\n');
        case 'r':
          buffer.write('\r');
        case 't':
          buffer.write('\t');
        case 'b':
          buffer.write('\b');
        case 'f':
          buffer.write('\f');
        case r'\':
          buffer.write(r'\');
        case "'":
          buffer.write("'");
        case '"':
          buffer.write('"');
        case '/':
          buffer.write('/');
        case 'u':
          if (i + 4 < raw.length) {
            final hex = raw.substring(i + 1, i + 5);
            final parsed = int.tryParse(hex, radix: 16);
            if (parsed != null) {
              buffer.writeCharCode(parsed);
              i += 4;
              break;
            }
          }
          buffer.write(r'\u');
        case 'x':
          if (i + 2 < raw.length) {
            final hex = raw.substring(i + 1, i + 3);
            final parsed = int.tryParse(hex, radix: 16);
            if (parsed != null) {
              buffer.writeCharCode(parsed);
              i += 2;
              break;
            }
          }
          buffer.write(r'\x');
        default:
          buffer.write(next);
      }
    }
    return buffer.toString();
  }

  /// 尝试将标准 JSON 或 NGA 内联 JS 对象/数组字面量解析为 Dart 对象。
  static dynamic _tryDecodeJsObject(String raw) {
    final sanitized = code_utils.sanitizeJsonControlChars(raw.trim());
    try {
      return json.decode(sanitized);
    } catch (_) {
      final normalized = _normalizeJsLiteralToJson(sanitized);
      try {
        return json.decode(normalized);
      } catch (_) {
        return null;
      }
    }
  }

  /// 将包含单引号字符串和无引号键名的简单 JS 字面量转换为标准 JSON。
  static String _normalizeJsLiteralToJson(String source) {
    final out = StringBuffer();
    final outside = StringBuffer();

    void flushOutside() {
      if (outside.isEmpty) return;
      final fixed = outside.toString().replaceAllMapped(
        _unquotedKeyPattern,
        (m) => '${m.group(1)}"${m.group(2)}"${m.group(3)}',
      );
      out.write(fixed);
      outside.clear();
    }

    var i = 0;
    while (i < source.length) {
      final code = source.codeUnitAt(i);
      if (code == 0x22) {
        flushOutside();
        out.write('"');
        i++;
        var escaped = false;
        while (i < source.length) {
          final c = source.codeUnitAt(i);
          out.writeCharCode(c);
          if (escaped) {
            escaped = false;
          } else if (c == 0x5C) {
            escaped = true;
          } else if (c == 0x22) {
            i++;
            break;
          }
          i++;
        }
      } else if (code == 0x27) {
        flushOutside();
        out.write('"');
        i++;
        var escaped = false;
        while (i < source.length) {
          final c = source.codeUnitAt(i);
          if (escaped) {
            escaped = false;
            if (c == 0x27) {
              out.write("'");
            } else if (c == 0x22 ||
                c == 0x5C ||
                c == 0x2F ||
                c == 0x62 ||
                c == 0x66 ||
                c == 0x6E ||
                c == 0x72 ||
                c == 0x74 ||
                c == 0x75) {
              out.write(r'\');
              out.writeCharCode(c);
            } else if (c == 0x78) {
              out.write(r'\\x');
            } else {
              out.writeCharCode(c);
            }
          } else if (c == 0x5C) {
            escaped = true;
          } else if (c == 0x27) {
            i++;
            break;
          } else if (c == 0x22) {
            out.write(r'\"');
          } else if (c == 0x0A) {
            out.write(r'\n');
          } else if (c == 0x0D) {
            out.write(r'\r');
          } else if (c == 0x09) {
            out.write(r'\t');
          } else {
            out.writeCharCode(c);
          }
          i++;
        }
        out.write('"');
      } else {
        outside.writeCharCode(code);
        i++;
      }
    }
    flushOutside();
    return out.toString();
  }
}

class _DomIndex {
  const _DomIndex({
    required this.elementsById,
    required this.commentContainersByFloor,
  });

  final Map<String, dom.Element> elementsById;
  final Map<String, dom.Element> commentContainersByFloor;
}

class _PageMeta {
  const _PageMeta({
    this.fid,
    this.tid,
    this.page,
    this.totalPages,
    this.rowsPerPage,
  });

  final int? fid;
  final int? tid;
  final int? page;
  final int? totalPages;
  final int? rowsPerPage;
}

class _PostDefaults {
  const _PostDefaults({
    this.fid,
    this.tid,
    this.authorId,
    this.replies,
    this.lastPostTimestamp,
  });

  final int? fid;
  final int? tid;
  final int? authorId;
  final int? replies;
  final int? lastPostTimestamp;
}

class _PostProcMeta {
  const _PostProcMeta({
    required this.key,
    this.pid,
    this.type,
    this.authorId,
    this.timestamp,
    this.recommend,
    this.score = 0,
    this.score2,
    this.contentLength,
  });

  final String key;
  final int? pid;
  final int? type;
  final int? authorId;
  final int? timestamp;
  final int? recommend;
  final int score;
  final int? score2;
  final int? contentLength;
}
