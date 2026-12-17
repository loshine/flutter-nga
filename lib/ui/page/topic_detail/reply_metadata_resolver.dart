import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';

/// 预索引帖子/单楼返回的用户、用户组与勋章集合，供楼层渲染以 O(1) 查找关联元数据。
class ReplyMetadataResolver {
  ReplyMetadataResolver({
    required this.topic,
    required Iterable<User> users,
    required Iterable<Group> groups,
    required Iterable<Medal> medals,
  }) : _usersByUid = {
         for (final user in users)
           if (user.uid != null) user.uid!: user,
       },
       _groupsById = {
         for (final group in groups)
           if (group.id != null) group.id!: group,
       },
       _medalsById = {
         for (final medal in medals)
           if (medal.id != null) medal.id.toString(): medal,
       };

  final Topic? topic;
  final Map<int, User> _usersByUid;
  final Map<int, Group> _groupsById;
  final Map<String, Medal> _medalsById;

  User? findUser(int? uid) => uid == null ? null : _usersByUid[uid];

  Group? findGroup(User user) =>
      user.memberId == null ? null : _groupsById[user.memberId!];

  List<Medal> findMedals(User user) {
    final medalIds = user.medal;
    if (medalIds == null || medalIds.isEmpty) return const [];
    final result = <Medal>[];
    for (final id in medalIds.split(',')) {
      final medal = _medalsById[id];
      if (medal != null) result.add(medal);
    }
    return result;
  }

  List<User> findCommentUsers(Reply reply) {
    if (reply.commentList.isEmpty) return const [];
    final result = <User>[];
    for (final comment in reply.commentList) {
      final found = findUser(comment.authorId);
      if (found != null) result.add(found);
    }
    return result;
  }

  /// 楼主 uid 取自帖子信息；匿名帖的 authorid 可能是字符串，统一按字符串比较。
  bool isTopicAuthor(Reply reply) {
    final topicAuthor = topic?.authorId?.toString() ?? '';
    if (topicAuthor.isEmpty || topicAuthor == '0') return false;
    return topicAuthor == reply.authorId?.toString();
  }
}
