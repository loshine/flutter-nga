import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/json_cast.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

class TopicListData {
  const TopicListData({
    this.global,
    required this.forum,
    required this.rows,
    required this.topicList,
    required this.currentRows,
    required this.topicRows,
    required this.rRows,
  });

  final dynamic global;
  final ForumInfo forum;
  final int? rows;
  final Map<String, Topic> topicList;
  final int currentRows;
  final int topicRows;
  final int rRows;

  factory TopicListData.fromJson(Map<String, dynamic> map, int? page) {
    if (!map.containsKey("__T") &&
        !map.containsKey("__F") &&
        !map.containsKey("__ROWS") &&
        !map.containsKey("__T__ROWS")) {
      throw const FormatException('主题列表响应缺少主题与分页字段');
    }
    final forumMap =
        asJsonIndexedMapOrNull(map["__F"], 'TopicListData.__F') ?? {};
    final forum = ForumInfo.fromJson(forumMap);
    final topicMap =
        asJsonIndexedMapOrNull(map["__T"], 'TopicListData.__T') ?? {};
    Map<String, Topic> tempMap = {};
    for (MapEntry<String, dynamic> entry in topicMap.entries) {
      if (entry.value is! Map) continue;
      final topicJson = Map<String, dynamic>.from(
        asJsonMap(entry.value, 'TopicListData.__T.${entry.key}'),
      );
      if (asJsonInt(topicJson["tid"]) == null) continue;
      if (asJsonInt(topicJson["fid"]) == null && forum.fid != null) {
        topicJson["fid"] = forum.fid;
      }
      topicJson["page"] = page;
      tempMap[entry.key] = Topic.fromJson(topicJson);
    }
    final parsedTopicRows = asJsonInt(map["__T__ROWS_PAGE"]);
    final parsedRRows = asJsonInt(map["__R__ROWS_PAGE"]);
    return TopicListData(
      global: map["__GLOBAL"],
      forum: forum,
      rows: asJsonInt(map["__ROWS"]),
      topicList: tempMap,
      currentRows: asJsonInt(map["__T__ROWS"]) ?? tempMap.length,
      topicRows: (parsedTopicRows != null && parsedTopicRows > 0)
          ? parsedTopicRows
          : 35,
      rRows: (parsedRRows != null && parsedRRows > 0) ? parsedRRows : 20,
    );
  }

  int get maxPage {
    final total = rows;
    if (total == null || total <= 0 || topicRows <= 0) return 1;
    return total ~/ topicRows + (total % topicRows != 0 ? 1 : 0);
  }
}

class Topic {
  const Topic({
    this.tid,
    this.fid,
    this.tpcurl,
    this.quoteFrom,
    this.quoteTo,
    this.author,
    this.subject,
    this.icon,
    this.postDate,
    this.lastPoster,
    this.lastPost,
    this.lastModify,
    this.recommend,
    this.authorId,
    this.type,
    this.replies,
    this.topicMisc,
    this.page,
    this.parent,
    this.reply,
    this.backgroundImageUrl,
  }) : _parsedMiscStyle = null,
       _unescapedSubject = null;

  const Topic._(
    this._parsedMiscStyle,
    this._unescapedSubject, {
    this.tid,
    this.fid,
    this.tpcurl,
    this.quoteFrom,
    this.quoteTo,
    this.author,
    this.subject,
    this.icon,
    this.postDate,
    this.lastPoster,
    this.lastPost,
    this.lastModify,
    this.recommend,
    this.authorId,
    this.type,
    this.replies,
    this.topicMisc,
    this.page,
    this.parent,
    this.reply,
    this.backgroundImageUrl,
  });

  final int? tid;
  final int? fid;
  final String? tpcurl;
  final dynamic quoteFrom;
  final String? quoteTo;
  final String? author;
  final dynamic authorId; // 匿名时为 String，非匿名时为 Int
  final String? subject;
  final int? icon;
  final int? postDate;
  final String? lastPoster; // 也可能匿名
  final int? lastPost;
  final int? lastModify;
  final int? recommend;
  final int? type;
  final int? replies;
  final String? topicMisc;
  final int? page; // 用于记录是收藏的第几页

