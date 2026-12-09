import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// 版块主题列表的分桶键：按 `fid` 与 `type`（0=普通版块，1=合集 stid）隔离，
/// 避免同编号的普通版块与合集共用一份主题缓存。
typedef ForumDetailKey = ({int fid, int type});

class ForumDetailNotifier extends Notifier<ForumDetailState> {
  ForumDetailNotifier(this.key);

  final ForumDetailKey key;

  int get fid => key.fid;
  int get type => key.type;

  @override
  ForumDetailState build() => ForumDetailState.initial();

  Future<ForumDetailState> refresh(bool recommend) =>
      _fetchPage(1, recommend: recommend, append: false);

  Future<ForumDetailState> loadMore(bool recommend) {
    if (state.isLoading) return Future.value(state);
    return _fetchPage(state.page + 1, recommend: recommend, append: true);
  }

  Future<ForumDetailState> _fetchPage(
    int page, {
    required bool recommend,
    required bool append,
  }) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final data = await ref
          .read(topicRepositoryProvider)
          .getTopicList(
            fid: key.fid,
            page: page,
            recommend: recommend,
            type: key.type,
          );
      final items = append
          ? [
              ...(ref.mounted ? state.list : const <Topic>[]),
              ...data.topicList.values,
            ]
          : data.topicList.values.toList();
      final next = ForumDetailState(
        page: page,
        maxPage: data.maxPage,
        enablePullUp: page < data.maxPage,
        list: items,
        info: data.forum,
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

/// Provider for forum recommended topics (separate from main forum list)
final forumRecommendProvider = NotifierProvider.autoDispose
    .family<ForumDetailNotifier, ForumDetailState, ForumDetailKey>(
      ForumDetailNotifier.new,
    );
