import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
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
  static final _msgCodePattern = RegExp(
    r'<!--msgcodestart-->([\s\S]*?)<!--msgcodeend-->',
    caseSensitive: false,
  );
  static final _msgInfoPattern = RegExp(
    r'<!--msginfostart-->([\s\S]*?)<!--msginfoend-->',
    caseSensitive: false,
  );
  static final _htmlTagPattern = RegExp(r'<!--[\s\S]*?-->|<[^>]+>');
  static final _brTagPattern = RegExp(r'<br\s*/?>', caseSensitive: false);
  static final _currentFidPattern = RegExp(r'__CURRENT_FID\s*=\s*(-?\d+)');
  static final _currentTidPattern = RegExp(r'__CURRENT_TID\s*=\s*(\d+)');
  static final _currentPagePattern = RegExp(r'__CURRENT_PAGE\s*=\s*(\d+)');
  static final _currentPagePostsPattern = RegExp(
    r'__CURRENT_PAGE_POSTS\s*=\s*(\d+)',
  );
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
  static TopicDetailData parse(String html, {int? requestedPage}) {
    final webError = _detectWebError(html);
    if (webError != null) {
      throw webError;
    }

    final document = html_parser.parse(html);
    final procEntries = _parsePostProcs(html);
    if (procEntries.isEmpty) {
      throw const FormatException('网页版帖子缺少楼层元数据');
    }

    final pageMeta = _parsePageMeta(html);
    final defaults = _parsePostDefaults(html);
    final alerts = _parseAlertInfos(html);
    final attachmentsByKey = _parseAttachments(html);
    final usersPayload = _parseUsersPayload(html);

    final fid = defaults?.fid ?? pageMeta.fid;
    final tid = defaults?.tid ?? pageMeta.tid;
    final actualPage = pageMeta.page;
    final pageOverflow =
        requestedPage != null &&
        actualPage != null &&
        actualPage < requestedPage;

    final hotReplyPids = _extractHotReplyPids(document, procEntries);
    final commentIdsByFloor = _extractCommentIdsByFloor(document);
    final allCommentIds = <String>{
      for (final ids in commentIdsByFloor.values) ...ids,
    };

    final procByKey = <String, _PostProcMeta>{
      for (final entry in procEntries) entry.key: entry,
    };

    final replyMap = <String, Reply>{};
    if (!pageOverflow) {
      var index = 0;
      for (final proc in procEntries) {
        final floor = int.tryParse(proc.key);
        if (floor == null || allCommentIds.contains(proc.key)) {
          continue;
        }
        final contentEl = document.getElementById('postcontent${proc.key}');
        final subjectEl = document.getElementById('postsubject${proc.key}');
        final dateEl = document.getElementById('postdate${proc.key}');
        if (contentEl == null && subjectEl == null && dateEl == null) {
          continue;
        }

        final comments = <Reply>[];
        for (final commentKey in commentIdsByFloor[proc.key] ?? const []) {
          final commentReply = _buildCommentReply(
            document: document,
            commentKey: commentKey,
            proc: procByKey[commentKey],
            fid: fid,
            tid: tid,
          );
          if (commentReply != null) {
            comments.add(commentReply);
          }
        }

        final reply = Reply(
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
        replyMap['$index'] = reply;
        index++;
      }
    }

    if (!pageOverflow && replyMap.isEmpty) {
      throw const FormatException('网页版帖子未解析到有效楼层内容');
    }

    final firstReply = replyMap['0'];
    final topicAuthorId = defaults?.authorId ?? firstReply?.authorId;
    final topicAuthorName = topicAuthorId != null
        ? usersPayload.users['$topicAuthorId']?.username
        : null;
    final subject = _extractTopicSubject(document, firstReply);
    final rowsPerPage =
        (defaults?.rowsPerPage != null && defaults!.rowsPerPage! > 0)
        ? defaults.rowsPerPage!
        : (pageMeta.rowsPerPage != null && pageMeta.rowsPerPage! > 0)
        ? pageMeta.rowsPerPage!
        : 20;
    final totalRows = _resolveTotalRows(
      defaults: defaults,
      pageMeta: pageMeta,
      rowsPerPage: rowsPerPage,
      replyCount: replyMap.length,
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

  static TopicWebErrorException? _detectWebError(String html) {
    final codeMatch = _msgCodePattern.firstMatch(html);
    if (codeMatch == null) return null;
    final code = codeMatch.group(1)?.trim() ?? '';
    if (code.isEmpty) return null;

    for (final match in _msgInfoPattern.allMatches(html)) {
      final raw = match.group(1) ?? '';
      final cleaned = _cleanText(raw.replaceAll(_htmlTagPattern, ' '));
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
    var rowsPerPage = _firstInt(_currentPagePostsPattern, html);
    int? totalPages;

    final pageMatch = _pageObjectPattern.firstMatch(html);
    if (pageMatch != null) {
      final braceIndex = html.indexOf('{', pageMatch.start);
      final block = _extractBalancedBlock(html, braceIndex, '{', '}');
      if (block != null) {
        final decoded = _tryDecodeJsObject(block);
        if (decoded is Map) {
          totalPages = _asInt(decoded['1']) ?? totalPages;
          page = _asInt(decoded['2']) ?? page;
          rowsPerPage = _asInt(decoded['3']) ?? rowsPerPage;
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
    final openParen = html.indexOf('(', match.start);
    final block = _extractBalancedBlock(html, openParen, '(', ')');
    if (block == null || block.length < 2) return null;

    final args = _splitJsArgs(block.substring(1, block.length - 1));
    if (args.length < 7) return null;

    return _PostDefaults(
      fid: _parseJsInt(args[0]),
      tid: _parseJsInt(args[2]),
      authorId: _parseJsInt(args[3]),
      replies: _parseJsInt(args[args.length - 3]),
      lastPostTimestamp: _parseJsInt(args[args.length - 2]),
      rowsPerPage: _parseJsInt(args[args.length - 1]),
    );
  }

  static _UsersPayload _parseUsersPayload(String html) {
    final match = _userInfoPattern.firstMatch(html);
    if (match == null) return const _UsersPayload();

    final openParen = html.indexOf('(', match.start);
    final block = _extractBalancedBlock(html, openParen, '(', ')');
    if (block == null) return const _UsersPayload();

    final openBrace = block.indexOf('{');
    if (openBrace < 0) return const _UsersPayload();
    final objectBlock = _extractBalancedBlock(block, openBrace, '{', '}');
    if (objectBlock == null) return const _UsersPayload();

    final decoded = _tryDecodeJsObject(objectBlock);
    if (decoded is! Map) return const _UsersPayload();

    final rawMap = Map<String, dynamic>.from(decoded);
    final users = <String, User>{};
    final groups = <String, Group>{};
    final medals = <String, Medal>{};
    final reputations = <String, Reputation>{};

    for (final entry in rawMap.entries) {
      final uidKey = int.tryParse(entry.key);
      if (uidKey == null) {
        if (entry.key == '__GROUPS') {
          final map = asJsonIndexedMapOrNull(entry.value, 'web.__U.__GROUPS');
          map?.forEach((k, v) {
            if (v is Map || v is List) {
              groups[k] = Group.fromJson(
                asJsonIndexedMap(v, 'web.__U.__GROUPS.$k'),
              );
            }
          });
        } else if (entry.key == '__MEDALS') {
          final map = asJsonIndexedMapOrNull(entry.value, 'web.__U.__MEDALS');
          map?.forEach((k, v) {
            if (v is Map || v is List) {
              medals[k] = Medal.fromJson(
                asJsonIndexedMap(v, 'web.__U.__MEDALS.$k'),
              );
            }
          });
        } else if (entry.key == '__REPUTATIONS') {
          final map = asJsonIndexedMapOrNull(
            entry.value,
            'web.__U.__REPUTATIONS',
          );
          map?.forEach((k, v) {
            if (v is Map || v is List) {
              reputations[k] = Reputation.fromJson(
                asJsonIndexedMap(v, 'web.__U.__REPUTATIONS.$k'),
              );
            }
          });
        }
      } else if (entry.value is Map) {
        final user = User.fromJson(Map<String, dynamic>.from(entry.value));
        if (user.uid != uidKey) {
          user.uid = uidKey;
        }
        users[entry.key] = user;
      }
    }

    return _UsersPayload(
      users: users,
      groups: groups,
      medals: medals,
      reputations: reputations,
    );
  }

  static List<_PostProcMeta> _parsePostProcs(String html) {
    final result = <_PostProcMeta>[];
    for (final match in _postProcPattern.allMatches(html)) {
      final openParen = html.indexOf('(', match.start);
      final block = _extractBalancedBlock(html, openParen, '(', ')');
      if (block == null || block.length < 2) continue;

      final args = _splitJsArgs(block.substring(1, block.length - 1));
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
    for (final match in _alertInfoPattern.allMatches(html)) {
      final openParen = html.indexOf('(', match.start);
      final block = _extractBalancedBlock(html, openParen, '(', ')');
      if (block == null || block.length < 2) continue;
      final args = _splitJsArgs(block.substring(1, block.length - 1));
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
    for (final match in _attachLoadPattern.allMatches(html)) {
      final openParen = html.indexOf('(', match.start);
      final block = _extractBalancedBlock(html, openParen, '(', ')');
      if (block == null || block.length < 2) continue;
      final args = _splitJsArgs(block.substring(1, block.length - 1));
      if (args.length < 3) continue;

      final containerId = _decodeJsStringOrRaw(args[0]).trim();
      if (containerId.isEmpty) continue;

      final rawItems = _tryDecodeJsObject(args[2]);
      if (rawItems is! List) continue;

      final attachments = <Attachment>[];
      for (final item in rawItems) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final attachUrl =
            map['attachurl']?.toString() ?? map['url']?.toString();
        final name = map['name']?.toString();
        String? path = map['path']?.toString();
        if ((path == null || path.isEmpty) && attachUrl != null) {
          final slashIndex = attachUrl.lastIndexOf('/');
          if (slashIndex > 0) {
            path = attachUrl.substring(0, slashIndex);
          }
        }
        String? ext = map['ext']?.toString();
        if ((ext == null || ext.isEmpty) && name != null) {
          final dotIndex = name.lastIndexOf('.');
          if (dotIndex > 0 && dotIndex + 1 < name.length) {
            ext = name.substring(dotIndex + 1);
          }
        }
        attachments.add(
          Attachment(
            attachUrl: attachUrl,
            size: _asInt(map['size']),
            type: map['type']?.toString(),
            urlUtf8OrgName: map['url_utf8_org_name']?.toString(),
            dscp: map['dscp']?.toString(),
            path: path,
            name: name,
            ext: ext,
            thumb: map['thumb'],
          ),
        );
      }
      if (attachments.isNotEmpty) {
        result[containerId] = attachments;
      }
    }
    return result;
  }

  static List<int> _extractHotReplyPids(
    dom.Document document,
    List<_PostProcMeta> procs,
  ) {
    final pids = <int>[];
    final seen = <int>{};

    final highlight = document.getElementById('hightlight_for_0');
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
    dom.Document document,
  ) {
    final result = <String, List<String>>{};
    for (final container in document.querySelectorAll('[id^="comment_for_"]')) {
      final floorKey = container.id.substring('comment_for_'.length);
      if (floorKey.isEmpty) continue;
      final commentKeys = <String>[];
      for (final el in container.querySelectorAll('[id^="postcomment"]')) {
        final id = el.id;
        if (!id.startsWith('postcomment') ||
            id.startsWith('postcommentcontainer') ||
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
        result[floorKey] = commentKeys;
      }
    }
    return result;
  }

  static Reply? _buildCommentReply({
    required dom.Document document,
    required String commentKey,
    required _PostProcMeta? proc,
    required int? fid,
    required int? tid,
  }) {
    final contentEl = document.getElementById('postcomment$commentKey');
    if (contentEl == null) return null;
    final subjectEl = document.getElementById('postcommentsubject$commentKey');
    final infoEl = document.getElementById('commentInfo$commentKey');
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
  }) {
    if (defaults?.replies != null && defaults!.replies! >= 0) {
      // 单楼查看（read.php?pid=...）时 rowsPerPage 为 1，仅返回当前楼层
      if (rowsPerPage == 1 && replyCount == 1) {
        return 1;
      }
      return defaults.replies! + 1;
    }
    if (pageMeta.totalPages != null && pageMeta.totalPages! > 0) {
      return pageMeta.totalPages! * rowsPerPage;
    }
    return replyCount;
  }

  static String _normalizePostHtml(String innerHtml) {
    return innerHtml.replaceAll(_brTagPattern, '<br/>').trim();
  }

  static String _cleanText(String raw) {
    return code_utils.unescapeHtml(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int? _firstInt(RegExp pattern, String source) {
    final match = pattern.firstMatch(source);
    return match == null ? null : int.tryParse(match.group(1) ?? '');
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static int? _parseJsInt(String token) {
    final decoded = _decodeJsStringOrRaw(token).trim();
    if (decoded.isEmpty || decoded == 'null' || decoded == 'undefined') {
      return null;
    }
    return int.tryParse(decoded);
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
    final buffer = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch != r'\' || i + 1 >= raw.length) {
        buffer.write(ch);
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
            final code = int.tryParse(hex, radix: 16);
            if (code != null) {
              buffer.writeCharCode(code);
              i += 4;
              break;
            }
          }
          buffer.write(r'\u');
        case 'x':
          if (i + 2 < raw.length) {
            final hex = raw.substring(i + 1, i + 3);
            final code = int.tryParse(hex, radix: 16);
            if (code != null) {
              buffer.writeCharCode(code);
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
    this.rowsPerPage,
  });

  final int? fid;
  final int? tid;
  final int? authorId;
  final int? replies;
  final int? lastPostTimestamp;
  final int? rowsPerPage;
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

class _UsersPayload {
  const _UsersPayload({
    this.users = const {},
    this.groups = const {},
    this.medals = const {},
    this.reputations = const {},
  });

  final Map<String, User> users;
  final Map<String, Group> groups;
  final Map<String, Medal> medals;
  final Map<String, Reputation> reputations;
}