  final TopicParent? parent;
  final TopicReply? reply;

  /// 列表行的背景图地址，只有版主为主题开启「带图」时才有。
  final String? backgroundImageUrl;
  final TopicMiscStyle? _parsedMiscStyle;
  final String? _unescapedSubject;

  factory Topic.fromJson(Map<String, dynamic> map) {
    final topicMisc = map["topic_misc"]?.toString();
    final subject = map["subject"]?.toString() ?? "";
    final rawReply = map["__P"];
    final reply = rawReply is Map
        ? TopicReply.fromJson(asJsonMap(rawReply, 'Topic.__P'))
        : null;
    final miscStyle = TopicMiscStyle.parse(topicMisc);
    return Topic._(
      miscStyle,
      code_utils.unescapeHtml(subject),
      tid: asJsonInt(map["tid"]),
      fid: asJsonInt(map["fid"]),
      tpcurl: map["tpcurl"]?.toString(),
      quoteFrom: map["quote_from"],
      quoteTo: map["quote_to"]?.toString(),
      // 有一些不正常数据是 int 类型
      author: map["author"]?.toString(),
      // 写 PHP 的都没有一点数据类型的意识么？
      authorId: map["authorid"],
      subject: subject,
      icon: asJsonInt(map["icon"]),
      postDate: asJsonInt(map["postdate"]),
      lastPoster: map["lastposter"]?.toString(),
      lastPost: asJsonInt(map["lastpost"]),
      lastModify: asJsonInt(map["lastmodify"]),
      recommend: asJsonInt(map["recommend"]),
      type: asJsonInt(map["type"]),
      replies: asJsonInt(map["replies"]),
      topicMisc: topicMisc,
      page: asJsonInt(map["page"]),
      parent: TopicParent.parse(map["parent"]),
      reply: reply,
      backgroundImageUrl: miscStyle.hasBackgroundImage
          ? _firstImageAttachmentUrl(map["attachs"])
          : null,
    );
  }

  static final _imageExtension = RegExp(
    r'\.(?:gif|jpe?g|png|bmp|webp)$',
    caseSensitive: false,
  );

  static String? _firstImageAttachmentUrl(dynamic attachs) {
    if (attachs is! Map && attachs is! List) return null;
    for (final attach in asJsonIndexedMap(attachs, 'Topic.attachs').values) {
      if (attach is! Map) continue;
      final path = asJsonText(attach['attachurl']);
      if (_imageExtension.hasMatch(path)) return '$ngaAttachmentBase/$path';
    }
    return null;
  }

  bool hasAttachment() {
    return (type ?? 0) & TOPIC_MASK_TYPE_ATTACHMENT ==
        TOPIC_MASK_TYPE_ATTACHMENT;
  }

  bool isAssemble() {
    return (type ?? 0) & TOPIC_MASK_TYPE_ASSEMBLE == TOPIC_MASK_TYPE_ASSEMBLE;
  }

  bool locked() {
    return (type ?? 0) & TOPIC_MASK_TYPE_LOCK == TOPIC_MASK_TYPE_LOCK;
  }

  TopicMiscStyle get miscStyle =>
      _parsedMiscStyle ?? TopicMiscStyle.parse(topicMisc);

  /// 反转义 HTML 实体后的标题；`Topic.fromJson` 已预解码，避免筛选与列表绘制重复解析。
  String get unescapedSubject =>
      _unescapedSubject ?? code_utils.unescapeHtml(subject);

