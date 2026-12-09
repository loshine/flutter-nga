import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/json_cast.dart';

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
    final topicMap =
        asJsonIndexedMapOrNull(map["__T"], 'TopicListData.__T') ?? {};
    Map<String, Topic> tempMap = {};
    for (MapEntry<String, dynamic> entry in topicMap.entries) {
      if (entry.value is! Map) continue;
      final topicJson = Map<String, dynamic>.from(
        asJsonMap(entry.value, 'TopicListData.__T.${entry.key}'),
      );
      topicJson["page"] = page;
      tempMap[entry.key] = Topic.fromJson(topicJson);
    }
    final forumMap =
        asJsonIndexedMapOrNull(map["__F"], 'TopicListData.__F') ?? {};
    return TopicListData(
      global: map["__GLOBAL"],
      forum: ForumInfo.fromJson(forumMap),
      rows: asJsonInt(map["__ROWS"]),
      topicList: tempMap,
      currentRows: asJsonInt(map["__T__ROWS"]) ?? tempMap.length,
      topicRows: asJsonInt(map["__T__ROWS_PAGE"]) ?? 35,
      rRows: asJsonInt(map["__R__ROWS_PAGE"]) ?? 20,
    );
  }

  int get maxPage {
    final total = rows;
    if (total == null || rRows <= 0) return 1;
    return total ~/ rRows + (total % rRows != 0 ? 1 : 0);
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
  final dynamic lastPoster; // 也可能匿名
  final int? lastPost;
  final int? lastModify;
  final int? recommend;
  final int? type;
  final int? replies;
  final String? topicMisc;
  final int? page; // 用于记录是收藏的第几页

  final TopicParent? parent;

  factory Topic.fromJson(Map<String, dynamic> map) {
    return Topic(
      tid: asJsonInt(map["tid"]),
      fid: asJsonInt(map["fid"]),
      tpcurl: map["tpcurl"]?.toString(),
      quoteFrom: map["quote_from"],
      quoteTo: map["quote_to"]?.toString(),
      // 有一些不正常数据是 int 类型
      author: map["author"]?.toString(),
      // 写 PHP 的都没有一点数据类型的意识么？
      authorId: map["authorid"],
      subject: map["subject"]?.toString() ?? "",
      icon: asJsonInt(map["icon"]),
      postDate: asJsonInt(map["postdate"]),
      lastPoster: map["lastposter"],
      lastPost: asJsonInt(map["lastpost"]),
      lastModify: asJsonInt(map["lastmodify"]),
      recommend: asJsonInt(map["recommend"]),
      type: asJsonInt(map["type"]),
      replies: asJsonInt(map["replies"]),
      topicMisc: map["topic_misc"]?.toString(),
      page: asJsonInt(map["page"]),
      parent: TopicParent.parse(map["parent"]),
    );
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

  bool isBold() {
    return _getLastMiscByte() & TOPIC_MASK_FONT_STYLE_BOLD ==
        TOPIC_MASK_FONT_STYLE_BOLD;
  }

  bool isItalic() {
    return _getLastMiscByte() & TOPIC_MASK_FONT_STYLE_ITALIC ==
        TOPIC_MASK_FONT_STYLE_ITALIC;
  }

  bool isUnderline() {
    return _getLastMiscByte() & TOPIC_MASK_FONT_STYLE_UNDERLINE ==
        TOPIC_MASK_FONT_STYLE_UNDERLINE;
  }

  Color? getSubjectColor() {
    var byte = _getLastMiscByte();
    if (byte & TOPIC_MASK_FONT_COLOR_RED == TOPIC_MASK_FONT_COLOR_RED) {
      return Colors.red;
    } else if (byte & TOPIC_MASK_FONT_COLOR_BLUE ==
        TOPIC_MASK_FONT_COLOR_BLUE) {
      return Colors.blue;
    } else if (byte & TOPIC_MASK_FONT_COLOR_GREEN ==
        TOPIC_MASK_FONT_COLOR_GREEN) {
      return Colors.green;
    } else if (byte & TOPIC_MASK_FONT_COLOR_ORANGE ==
        TOPIC_MASK_FONT_COLOR_ORANGE) {
      return Colors.orange;
    } else if (byte & TOPIC_MASK_FONT_COLOR_SILVER ==
        TOPIC_MASK_FONT_COLOR_SILVER) {
      return Color(0xFFC0C0C0);
    } else {
      return null;
    }
  }

  int _getLastMiscByte() {
    if (topicMisc != null && topicMisc!.isNotEmpty) {
      var misc = topicMisc!;
      while (misc.length * 6 % 8 != 0) {
        misc += "A";
      }
      var bytes = base64.decode(misc);
      if (bytes.isNotEmpty && bytes[0].toInt() == 1) {
        return bytes[4].toInt();
      }
    }
    return 0;
  }

  /// 点击时生成浏览历史
  TopicHistory createHistory() {
    return TopicHistory(
      tid: tid!,
      fid: fid!,
      subject: subject!,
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

  ForumInfo copyWith({List<ChildForum>? subForums}) {
    return ForumInfo(
      topForumId: topForumId,
      fid: fid,
      subForums: subForums ?? this.subForums,
    );
  }

  factory ForumInfo.fromJson(Map map) {
    List<ChildForum> subForums = [];
    final rawSubForums = asJsonIndexedMapOrNull(
      map['sub_forums'],
      'ForumInfo.sub_forums',
    );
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

  TopicReply(
    this.tid,
    this.pid,
    this.authorid,
    this.type,
    this.postdate,
    this.subject,
    this.content,
  );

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
