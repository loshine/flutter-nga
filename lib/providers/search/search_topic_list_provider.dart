import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class SearchTopicListState {
  final int page;
  final int maxPage;
  final bool enablePullUp;
  final List<Topic> list;
  final bool isLoading;

  const SearchTopicListState({
    this.page = 1,
    this.maxPage = 1,
    this.enablePullUp = false,
    this.list = const [],
    this.isLoading = false,
  });

  SearchTopicListState copyWith({
    int? page,
    int? maxPage,
    bool? enablePullUp,
    List<Topic>? list,
    bool? isLoading,
  }) {
    return SearchTopicListState(
      page: page ?? this.page,
      maxPage: maxPage ?? this.maxPage,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      list: list ?? this.list,
      isLoading: isLoading ?? this.isLoading,
    );
  }

  factory SearchTopicListState.initial() => const SearchTopicListState();
}

/// 搜索主题结果的分桶键，按关键词、版块与是否含正文隔离状态。
typedef SearchTopicListKey = ({String keyword, int? fid, bool content});

class SearchTopicListNotifier extends Notifier<SearchTopicListState> {
  SearchTopicListNotifier(this.key);

  final SearchTopicListKey key;

  @override
  SearchTopicListState build() => SearchTopicListState.initial();

  Future<SearchTopicListState> refresh() => _fetchPage(1, append: false);

  Future<SearchTopicListState> loadMore() {
    if (state.isLoading) return Future.value(state);
    return _fetchPage(state.page + 1, append: true);
  }

  Future<SearchTopicListState> _fetchPage(
    int page, {
    required bool append,
  }) async {
    state = state.copyWith(isLoading: true);
    try {
      final data = await ref
          .read(topicRepositoryProvider)
          .searchTopic(key.keyword, key.fid, key.content, page);
      final items = append
          ? [
              ...(ref.mounted ? state.list : const <Topic>[]),
              ...data.topicList.values,
            ]
          : data.topicList.values.toList();
      final next = SearchTopicListState(
        page: page,
        maxPage: data.maxPage,
        enablePullUp: page < data.maxPage,
        list: items,
        isLoading: false,
      );
      if (ref.mounted) state = next;
      return next;
    } catch (err) {
      if (ref.mounted) state = state.copyWith(isLoading: false);
      rethrow;
    }
  }
}

final searchTopicListProvider = NotifierProvider.autoDispose
    .family<SearchTopicListNotifier, SearchTopicListState, SearchTopicListKey>(
      SearchTopicListNotifier.new,
    );