  /// 点击时生成浏览历史
  TopicHistory createHistory() {
    return TopicHistory(
      tid: tid!,
      fid: fid!,
      subject: subject ?? '',
      author: author,
      type: type,
      topicMisc: topicMisc,
      topicParentName: parent?.name,
      time: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class TopicParent {
  const TopicParent(this.name);

  final String? name;

  factory TopicParent.fromJson(Map<String, dynamic> map) {
    return TopicParent(map["2"]?.toString());
  }

  /// NGA 的 parent 可能是 `{"2": "名称"}`，也可能是空字符串或名称本身。
  static TopicParent? parse(dynamic value) {
    if (value == null || value == '') return null;
    if (value is String) return TopicParent(value);
    if (value is Map) {
      return TopicParent.fromJson(asJsonMap(value, 'Topic.parent'));
    }
    logJsonTypeMismatch('Topic.parent', value);
    return null;
  }
}

class ForumInfo {
  const ForumInfo({this.topForumId, this.fid, this.subForums});

  final int? topForumId;
  final int? fid;
  final List<ChildForum>? subForums;

  ForumInfo copyWith({int? topForumId, List<ChildForum>? subForums}) {
    return ForumInfo(
      topForumId: topForumId ?? this.topForumId,
      fid: fid,
      subForums: subForums ?? this.subForums,
    );
  }

  factory ForumInfo.fromJson(Map map) {
    List<ChildForum> subForums = [];
    final rawSub = map['sub_forums'];
    final rawSubForums = (rawSub is Map || rawSub is List)
        ? asJsonIndexedMap(rawSub, 'ForumInfo.sub_forums')
        : null;
    final parentFid = asJsonInt(map['fid']);
    if (rawSubForums != null) {
      final selectedForum = map['__SELECTED_FORUM'];
      final selectedIds = selectedForum is String
          ? selectedForum.split(',').map(asJsonInt).whereType<int>().toSet()
          : const <int>{};
      rawSubForums.forEach((k, v) {
        if (v is! Map && v is! List) return;
        final forum = asJsonIndexedMap(v, 'ForumInfo.sub_forums.$k');
        final id = asJsonInt(forum['0']);
        if (id == null) return;
        final desc = forum['2']?.toString();
        final flags = asJsonInt(forum['4']);
        subForums.add(
          ChildForum(
            id,
            forum['1']?.toString() ?? '',
            asJsonInt(forum['3']),
            parentId: parentFid,
            desc: desc != null && desc.isNotEmpty ? desc : null,
            type: k.startsWith("t") ? 1 : 0,
            // 网页版用 0x4 标记此子版主题是否显示在父版。
            selected: flags == null
                ? selectedIds.contains(id)
                : (flags & 0x4) != 0,
          ),
        );
      });
    }
    return ForumInfo(
      topForumId: asJsonInt(map['topped_topic']),
      fid: parentFid,
      subForums: subForums,
    );
  }
}

class TopicReply {
  final int tid;
  final int pid;
  final dynamic authorid;
  final int type;
  final dynamic postdate;
  final String subject;
  final String content;

  const TopicReply(
    this.tid,
    this.pid,
    this.authorid,
    this.type,
    this.postdate,
    this.subject,
    this.content,
  );

  /// 有效的正整数回复 pid；缺失或非正数时为 null。
  int? get validPid => pid > 0 ? pid : null;

  /// 秒级 Unix 时间戳；服务端 `postdate` 可能是 int 或数字字符串。
  int? get postDateTimestamp => asJsonInt(postdate);

  /// 发帖人数字 UID（匿名或异常值时为 null）。
  int? get authorIdInt => asJsonInt(authorid);

  /// 对齐官方网页 `fastPostLoader`：有回复小标题时拼接 `<br/>` 放在正文前。
  String get displayContent {
    final trimmedSubject = subject.trim();
    if (trimmedSubject.isEmpty) return content;
    if (content.isEmpty) return trimmedSubject;
    return '$trimmedSubject<br/>$content';
  }

  factory TopicReply.fromJson(Map<String, dynamic> map) {
    return TopicReply(
      asJsonInt(map['tid']) ?? 0,
      asJsonInt(map['pid']) ?? 0,
      map['authorid'],
      asJsonInt(map['type']) ?? 0,
      map['postdate'],
      map['subject']?.toString() ?? '',
      map['content']?.toString() ?? '',
    );
  }
}
