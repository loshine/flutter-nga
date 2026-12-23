import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

class BlockInfoData {
  final List<String> blockUserList;
  final List<String> blockWordList;

  BlockInfoData(this.blockUserList, this.blockWordList);

  factory BlockInfoData.fromJson(Map map) {
    if (!map.containsKey("0")) {
      throw const FormatException('屏蔽名单响应缺少 "0" 字段');
    }
    final raw = map["0"];
    final String data;
    if (raw is String) {
      if (raw.trim().isEmpty) {
        data = "";
      } else if (raw.startsWith("1\n")) {
        data = raw;
      } else {
        throw const FormatException('屏蔽名单响应内容格式异常');
      }
    } else if (raw == null || raw == false || raw == 0) {
      data = "";
    } else {
      throw FormatException('屏蔽名单响应格式异常: ${raw.runtimeType}');
    }
    final userList = <String>[];
    final wordList = <String>[];
    // 1 代表有屏蔽信息
    if (data.startsWith("1\n")) {
      // 第一个 \n 后是屏蔽词
      final wordsAndUsers = data.substring("1\n".length);
      // 第二个 \n 后是屏蔽用户
      final secondGapIndex = wordsAndUsers.indexOf("\n");
      // 如果没有第二个 \n
      if (secondGapIndex < 0) {
        wordList.addAll(_splitItems(wordsAndUsers));
      } else {
        wordList.addAll(
          _splitItems(wordsAndUsers.substring(0, secondGapIndex)),
        );
        userList.addAll(
          _splitItems(wordsAndUsers.substring(secondGapIndex + 1)),
        );
      }
    }
    return BlockInfoData(userList, wordList);
  }

  /// 拆分条目并还原 Emoji 等被转义的字符，否则无法与标题、用户名匹配。
  static Iterable<String> _splitItems(String text) =>
      text.split(" ").where((e) => e != "").map(code_utils.unescapeHtml);

  String toData() {
    final data = StringBuffer();
    if (blockWordList.isNotEmpty || blockUserList.isNotEmpty) {
      data.write("1\n");
      if (blockWordList.isNotEmpty) {
        data.write(blockWordList.reduce((value, e) => "$value $e"));
      }
      if (blockUserList.isNotEmpty) {
        data.write("\n");
        data.write(blockUserList.reduce((value, e) => "$value $e"));
      }
    }
    return data.toString();
  }
}

/// 屏蔽名单匹配规则，与展示无关，列表与详情共用
///
/// 服务端名单中的用户条目可能是用户名、uid 或「uid/用户名」，最后一种与网页版一样
/// 只按 uid 比对（用户改名后仍有效）；关键词对标题与正文做子串匹配。
class BlockMatcher {
  BlockMatcher({
    required Iterable<String> users,
    required Iterable<String> words,
  }) : _users = users
           .map((e) => _userKey(e.trim()))
           .where((e) => e.isNotEmpty)
           .toSet(),
       _words = words.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  static final _uidWithName = RegExp(r'^(\d+)/.+$');

  static String _userKey(String entry) =>
      _uidWithName.firstMatch(entry)?.group(1) ?? entry;

  final Set<String> _users;
  final List<String> _words;

  bool get isEmpty => _users.isEmpty && _words.isEmpty;

  /// [uid] 可能是 int（普通用户）或 String（匿名用户），统一按字符串比对
  bool matchesUser({Object? uid, String? username}) {
    if (uid != null && _users.contains(uid.toString())) return true;
    return username != null && _users.contains(username);
  }

  bool matchesText(String? text) {
    if (text == null || text.isEmpty) return false;
    return _words.any(text.contains);
  }

  bool matchesTopic(Topic topic) {
    return matchesUser(uid: topic.authorId, username: topic.author) ||
        matchesText(topic.unescapedSubject);
  }

  /// [username] 来自楼层对应的 User，Reply 本身只有 authorId
  bool matchesReply(Reply reply, {String? username}) {
    return matchesUser(uid: reply.authorId, username: username) ||
        matchesText(code_utils.unescapeHtml(reply.subject)) ||
        matchesText(code_utils.unescapeHtml(reply.content));
  }
}
