import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/route.dart';

/// 解析后的 NGA 站内 / 应用链接目标。
sealed class NgaLinkTarget {
  const NgaLinkTarget();

  /// 打开对应页面或弹窗。
  void open(BuildContext context);
}

/// 帖子详情链接（`read.php?tid=...`、`read.php?tid=...&pid=...` 或 `read.php?pid=...&to=1`），
/// 支持透传只看某人、目标页码、目标楼层及 `onlyPost` 单条回复模式。
final class TopicLinkTarget extends NgaLinkTarget {
  const TopicLinkTarget({
    this.tid,
    this.authorid,
    this.page,
    this.pid,
    this.onlyPost = false,
  }) : assert(tid != null || pid != null);

  final int? tid;
  final int? authorid;
  final int? page;
  final int? pid;
  final bool onlyPost;

  String toRouteLocation() {
    final params = <String, String>{
      if (tid != null) 'tid': '$tid',
      if (authorid != null) 'authorid': '$authorid',
      // 保留显式 page=1，避免「明确打开第 1 页」的链接被自动续读劫持到深页；带 pid 的
      // 链接不会续读，去掉 page=1 才能向服务端查询该回复真实所在的页。
      if (page != null && (page! > 1 || pid == null)) 'page': '$page',
      if (pid != null) 'pid': '$pid',
      if (onlyPost && pid != null) 'onlyPost': '1',
    };
    return Uri(path: Routes.TOPIC_DETAIL, queryParameters: params).toString();
  }

  @override
  void open(BuildContext context) {
    Routes.navigateTo(context, toRouteLocation());
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicLinkTarget &&
          other.tid == tid &&
          other.authorid == authorid &&
          other.page == page &&
          other.pid == pid &&
          other.onlyPost == onlyPost;

  @override
  int get hashCode => Object.hash(tid, authorid, page, pid, onlyPost);

  @override
  String toString() =>
      'TopicLinkTarget(tid: $tid, authorid: $authorid, page: $page, pid: $pid, onlyPost: $onlyPost)';
}

/// 单楼层回复链接（`read.php?pid=...` 或 `read.php?searchpost=1&pid=...`）。
final class ReplyLinkTarget extends NgaLinkTarget {
  const ReplyLinkTarget({required this.pid, this.tid});

  final int pid;
  final int? tid;

  @override
  void open(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => ReplyDetailDialog(pid: pid, tid: tid),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyLinkTarget && other.pid == pid && other.tid == tid;

  @override
  int get hashCode => Object.hash(pid, tid);

  @override
  String toString() => 'ReplyLinkTarget(pid: $pid, tid: $tid)';
}

/// 版面 / 合集链接（`thread.php?fid=...` / `thread.php?stid=...`）。
final class ForumLinkTarget extends NgaLinkTarget {
  const ForumLinkTarget({required this.id, required this.isStid});

  final int id;
  final bool isStid;

  String toRouteLocation() {
    final name = '${isStid ? '合集' : '版面'} $id';
    return Uri(
      path: Routes.FORUM_DETAIL,
      queryParameters: {'fid': '$id', 'name': name, 'type': isStid ? '1' : '0'},
    ).toString();
  }

  @override
  void open(BuildContext context) {
    Routes.navigateTo(context, toRouteLocation());
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ForumLinkTarget && other.id == id && other.isStid == isStid;

  @override
  int get hashCode => Object.hash(id, isStid);

  @override
  String toString() => 'ForumLinkTarget(id: $id, isStid: $isStid)';
}

/// 帖子搜索链接（`thread.php?key=...&fid=...`）。
final class SearchTopicLinkTarget extends NgaLinkTarget {
  const SearchTopicLinkTarget({
    required this.keyword,
    this.fid,
    this.content = false,
  });

  final String keyword;
  final int? fid;
  final bool content;

  String toRouteLocation() {
    return Uri(
      path: Routes.SEARCH_TOPIC_LIST,
      queryParameters: {
        'keyword': keyword,
        if (fid != null) 'fid': '$fid',
        if (content) 'content': '1',
      },
    ).toString();
  }

  @override
  void open(BuildContext context) {
    Routes.navigateTo(context, toRouteLocation());
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchTopicLinkTarget &&
          other.keyword == keyword &&
          other.fid == fid &&
          other.content == content;

  @override
  int get hashCode => Object.hash(keyword, fid, content);

  @override
  String toString() =>
      'SearchTopicLinkTarget(keyword: $keyword, fid: $fid, content: $content)';
}

/// 用户主页链接（`nuke.php?func=ucp&uid=...` / `nuke.php?func=ucp&username=...`）。
final class UserLinkTarget extends NgaLinkTarget {
  const UserLinkTarget({this.uid, this.username})
    : assert(uid != null || (username != null && username != ''));

  final int? uid;
  final String? username;

  String toRouteLocation() {
    if (uid != null) {
      return Uri(
        path: Routes.USER,
        queryParameters: {'uid': '$uid'},
      ).toString();
    }
    return Uri(
      path: Routes.USER,
      queryParameters: {'name': username!},
    ).toString();
  }

