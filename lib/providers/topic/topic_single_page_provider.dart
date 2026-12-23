import 'dart:async';
import 'dart:collection';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TopicSinglePageState {
  final int page;
  final int maxPage;
  final int maxFloor;
  final int replyPageRows;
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
    this.replyPageRows = 20,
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
    replyPageRows: 20,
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
    int? replyPageRows,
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
      replyPageRows: replyPageRows ?? this.replyPageRows,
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
  Future<TopicSinglePageState>? _inFlight;

  @override
  TopicSinglePageState build() => TopicSinglePageState.initial();

  /// 越界请求确认真实末页后，收敛已缓存页的 `maxPage`，避免重进时恢复过期的推测上限。
  void clampMaxPage(int maxPage) {
    final safeMaxPage = maxPage < 1 ? 1 : maxPage;
    if (state.replyList.isEmpty || state.maxPage <= safeMaxPage) return;
    state = state.copyWith(maxPage: safeMaxPage);
  }

  /// 等待进行中的加载，没有时才发起新请求。
  Future<TopicSinglePageState> ensureLoaded() => _inFlight ?? refresh();

  Future<TopicSinglePageState> refresh() {
    late final Future<TopicSinglePageState> request;
    request = _load().whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    });
    return _inFlight = request;
  }

  Future<TopicSinglePageState> _load() async {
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
      // 已被更新的请求取代时等它的结果：首次加载期间 state 还是空的初始值，
      // 直接返回会被当成「没有回复、只有 1 页」。
      if (seq != _requestSeq) return await (_inFlight ?? Future.value(state));
      if (editVersion < state.syncedEditVersion) return state;

      final replyList = data.replyList.values.toList();
      final userList = data.userList.values.toList();
      final groups = data.groupList.values.toSet();
      final medals = data.medalList.values.toSet();

      state = TopicSinglePageState(
        page: 1,
        maxPage: data.maxPage,
        maxFloor: data.rows,
        replyPageRows: data.replyPageRows > 0 ? data.replyPageRows : 20,
        enablePullUp: 1 < data.maxPage,
        syncedEditVersion: editVersion,
        topic: data.topic,
        replyList: replyList,
        hotReplyList: const [],
        userList: userList,
        groupSet: groups,
        medalSet: medals,
      );

      // 热评异步非阻塞拉取，避免拖慢第 1 页主楼与回复列表的首屏展示。
      if (key.page == 1 && data.hotReplies.isNotEmpty && key.authorid == null) {
        unawaited(
          _loadHotReplies(
            seq: seq,
            editVersion: editVersion,
            hotReplyPids: data.hotReplies,
            repository: repository,
          ),
        );
      }

      return state;
    } catch (err) {
      rethrow;
    }
  }

  Future<void> _loadHotReplies({
    required int seq,
    required int editVersion,
    required List<int> hotReplyPids,
    required TopicRepository repository,
  }) async {
    final results = await Future.wait<TopicDetailData?>(
      hotReplyPids.map(
        (pid) => repository
            .getTopicReplies(pid)
            .then<TopicDetailData?>((value) => value)
            .catchError((Object _) => null),
      ),
    );

    if (!ref.mounted ||
        seq != _requestSeq ||
        editVersion < state.syncedEditVersion) {
      return;
    }

    final hotReplyList = <Reply>[];
    final extraUsers = <User>[];
    final extraGroups = <Group>{};
    final extraMedals = <Medal>{};
    for (final hot in results) {
      if (hot == null) continue;
      extraUsers.addAll(hot.userList.values);
      extraGroups.addAll(hot.groupList.values);
      extraMedals.addAll(hot.medalList.values);
      hotReplyList.addAll(hot.replyList.values);
    }
    if (hotReplyList.isEmpty) return;

    state = state.copyWith(
      hotReplyList: hotReplyList,
      userList: extraUsers.isEmpty
          ? state.userList
          : [...state.userList, ...extraUsers],
      groupSet: extraGroups.isEmpty
          ? state.groupSet
          : {...state.groupSet, ...extraGroups},
      medalSet: extraMedals.isEmpty
          ? state.medalSet
          : {...state.medalSet, ...extraMedals},
    );
  }
}

final topicSinglePageProvider = NotifierProvider.autoDispose
    .family<TopicSinglePageNotifier, TopicSinglePageState, TopicSinglePageKey>(
      TopicSinglePageNotifier.new,
    );
