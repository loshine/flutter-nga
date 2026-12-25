import 'dart:collection';

import 'package:flutter/foundation.dart' show protected;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class TopicReplyState {
  final Topic? topic;
  final List<Reply> replyList;
  final List<User> userList;
  final Set<Group> groupSet;
  final Set<Medal> medalSet;
  final bool isLoading;
  final bool hasLoaded;
  final Object? error;

  const TopicReplyState({
    this.topic,
    this.replyList = const [],
    this.userList = const [],
    this.groupSet = const {},
    this.medalSet = const {},
    this.isLoading = false,
    this.hasLoaded = false,
    this.error,
  });

  factory TopicReplyState.initial() {
    return TopicReplyState(
      replyList: [],
      userList: [],
      groupSet: {},
      medalSet: HashSet(),
    );
  }
}

class TopicReplyNotifier extends Notifier<TopicReplyState> {
  TopicReplyNotifier(this.pid);
  final int? pid;

  @override
  TopicReplyState build() => TopicReplyState.initial();

  @protected
  Future<TopicDetailData> fetch(TopicRepository repository) =>
      repository.getTopicReplies(pid);

  Future<TopicReplyState> load() async {
    state = const TopicReplyState(isLoading: true);
    try {
      final data = await fetch(ref.read(topicRepositoryProvider));
      final next = TopicReplyState(
        topic: data.topic,
        replyList: data.replyList.values.toList(),
        userList: data.userList.values.toList(),
        groupSet: data.groupList.values.toSet(),
        medalSet: data.medalList.values.toSet(),
        isLoading: false,
        hasLoaded: true,
      );
      if (ref.mounted) state = next;
      return next;
    } catch (err) {
      if (ref.mounted) {
        state = TopicReplyState(isLoading: false, hasLoaded: true, error: err);
      }
      rethrow;
    }
  }
}

final topicReplyProvider = NotifierProvider.autoDispose
    .family<TopicReplyNotifier, TopicReplyState, int?>(TopicReplyNotifier.new);

/// 主题的主楼，以 tid 为参数。
class TopicMainPostNotifier extends TopicReplyNotifier {
  TopicMainPostNotifier(this.tid) : super(null);
  final int tid;

  @override
  Future<TopicDetailData> fetch(TopicRepository repository) =>
      repository.getTopicMainPost(tid);
}

final topicMainPostProvider = NotifierProvider.autoDispose
    .family<TopicReplyNotifier, TopicReplyState, int>(
      TopicMainPostNotifier.new,
    );