  @override
  void open(BuildContext context) {
    Routes.navigateTo(context, toRouteLocation());
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserLinkTarget && other.uid == uid && other.username == username;

  @override
  int get hashCode => Object.hash(uid, username);

  @override
  String toString() => 'UserLinkTarget(uid: $uid, username: $username)';
}

/// 统一的 NGA 链接解析器，同时服务站内超链接点击与系统应用链接（Deep Link）。
abstract final class NgaLinkParser {
  /// 解析 [rawLink] 为站内目标；不匹配或非 NGA 链接时返回 `null`。
  ///
  /// - [allowRelative] 为 `true` 时允许无主机名的相对链接（如帖子正文里的 `read.php?tid=1`）；
  ///   处理外部 Deep Link 时应传 `false`。
  /// - [extraAllowedHost] 可传入用户自定义服务器地址的 host，使其同样被识别为站内链接。
  static NgaLinkTarget? parse(
    String? rawLink, {
    bool allowRelative = true,
    String? extraAllowedHost,
    ReplyOpenMode replyOpenMode = ReplyOpenMode.locateInTopic,
  }) {
    final trimmed = rawLink?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;

    // 帖子正文中偶有未转义的 &amp;，先归一为 & 再交给 Uri 解析。
    final normalized = trimmed.replaceAll('&amp;', '&');
    final uri = Uri.tryParse(normalized);
    if (uri == null) return null;

    if (!_isAllowedOrigin(
      uri,
      allowRelative: allowRelative,
      extraAllowedHost: extraAllowedHost,
    )) {
      return null;
    }

    final path = _normalizePath(uri.path);
    final params = _parseQueryParameters(uri.query);

    return switch (path) {
      'read.php' => _parseRead(params, replyOpenMode: replyOpenMode),
      'thread.php' => _parseThread(params),
      'nuke.php' => _parseNuke(params),
      _ => null,
    };
  }

  static bool _isAllowedOrigin(
    Uri uri, {
    required bool allowRelative,
    String? extraAllowedHost,
  }) {
    if (uri.hasScheme) {
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') return false;
      return _isAllowedHost(uri.host, extraAllowedHost: extraAllowedHost);
    }
    if (uri.hasAuthority) {
      return _isAllowedHost(uri.host, extraAllowedHost: extraAllowedHost);
    }
    return allowRelative;
  }

  static bool _isAllowedHost(String host, {String? extraAllowedHost}) {
    return isAllowedNgaHost(host, extraAllowedHost: extraAllowedHost);
  }

  static String _normalizePath(String path) {
    var result = path.trim().toLowerCase();
    while (result.startsWith('/')) {
      result = result.substring(1);
    }
    return result;
  }

  static NgaLinkTarget? _parseRead(
    Map<String, String> params, {
    required ReplyOpenMode replyOpenMode,
  }) {
    final tid = _parsePositiveInt(params['tid']);
    final pid = _parsePositiveInt(params['pid']);
    final authorid = _parsePositiveInt(params['authorid']);
    final page = _parsePositiveInt(params['page']);
    final searchPost = params['searchpost'] == '1';
    final jumpToPost = params['to'] == '1';

    if (pid != null && jumpToPost) {
      return TopicLinkTarget(tid: tid, page: page, pid: pid);
    }
    if (pid != null && (searchPost || tid == null)) {
      return ReplyLinkTarget(pid: pid, tid: tid);
    }
    if (tid != null) {
      final targetPid = authorid == null ? pid : null;
      return TopicLinkTarget(
        tid: tid,
        authorid: authorid,
        page: page,
        pid: targetPid,
        onlyPost:
            targetPid != null &&
            page == null &&
            replyOpenMode == ReplyOpenMode.singleReply,
      );
    }
    return null;
  }

  static NgaLinkTarget? _parseThread(Map<String, String> params) {
    final key = params['key']?.trim();
    final fid = int.tryParse(params['fid'] ?? '');
    if (key != null && key.isNotEmpty) {
      return SearchTopicLinkTarget(
        keyword: key,
        fid: fid,
        content: params['content'] == '1',
      );
    }
    final stid = int.tryParse(params['stid'] ?? '');
    if (stid != null) {
      return ForumLinkTarget(id: stid, isStid: true);
    }
    if (fid != null) {
      return ForumLinkTarget(id: fid, isStid: false);
    }
    return null;
  }

  static NgaLinkTarget? _parseNuke(Map<String, String> params) {
    if (params['func']?.toLowerCase() != 'ucp') return null;
    final uid = _parsePositiveInt(params['uid']);
    if (uid != null) {
      return UserLinkTarget(uid: uid);
    }
    final username = params['username']?.trim();
    if (username != null && username.isNotEmpty) {
      return UserLinkTarget(username: username);
    }
    return null;
  }

  static int? _parsePositiveInt(String? value) {
    if (value == null || value.isEmpty) return null;
    final parsed = int.tryParse(value);
    if (parsed == null || parsed <= 0) return null;
    return parsed;
  }

  /// 兼容 UTF-8 与 GBK 百分号编码的 query 解析（不抛 [FormatException]）。
  static Map<String, String> _parseQueryParameters(String rawQuery) {
    if (rawQuery.isEmpty) return const {};
    final result = <String, String>{};
    for (final pair in rawQuery.split('&')) {
      if (pair.isEmpty) continue;
      final index = pair.indexOf('=');
      final rawKey = index == -1 ? pair : pair.substring(0, index);
      final rawValue = index == -1 ? '' : pair.substring(index + 1);
      final key = _decodeComponent(rawKey).toLowerCase();
      if (key.isEmpty) continue;
      result[key] = _decodeComponent(rawValue);
    }
    return result;
  }

  static String _decodeComponent(String value) {
    if (!value.contains('%') && !value.contains('+')) return value;
    try {
      return Uri.decodeQueryComponent(value);
    } on FormatException {
      return code_utils.urlDecode(value);
    }
  }
}
