import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

class TopicHistory {
  TopicHistory({
    required this.tid,
    required this.fid,
    required this.subject,
    this.author,
    this.type,
    this.topicMisc,
    this.topicParentName,
    this.time,
  });

  int? id;
  final int tid;
  final int fid;
  final String subject;
  final String? author;
  final int? type;
  final String? topicMisc;
  final String? topicParentName;
  final int? time;

  Map<String, dynamic> toJson() {
    return {
      'tid': tid,
      'fid': fid,
      'subject': subject,
      'author': author,
      'type': type,
      'topicMisc': topicMisc,
      'topicParentName': topicParentName,
      'time': time,
    };
  }

  factory TopicHistory.fromJson(Map map) {
    return TopicHistory(
      tid: map['tid'],
      fid: map['fid'],
      subject: map['subject'],
      author: map['author'],
      type: map['type'],
      topicMisc: map['topicMisc'],
      topicParentName: map['topicParentName'],
      time: map['time'],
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

  late final TopicMiscStyle miscStyle = TopicMiscStyle.parse(topicMisc);

  /// 点击时生成浏览历史
  TopicHistory createNewHistory() {
    return TopicHistory(
      tid: tid,
      fid: fid,
      subject: subject,
      author: author,
      type: type,
      topicMisc: topicMisc,
      topicParentName: topicParentName,
      time: DateTime.now().millisecondsSinceEpoch,
    );
  }
}
