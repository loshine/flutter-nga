import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';

typedef TopicDetailKey = ({int tid, int? authorid});

/// 帖子收藏状态。帖子详情接口不返回是否已收藏，进入页面时为 [unknown]。
enum FavouriteStatus { unknown, favourited, notFavourited }

class TopicFavouriteState {
  final FavouriteStatus favourite;

  /// 收藏 / 取消收藏请求进行中
  final bool favouriteBusy;

  const TopicFavouriteState({
    this.favourite = FavouriteStatus.unknown,
    this.favouriteBusy = false,
  });

  TopicFavouriteState copyWith({
    FavouriteStatus? favourite,
    bool? favouriteBusy,
  }) {
    return TopicFavouriteState(
      favourite: favourite ?? this.favourite,
      favouriteBusy: favouriteBusy ?? this.favouriteBusy,
    );
  }
}

/// 按 `tid` 共享的帖子收藏状态，确保全帖与「只看他」视图实时同步。
class TopicFavouriteNotifier extends Notifier<TopicFavouriteState> {
  TopicFavouriteNotifier(this.tid);

  final int tid;

  @override
  TopicFavouriteState build() => const TopicFavouriteState();

  /// 从收藏列表等已知来源进入时，将初始未知状态标记为已收藏（不覆盖本页手动取消后的状态）。
  void markKnownFavourited() {
    if (state.favourite == FavouriteStatus.unknown) {
      state = state.copyWith(favourite: FavouriteStatus.favourited);
    }
  }

  /// 已收藏时取消收藏，否则（含状态未知）加入收藏，返回服务端提示。
  ///
  /// 请求进行中再次调用返回 null，不重复提交。
  Future<String?> toggleFavourite() async {
    if (state.favouriteBusy) return null;
    final remove = state.favourite == FavouriteStatus.favourited;
    state = state.copyWith(favouriteBusy: true);
    try {
      final repository = ref.read(topicRepositoryProvider);
      // 网页版删除收藏也带列表页码（默认 1），详情页没有页码，按 1 提交。
      final message = remove
          ? await repository.deleteFavouriteTopic(tid, 1)
          : await repository.addFavouriteTopic(tid);
      if (!ref.mounted) return message;
      state = state.copyWith(
        favourite: remove
            ? FavouriteStatus.notFavourited
            : FavouriteStatus.favourited,
        favouriteBusy: false,
      );
      if (remove) {
        ref.read(favouriteTopicListProvider.notifier).removeConfirmedByTid(tid);
      }
      return message;
    } catch (err) {
      if (ref.mounted) state = state.copyWith(favouriteBusy: false);
      rethrow;
    }
  }
}

final topicFavouriteProvider = NotifierProvider.autoDispose
    .family<TopicFavouriteNotifier, TopicFavouriteState, int>(
      TopicFavouriteNotifier.new,
    );

/// 按 `tid` 共享的回帖成功计数，供同一帖子的全帖与「只看他」视图共同监听。
class TopicReplyPublishedNotifier extends Notifier<int> {
  TopicReplyPublishedNotifier(this.tid);

  final int tid;

  @override
  int build() => 0;

  void notifyPublished() => state++;
}

final topicReplyPublishedTickProvider = NotifierProvider.autoDispose
    .family<TopicReplyPublishedNotifier, int, int>(
      TopicReplyPublishedNotifier.new,
    );

class TopicDetailState {
  final int currentPage;
  final int maxPage;
  final int maxFloor;
  final Topic? topic;

  /// 回帖成功且处于最后一页时递增，通知当前页自动刷新
  final int latestPageRefreshTick;

  /// 当前会话是否已经通过真实网络刷新更新过分页元数据
  final bool hasFreshMetadata;

  const TopicDetailState({
    this.currentPage = 1,
    this.maxPage = 1,
    this.maxFloor = 1,
    this.topic,
    this.latestPageRefreshTick = 0,
    this.hasFreshMetadata = false,
  });

  String? get subject => topic?.subject;

  TopicDetailState copyWith({
    int? currentPage,
    int? maxPage,
    int? maxFloor,
    Topic? topic,
    int? latestPageRefreshTick,
    bool? hasFreshMetadata,
  }) {
    return TopicDetailState(
      currentPage: currentPage ?? this.currentPage,
      maxPage: maxPage ?? this.maxPage,
      maxFloor: maxFloor ?? this.maxFloor,
      topic: topic ?? this.topic,
      latestPageRefreshTick:
          latestPageRefreshTick ?? this.latestPageRefreshTick,
      hasFreshMetadata: hasFreshMetadata ?? this.hasFreshMetadata,
    );
  }
}

class TopicDetailNotifier extends Notifier<TopicDetailState> {
  TopicDetailNotifier(this.key);

  final TopicDetailKey key;

  @override
  TopicDetailState build() {
    ref.listen<int>(topicReplyPublishedTickProvider(key.tid), (previous, next) {
      if (previous != null &&
          next != previous &&
          state.currentPage >= state.maxPage) {
        state = state.copyWith(
          latestPageRefreshTick: state.latestPageRefreshTick + 1,
        );
      }
    });
    return const TopicDetailState();
  }

  void updateMetadata({
    required int maxPage,
    required int maxFloor,
    required Topic? topic,
    bool fromCache = false,
  }) {
    final safeMaxPage = maxPage < 1 ? 1 : maxPage;
    var safeCurrentPage = state.currentPage;
    if (safeCurrentPage < 1) {
      safeCurrentPage = 1;
    } else if (safeCurrentPage > safeMaxPage) {
      safeCurrentPage = safeMaxPage;
    }
    state = state.copyWith(
      maxPage: safeMaxPage,
      maxFloor: maxFloor,
      currentPage: safeCurrentPage,
      topic: topic,
      hasFreshMetadata: fromCache ? state.hasFreshMetadata : true,
    );
  }

  void setCurrentPage(int currentPage) {
    final maxPage = state.maxPage < 1 ? 1 : state.maxPage;
    var safeCurrentPage = currentPage < 1 ? 1 : currentPage;
    if (safeCurrentPage > maxPage) {
      safeCurrentPage = maxPage;
    }
    state = state.copyWith(currentPage: safeCurrentPage);
  }

  /// 回帖成功后调用：通知同帖子下当前正处于最后一页的详情视图自动刷新。
  void notifyReplyPublished() {
    ref
        .read(topicReplyPublishedTickProvider(key.tid).notifier)
        .notifyPublished();
  }
}

final topicDetailProvider = NotifierProvider.autoDispose
    .family<TopicDetailNotifier, TopicDetailState, TopicDetailKey>(
      TopicDetailNotifier.new,
    );
