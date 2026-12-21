import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

/// 本地楼层书签（按 `pid > 0` 唯一存储，点击可直达单楼页或定位原帖）。
class ReplyBookmark {
  const ReplyBookmark({
    required this.pid,
    required this.tid,
    this.fid,
    this.lou,
    required this.subject,
    this.author,
    this.excerpt = '',
    required this.createdAt,
  });

  final int pid;
  final int tid;
  final int? fid;
  final int? lou;
  final String subject;
  final String? author;

  /// 纯文本楼层正文摘要，方便在书签列表中快速辨认内容。
  final String excerpt;

  /// 收藏时间戳（毫秒）。
  final int createdAt;

  static final RegExp _quoteBlockPattern = RegExp(
    r'\[quote\][\s\S]*?\[/quote\]',
    caseSensitive: false,
  );
  static final RegExp _replyToPattern = RegExp(
    r'\[b\]Reply to[\s\S]*?\[/b\]',
    caseSensitive: false,
  );
  static final RegExp _mediaTagPattern = RegExp(
    r'\[(img|attach|audio|video|flash)\][\s\S]*?\[/\1\]',
    caseSensitive: false,
  );
  static final RegExp _ubbTagPattern = RegExp(r'\[/?[a-zA-Z0-9_:*=,#./ -]+\]');
  static final RegExp _htmlTagPattern = RegExp(r'<[^>]+>');
  static final RegExp _whitespacePattern = RegExp(r'\s+');

  /// 从原始 UBB/HTML 回复正文提取单行可读纯文本摘要。
  static String buildExcerpt(String? rawContent, {int maxLength = 90}) {
    if (rawContent == null || rawContent.isEmpty) return '';
    var text = code_utils.unescapeHtml(rawContent);
    text = text.replaceAll(_quoteBlockPattern, ' ');
    text = text.replaceAll(_replyToPattern, ' ');
    text = text.replaceAll(_mediaTagPattern, ' ');
    text = text.replaceAll(_htmlTagPattern, ' ');
    text = text.replaceAll(_ubbTagPattern, '');
    text = text.replaceAll(_whitespacePattern, ' ').trim();
    if (text.length <= maxLength) return text;
    return '${text.substring(0, maxLength)}…';
  }

  Map<String, dynamic> toJson() {
    return {
      'pid': pid,
      'tid': tid,
      'fid': fid,
      'lou': lou,
      'subject': subject,
      'author': author,
      'excerpt': excerpt,
      'createdAt': createdAt,
    };
  }

  factory ReplyBookmark.fromJson(int pid, Map map) {
    final parsedLou = asJsonInt(map['lou']);
    return ReplyBookmark(
      pid: asJsonInt(map['pid']) ?? pid,
      tid: asJsonInt(map['tid']) ?? 0,
      fid: asJsonInt(map['fid']),
      lou: parsedLou != null && parsedLou >= 0 ? parsedLou : null,
      subject: map['subject']?.toString() ?? '',
      author: map['author']?.toString(),
      excerpt: map['excerpt']?.toString() ?? '',
      createdAt: asJsonInt(map['createdAt']) ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReplyBookmark &&
          other.pid == pid &&
          other.tid == tid &&
          other.fid == fid &&
          other.lou == lou &&
          other.subject == subject &&
          other.author == author &&
          other.excerpt == excerpt &&
          other.createdAt == createdAt;

  @override
  int get hashCode =>
      Object.hash(pid, tid, fid, lou, subject, author, excerpt, createdAt);
}
