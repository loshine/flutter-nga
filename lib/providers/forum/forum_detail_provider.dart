import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class ForumDetailState {
  final int page;
  final int maxPage;
  final bool enablePullUp;
  final List<Topic> list;
  final ForumInfo? info;
  final bool isLoading;
  final String? error;

  const ForumDetailState({
    this.page = 1,
    this.maxPage = 1,
    this.enablePullUp = false,
    this.list = const [],
    this.info,
    this.isLoading = false,
    this.error,
  });

  ForumDetailState copyWith({
    int? page,
    int? maxPage,
    bool? enablePullUp,
    List<Topic>? list,
    ForumInfo? info,
    bool? isLoading,
    String? error,
  }) {
    return ForumDetailState(
      page: page ?? this.page,
      maxPage: maxPage ?? this.maxPage,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      list: list ?? this.list,
      info: info ?? this.info,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }

  factory ForumDetailState.initial() => const ForumDetailState();
}

/// 版块主题列表的分桶键：按 `fid`、`type`（0=普通版块，1=合集 stid）与
/// `recommend`（最新/精华）隔离，避免不同视图共用一份主题缓存。
typedef ForumDetailKey = ({int fid, int type, bool recommend});

class ForumDetailNotifier extends Notifier<ForumDetailState> {
  ForumDetailNotifier(this.key);

  final ForumDetailKey key;

  @override
  ForumDetailState build() => ForumDetailState.initial();

  Future<ForumDetailState> refresh() => _fetchPage(1, append: false);

  Future<ForumDetailState> loadMore() {
    if (state.isLoading) return Future.value(state);
    return _fetchPage(state.page + 1, append: true);
  }

  /// 切换子版块在父版中的显示状态，成功后以 `state.info.subForums` 作为唯一数据源更新。
  Future<void> setChildForumSubscribed(
    ChildForum childForum,
    bool subscribed,
  ) async {
    final tid = childForum.tid;
    if (tid == null) return;
    final repository = ref.read(forumRepositoryProvider);
    if (subscribed) {
      await repository.addChildForumSubscription(tid, childForum.parentId);
    } else {
      await repository.deleteChildForumSubscription(tid, childForum.parentId);
    }
    if (!ref.mounted) return;
    final info = state.info;
    final subForums = info?.subForums;
    if (info != null && subForums != null) {
      final updated = [
        for (final item in subForums)
          if (item.tid == tid) item.copyWith(selected: subscribed) else item,
      ];
      state = state.copyWith(info: info.copyWith(subForums: updated));
    }
  }

  Future<ForumDetailState> _fetchPage(int page, {required bool append}) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final data = await ref
          .read(topicRepositoryProvider)
          .getTopicList(
            fid: key.fid,
            page: page,
            recommend: key.recommend,
            type: key.type,
          );
      final items = append
          ? [
              ...(ref.mounted ? state.list : const <Topic>[]),
              ...data.topicList.values,
            ]
          : data.topicList.values.toList();
      final previousInfo = ref.mounted ? state.info : null;
      final resolvedInfo = append && previousInfo != null
          ? data.forum.copyWith(
              topForumId: (data.forum.topForumId ?? 0) > 0
                  ? data.forum.topForumId
                  : previousInfo.topForumId,
              subForums:
                  (data.forum.subForums?.isEmpty ?? true) &&
                      (previousInfo.subForums?.isNotEmpty ?? false)
                  ? previousInfo.subForums
                  : data.forum.subForums,
            )
          : data.forum;
      final next = ForumDetailState(
        page: page,
        maxPage: data.maxPage,
        enablePullUp: page < data.maxPage,
        list: items,
        info: resolvedInfo,
        isLoading: false,
      );
      if (ref.mounted) state = next;
      return next;
    } catch (err) {
      if (ref.mounted) {
        state = state.copyWith(isLoading: false, error: err.toString());
      }
      rethrow;
    }
  }
}

final forumDetailProvider = NotifierProvider.autoDispose
    .family<ForumDetailNotifier, ForumDetailState, ForumDetailKey>(
      ForumDetailNotifier.new,
    );
