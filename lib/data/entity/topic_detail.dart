import 'dart:core';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/post_item.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 解析 NGA `__U` 区块（用户、用户组、勋章、威望）的结果，供 JSON 接口与网页兜底共用。
class TopicUsersPayload {
  const TopicUsersPayload({
    this.users = const {},
    this.groups = const {},
    this.medals = const {},
    this.reputations = const {},
  });

  final Map<String, User> users;
  final Map<String, Group> groups;
  final Map<String, Medal> medals;
  final Map<String, Reputation> reputations;

  factory TopicUsersPayload.fromJson(
    Map<String, dynamic> userMap, {
    String pathPrefix = 'TopicDetailData.__U',
    bool lenient = false,
    bool preserveElementUid = false,
  }) {
    final users = <String, User>{};
    var groups = <String, Group>{};
    var medals = <String, Medal>{};
    var reputations = <String, Reputation>{};

    for (final entry in userMap.entries) {
      final uidKey = int.tryParse(entry.key);
      if (uidKey == null) {
        if (entry.key == '__GROUPS') {
          groups = _parseIndexedSection(
            entry.value,
            '$pathPrefix.__GROUPS',
            Group.fromJson,
            lenient: lenient,
          );
        } else if (entry.key == '__MEDALS') {
          medals = _parseIndexedSection(
            entry.value,
            '$pathPrefix.__MEDALS',
            Medal.fromJson,
            lenient: lenient,
          );
        } else if (entry.key == '__REPUTATIONS') {
          reputations = _parseIndexedSection(
            entry.value,
            '$pathPrefix.__REPUTATIONS',
            Reputation.fromJson,
            lenient: lenient,
          );
        }
      } else {
        if (lenient && entry.value is! Map) continue;
        final user = User.fromJson(
          asJsonMap(entry.value, '$pathPrefix.${entry.key}'),
        );
        if (preserveElementUid) {
          final uid = user.uid;
          if (uid == null) continue;
          users['$uid'] = user;
        } else {
          if (uidKey != user.uid) {
            user.uid = uidKey;
          }
          users[entry.key] = user;
        }
      }
    }

    return TopicUsersPayload(
      users: users,
      groups: groups,
      medals: medals,
      reputations: reputations,
    );
  }

  static Map<String, T> _parseIndexedSection<T>(
    dynamic raw,
    String path,
    T Function(Map<String, dynamic>) fromJson, {
    required bool lenient,
  }) {
    final section = asJsonIndexedMapOrNull(raw, path);
    if (section == null) return {};
    final result = <String, T>{};
    for (final entry in section.entries) {
      if (lenient && entry.value is! Map && entry.value is! List) continue;
      result[entry.key] = fromJson(
        asJsonIndexedMap(entry.value, '$path.${entry.key}'),
      );
    }
    return result;
  }
}

class TopicDetailData {
  final Map<String, Reply> replyList;
  final Map<String, User> userList;

  final Map<String, Group> groupList;
  final Map<String, Medal> medalList;
  final Map<String, Reputation> reputationList;

  final dynamic global;
  final int rows;
  final int currentRows;
  final int replyPageRows;

  final Topic topic;
  final List<int> hotReplies;

  const TopicDetailData({
    this.global,
    required this.userList,
    required this.replyList,
    required this.groupList,
    required this.medalList,
    required this.reputationList,
    required this.rows,
    required this.currentRows,
    required this.replyPageRows,
    required this.topic,
    required this.hotReplies,
  });

