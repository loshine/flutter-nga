import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class UserRepliesState {
  final int size;
  final int page;
  final bool enablePullUp;
  final List<Topic> list;

  const UserRepliesState({
    this.size = 20,
    this.page = 1,
    this.enablePullUp = false,
    this.list = const [],
  });

  factory UserRepliesState.initial() =>
      const UserRepliesState(size: 20, page: 1, enablePullUp: false, list: []);

  UserRepliesState copyWith({
    int? size,
    int? page,
    bool? enablePullUp,
    List<Topic>? list,
  }) {
    return UserRepliesState(
      size: size ?? this.size,
      page: page ?? this.page,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      list: list ?? this.list,
    );
  }
}

class UserRepliesNotifier extends Notifier<UserRepliesState> {
  UserRepliesNotifier(this.authorid);

  final int authorid;

  @override
  UserRepliesState build() => UserRepliesState.initial();

  Future<UserRepliesState> refresh() => _fetchPage(1, append: false);

  Future<UserRepliesState> loadMore() =>
      _fetchPage(state.page + 1, append: true);

  Future<UserRepliesState> _fetchPage(int page, {required bool append}) async {
    final data = await ref
        .read(topicRepositoryProvider)
        .getUserReplies(authorid, page);
    final items = append
        ? [
            ...(ref.mounted ? state.list : const <Topic>[]),
            ...data.topicList.values,
          ]
        : data.topicList.values.toList();
    final next = UserRepliesState(
      size: data.rRows,
      page: page,
      enablePullUp: append
          ? items.length == data.rRows * page
          : data.topicList.length == data.rRows,
      list: items,
    );
    if (ref.mounted) state = next;
    return next;
  }
}

final userRepliesProvider = NotifierProvider.autoDispose
    .family<UserRepliesNotifier, UserRepliesState, int>(
      UserRepliesNotifier.new,
    );
