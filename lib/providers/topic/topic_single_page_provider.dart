import 'dart:collection';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TopicSinglePageState {
  final int page;
  final int maxPage;
  final int maxFloor;
  final bool enablePullUp;
  final int syncedEditVersion;
  final Topic? topic;
  final List<Reply> replyList;
  final List<Reply> hotReplyList;
  final List<User> userList;
  final Set<Group> groupSet;
  final Set<Medal> medalSet;

  const TopicSinglePageState({
    this.page = 1,
    this.maxPage = 1,
    this.maxFloor = 1,
    this.enablePullUp = false,
    this.syncedEditVersion = 0,
    this.topic,
    this.replyList = const [],
    this.hotReplyList = const [],
    this.userList = const [],
    this.groupSet = const {},
    this.medalSet = const {},
  });

  factory TopicSinglePageState.initial() => TopicSinglePageState(
    page: 1,
    maxPage: 1,
    maxFloor: 1,
    enablePullUp: false,
    syncedEditVersion: 0,
    topic: null,
    replyList: [],
    hotReplyList: [],
    userList: [],
    groupSet: HashSet(),
    medalSet: HashSet(),
  );

  TopicSinglePageState copyWith({
    int? page,
    int? maxPage,
    int? maxFloor,
    bool? enablePullUp,
    int? syncedEditVersion,
    Topic? topic,
    List<Reply>? replyList,
    List<Reply>? hotReplyList,
    List<User>? userList,
    Set<Group>? groupSet,
    Set<Medal>? medalSet,
  }) {
    return TopicSinglePageState(
      page: page ?? this.page,
      maxPage: maxPage ?? this.maxPage,
      maxFloor: maxFloor ?? this.maxFloor,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      syncedEditVersion: syncedEditVersion ?? this.syncedEditVersion,
      topic: topic ?? this.topic,
      replyList: replyList ?? this.replyList,
      hotReplyList: hotReplyList ?? this.hotReplyList,
      userList: userList ?? this.userList,
      groupSet: groupSet ?? this.groupSet,
      medalSet: medalSet ?? this.medalSet,
    );
  }
}

/// Key for identifying a specific topic single page
typedef TopicSinglePageKey = ({int tid, int page, int? authorid});

class TopicSinglePageNotifier extends Notifier<TopicSinglePageState> {
  TopicSinglePageNotifier(this.key);
  final TopicSinglePageKey key;
  int _requestSeq = 0;

  @override
  TopicSinglePageState build() => TopicSinglePageState.initial();

  /// 越界请求确认真实末页后，收敛已缓存页的 `maxPage`，避免重进时恢复过期的推测上限。
  void clampMaxPage(int maxPage) {
    final safeMaxPage = maxPage < 1 ? 1 : maxPage;
    if (state.replyList.isEmpty || state.maxPage <= safeMaxPage) return;
    state = state.copyWith(maxPage: safeMaxPage);
  }

  Future<TopicSinglePageState> refresh() async {
    final seq = ++_requestSeq;
    try {
      final editVersion = ref.read(topicReplyEditedTickProvider(key.tid));
      final repository = ref.read(topicRepositoryProvider);
      final data = await repository.getTopicDetail(
        key.tid,
        key.page,
        key.authorid,
      );
      if (!ref.mounted) {
        return TopicSinglePageState.initial();
      }
      if (seq != _requestSeq || editVersion < state.syncedEditVersion) {
        return state;
      }

      List<Reply> replyList = [];
      for (var reply in data.replyList.values) {
        replyList.add(reply);
      }

      List<User> userList = data.userList.values.toList();
      Set<Group> groups = data.groupList.values.toSet();
      Set<Medal> medals = data.medalList.values.toSet();

      List<Reply> hotReplyList = [];
      if (key.page == 1 && data.hotReplies.isNotEmpty && key.authorid == null) {
        try {
          List<dynamic> hots = await Future.wait(
            data.hotReplies.map((e) => repository.getTopicReplies(e)),
          );
          for (var e in hots) {
            userList.addAll(e.userList.values);
            groups.addAll(e.groupList.values);
            medals.addAll(e.medalList.values);
            hotReplyList.addAll(e.replyList.values);
          }
        } catch (_) {
          // 热评加载失败时降级为不显示热评区，不阻塞主列表
          hotReplyList = [];
        }
      }

      // 丢弃已销毁、已被更新请求或更高编辑版本取代的过期响应，避免旧数据回退覆盖编辑结果。
      if (!ref.mounted) {
        return TopicSinglePageState.initial();
      }
      if (seq != _requestSeq || editVersion < state.syncedEditVersion) {
        return state;
      }

      state = TopicSinglePageState(
        page: 1,
        maxPage: data.maxPage,
        maxFloor: data.rows,
        enablePullUp: 1 < data.maxPage,
        syncedEditVersion: editVersion,
        topic: data.topic,
        replyList: replyList,
        hotReplyList: hotReplyList,
        userList: userList,
        groupSet: groups,
        medalSet: medals,
      );
      return state;
    } catch (err) {
      rethrow;
    }
  }
}

final topicSinglePageProvider = NotifierProvider.autoDispose
    .family<TopicSinglePageNotifier, TopicSinglePageState, TopicSinglePageKey>(
      TopicSinglePageNotifier.new,
    );