  factory TopicDetailData.fromJson(Map<String, dynamic> map) {
    final rawUsers = map["__U"];
    final userMap = asJsonIndexedMap(rawUsers, 'TopicDetailData.__U');
    final replyMap = asJsonIndexedMap(map["__R"], 'TopicDetailData.__R');
    final topicInfoMap = asJsonMap(map["__T"], 'TopicDetailData.__T');
    final usersPayload = TopicUsersPayload.fromJson(
      userMap,
      preserveElementUid: rawUsers is List,
    );

    final topic = Topic.fromJson(topicInfoMap);
    Map<String, Reply> tempReplyMap = {};
    for (MapEntry<String, dynamic> entry in replyMap.entries) {
      final reply = Reply.fromJson(
        asJsonMap(entry.value, 'TopicDetailData.__R.${entry.key}'),
      );
      reply.tid ??= topic.tid;
      reply.fid ??= topic.fid;
      tempReplyMap[entry.key] = reply;
    }
    final topicMisc =
        asJsonIndexedMapOrNull(
          topicInfoMap["post_misc_var"],
          'TopicDetailData.__T.post_misc_var',
        ) ??
        {};
    List<int> hotReplies = [];
    if (topicMisc.containsKey("17")) {
      final hots = topicMisc["17"]?.toString() ?? "";
      hotReplies.addAll(
        hots
            .split(",")
            .where((e) => e.isNotEmpty)
            .map((e) => int.tryParse(e))
            .where((e) => e != null)
            .cast(),
      );
    }
    final parsedPageRows = asJsonInt(map["__R__ROWS_PAGE"]);
    return TopicDetailData(
      global: map["__GLOBAL"],
      userList: usersPayload.users,
      replyList: tempReplyMap,
      groupList: usersPayload.groups,
      medalList: usersPayload.medals,
      reputationList: usersPayload.reputations,
      currentRows: asJsonInt(map["__R__ROWS"]) ?? tempReplyMap.length,
      replyPageRows: (parsedPageRows != null && parsedPageRows > 0)
          ? parsedPageRows
          : 20,
      rows: asJsonInt(map["__ROWS"]) ?? tempReplyMap.length,
      topic: topic,
      hotReplies: hotReplies,
    );
  }

  int get maxPage {
    if (replyPageRows <= 0 || rows <= 0) return 1;
    return (rows / replyPageRows.toDouble()).ceil();
  }
}

class Reply {
  String content;
  String? alterInfo;
  int? tid;
  int score;
  int? score2;
  String? postDate;
  int? authorId;
  String? subject;
  int? type;
  int? fid;
  int? pid;
  int? recommend;
  int? lou;
  int? contentLength;
  int? postDateTimestamp;
  List<Reply> commentList;
  List<Attachment> attachmentList;

  /// 其他用户对此帖使用的道具
  final List<PostItem> items;

  Reply({
    required this.content,
    this.alterInfo,
    this.tid,
    this.score = 0,
    this.score2,
    this.postDate,
    this.authorId,
    this.subject,
    this.type,
    this.fid,
    this.pid,
    this.recommend,
    this.lou,
    this.contentLength,
    this.postDateTimestamp,
    required this.commentList,
    required this.attachmentList,
    this.items = const [],
  });

  factory Reply.fromJson(Map<String, dynamic> map) {
    final commentList = _parseItemList(
      map["comment"],
      'Reply.comment',
      Reply.fromJson,
    );
    final attachmentList = _parseItemList(
      map["attachs"],
      'Reply.attachs',
      Attachment.fromJson,
    );
    return Reply(
      content: map["content"] == null ? "" : map["content"].toString(),
      // 服务端弱类型兼容：可能返回 int / String / null
      alterInfo: map["alterinfo"]?.toString(),
      tid: asJsonInt(map["tid"]),
      score: asJsonInt(map["score"]) ?? 0,
      score2: asJsonInt(map["score_2"]),
      postDate: map["postdate"]?.toString(),
      authorId: asJsonInt(map["authorid"]),
      subject: map["subject"] == null ? "" : map["subject"].toString(),
      type: asJsonInt(map["type"]),
      fid: asJsonInt(map["fid"]),
      pid: asJsonInt(map["pid"]),
      recommend: asJsonInt(map["recommend"]),
      lou: asJsonInt(map["lou"]),
      // 实际上无用属性，还可能是字符串，干脆不要了
      //      contentLength: int.tryParse(map["content_length"]) ?? 0,
      postDateTimestamp: asJsonInt(map["postdatetimestamp"]),
      commentList: commentList,
      attachmentList: attachmentList,
      items: PostItem.listFromJson(map["14"]),
    );
  }

