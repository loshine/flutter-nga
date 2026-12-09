import 'package:flutter_nga/data/entity/message.dart';
import 'package:flutter_nga/utils/json_cast.dart';

class Conversation {
  final int? mid;
  final int? lastModify;
  final int? bit;
  final String? subject;
  final int? from;
  final int? time;
  final int? lastFrom;
  final int? posts;
  final int? sbit;
  final String? fromUsername;
  final String? lastFromUsername;

  /// 参与对话的用户（`all_user`），可能为空。
  final List<MessageParticipant> participants;

  String? get realFromUsername => from == 0 ? '#SYSTEM#' : fromUsername;

  /// 列表中显示的参与者：发起人、最后回复人、再加一位其他参与者，更多的用「…」省略
  /// （与网页版一致）。
  String get users {
    final names = <String>[realFromUsername ?? ''];
    final last = lastFromUsername ?? '';
    if (lastFrom != from && last.isNotEmpty) names.add(last);
    final others = participants
        .where((p) => p.uid != from && p.uid != lastFrom)
        .toList();
    if (others.isNotEmpty) {
      names.add(others.first.username);
      if (others.length > 1) names.add('…');
    }
    return names.where((e) => e.isNotEmpty).join(', ');
  }

  bool get isMultiUser => (bit ?? 0) & 1 == 1;

  bool get isUnread => (bit ?? 0) & 2 == 2;

  Conversation(
    this.mid,
    this.lastModify,
    this.bit,
    this.subject,
    this.from,
    this.time,
    this.lastFrom,
    this.posts,
    this.sbit,
    this.fromUsername,
    this.lastFromUsername, {
    this.participants = const [],
  });

  factory Conversation.fromJson(Map map) {
    return Conversation(
      asJsonInt(map['mid']),
      asJsonInt(map['last_modify']),
      asJsonInt(map['bit']),
      map['subject']?.toString(),
      asJsonInt(map['from']),
      asJsonInt(map['time']),
      asJsonInt(map['last_from']),
      asJsonInt(map['posts']),
      asJsonInt(map['sbit']),
      map['from_username']?.toString(),
      map['last_from_username']?.toString(),
      participants: parseMessageParticipants(map['all_user']),
    );
  }
}

class ConversationListData {
  final int? nextPage;
  final int? currentPage;
  final int? rowsPerPage;
  final List<Conversation> conversationList;

  bool get hasNext => (nextPage ?? 0) > 0;

  ConversationListData(
    this.nextPage,
    this.currentPage,
    this.rowsPerPage,
    this.conversationList,
  );

  factory ConversationListData.fromJson(Map map) {
    final rawNextPage = map['nextPage'];
    final nextPage = rawNextPage is bool
        ? (rawNextPage ? 1 : 0)
        : asJsonInt(rawNextPage);
    final conversationList = <Conversation>[];
    for (final entry in map.entries) {
      final key = '${entry.key}';
      if (key == 'nextPage' || key == 'currentPage' || key == 'rowsPerPage') {
        continue;
      }
      if (entry.value is! Map) continue;
      conversationList.add(
        Conversation.fromJson(
          asJsonMap(entry.value, 'ConversationListData.$key'),
        ),
      );
    }
    return ConversationListData(
      nextPage,
      asJsonInt(map['currentPage']),
      asJsonInt(map['rowsPerPage']),
      conversationList,
    );
  }
}
