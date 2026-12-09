import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class UserTopicsState {
  final int size;
  final int page;
  final int maxPage;
  final bool enablePullUp;
  final List<Topic> list;

  const UserTopicsState({
    this.size = 35,
    this.page = 1,
    this.maxPage = 1,
    this.enablePullUp = false,
    this.list = const [],
  });

  factory UserTopicsState.initial() => const UserTopicsState(
    size: 35,
    page: 1,
    maxPage: 1,
    enablePullUp: false,
    list: [],
  );

  UserTopicsState copyWith({
    int? size,
    int? page,
    int? maxPage,
    bool? enablePullUp,
    List<Topic>? list,
  }) {
    return UserTopicsState(
      size: size ?? this.size,
      page: page ?? this.page,
      maxPage: maxPage ?? this.maxPage,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      list: list ?? this.list,
    );
  }
}

class UserTopicsNotifier extends Notifier<UserTopicsState> {
  UserTopicsNotifier(this.authorid);

  final int authorid;

  @override
  UserTopicsState build() => UserTopicsState.initial();

  Future<UserTopicsState> refresh() => _fetchPage(1, append: false);

  Future<UserTopicsState> loadMore() =>
      _fetchPage(state.page + 1, append: true);

  Future<UserTopicsState> _fetchPage(int page, {required bool append}) async {
    final data = await ref
        .read(topicRepositoryProvider)
        .getTopicList(authorid: authorid, page: page);
    final items = append
        ? [
            ...(ref.mounted ? state.list : const <Topic>[]),
            ...data.topicList.values,
          ]
        : data.topicList.values.toList();
    final next = UserTopicsState(
      size: data.topicRows,
      page: page,
      maxPage: data.maxPage,
      enablePullUp: page < data.maxPage,
      list: items,
    );
    if (ref.mounted) state = next;
    return next;
  }
}

final userTopicsProvider = NotifierProvider.autoDispose
    .family<UserTopicsNotifier, UserTopicsState, int>(UserTopicsNotifier.new);