  static List<T> _parseItemList<T>(
    dynamic raw,
    String path,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (raw is List) {
      final result = <T>[];
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        if (item is! Map) {
          logJsonTypeMismatch('$path.$i', item);
          continue;
        }
        result.add(fromJson(asJsonMap(item, '$path.$i')));
      }
      return result;
    }
    if (raw is Map) {
      final map = asJsonMap(raw, path);
      final result = <T>[];
      for (final entry in map.entries) {
        if (entry.value is! Map) {
          logJsonTypeMismatch('$path.${entry.key}', entry.value);
          continue;
        }
        result.add(fromJson(asJsonMap(entry.value, '$path.${entry.key}')));
      }
      return result;
    }
    return [];
  }

  /// 是否为「对主题/回复发表了一条评论」的占位楼层（无正文、标题为系统文案）。
  bool get isCommentPlaceholder =>
      content.isEmpty && (subject ?? '').contains('发表了一条评论');

  /// 是否明确为主楼：全帖 0 楼可省略 `pid`，但「只看他」视图首条普通回复也可能为 0 楼，
  /// 必须存在明确的 `pid == 0` 才视为主楼。
  bool isMainFloor({bool authorFiltered = false}) =>
      lou == 0 && (pid == 0 || (pid == null && !authorFiltered));

  void merge(Reply comment) {
    content = comment.content;
    alterInfo = comment.alterInfo;
    tid = comment.tid;
    score = comment.score;
    score2 = comment.score2;
    type = comment.type;
    fid = comment.fid;
    recommend = comment.recommend;
    contentLength = comment.contentLength;
    postDateTimestamp = comment.postDateTimestamp;
    commentList = comment.commentList;
  }
}

class Group {
  final int? id;
  final String? name;

  const Group(this.id, this.name);

  factory Group.fromJson(Map<String, dynamic> map) {
    return Group(asJsonInt(map["2"]), map["0"]?.toString());
  }
}

class Medal {
  final int? id;
  final String? name;
  final String? description;
  final String? image;

  const Medal(this.id, this.name, this.description, this.image);

  factory Medal.fromJson(Map<String, dynamic> map) {
    return Medal(
      asJsonInt(map["3"]),
      map["1"]?.toString(),
      map["2"]?.toString(),
      map["0"]?.toString(),
    );
  }
}

class Reputation {
  const Reputation();

  factory Reputation.fromJson(Map<String, dynamic> map) {
    return Reputation();
  }
}

class Attachment {
  const Attachment({
    this.attachUrl,
    this.size,
    this.type,
    this.urlUtf8OrgName,
    this.dscp,
    this.path,
    this.name,
    this.ext,
    this.thumb,
  });

  factory Attachment.fromJson(Map<String, dynamic> map) {
    final attachUrl = map['attachurl']?.toString() ?? map['url']?.toString();
    final name = map['name']?.toString();
    var path = map['path']?.toString();
    if ((path == null || path.isEmpty) && attachUrl != null) {
      final slashIndex = attachUrl.lastIndexOf('/');
      if (slashIndex > 0) {
        path = attachUrl.substring(0, slashIndex);
      }
    }
    var ext = map['ext']?.toString();
    if ((ext == null || ext.isEmpty) && name != null) {
      final dotIndex = name.lastIndexOf('.');
      if (dotIndex > 0 && dotIndex + 1 < name.length) {
        ext = name.substring(dotIndex + 1);
      }
    }
    return Attachment(
      attachUrl: attachUrl,
      size: asJsonInt(map['size']),
      type: map['type']?.toString(),
      urlUtf8OrgName: map['url_utf8_org_name']?.toString(),
      dscp: map['dscp']?.toString(),
      path: path,
      name: name,
      ext: ext,
      thumb: map['thumb'],
    );
  }

  final String? attachUrl;
  final int? size;
  final String? type;
  final String? urlUtf8OrgName;
  final String? dscp;
  final String? path;
  final String? name;
  final String? ext;
  final dynamic thumb;

  String get realUrl => "$ngaAttachmentBase/$attachUrl";

  NgaAttachmentKind get kind => resolveNgaAttachmentKind(
    type: type,
    ext: ext,
    pathOrUrl: attachUrl ?? name,
  );

  bool get isImage => kind == NgaAttachmentKind.image;

  bool get isAudio => kind == NgaAttachmentKind.audio;

  String get displayName => resolveAttachmentDisplayName(
    urlUtf8OrgName: urlUtf8OrgName,
    name: name,
    attachUrl: attachUrl,
  );

  String? get formattedSize => formatAttachmentSizeKb(size);
}
