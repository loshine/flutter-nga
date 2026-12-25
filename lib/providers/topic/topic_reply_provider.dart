import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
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
  TopicReplyNotifier(this.pid, {this.tid});
  final int? pid;

  /// 传入时加载该主题的主楼，忽略 [pid]。
  final int? tid;

  @override
  TopicReplyState build() => TopicReplyState.initial();

  Future<TopicReplyState> load() async {
    state = const TopicReplyState(isLoading: true);
    try {
      final repository = ref.read(topicRepositoryProvider);
      final tid = this.tid;
      final data = await (tid == null
          ? repository.getTopicReplies(pid)
          : repository.getTopicMainPost(tid));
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
final topicMainPostProvider = NotifierProvider.autoDispose
    .family<TopicReplyNotifier, TopicReplyState, int>(
      (tid) => TopicReplyNotifier(null, tid: tid),
    );
