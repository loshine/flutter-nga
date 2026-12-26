import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

typedef TopicDetailKey = ({int tid, int? authorid});

/// 帖子收藏状态。帖子详情接口不返回是否已收藏，进入页面时为 [unknown]。
enum FavouriteStatus { unknown, favourited, notFavourited }

class TopicFavouriteState {
  final FavouriteStatus favourite;

  /// 已收藏时帖子所在的收藏夹；未知时为 null。
  final int? folderId;

  /// 收藏 / 取消收藏请求进行中
  final bool favouriteBusy;

  const TopicFavouriteState({
    this.favourite = FavouriteStatus.unknown,
    this.folderId,
    this.favouriteBusy = false,
  });

  TopicFavouriteState withBusy(bool busy) => TopicFavouriteState(
    favourite: favourite,
    folderId: folderId,
    favouriteBusy: busy,
  );
}

/// 按 `tid` 共享的帖子收藏状态，确保全帖与「只看他」视图实时同步。
class TopicFavouriteNotifier extends Notifier<TopicFavouriteState> {
  TopicFavouriteNotifier(this.tid);

  final int tid;

  @override
  TopicFavouriteState build() {
    // 收藏状态与收藏夹 id 属于当前账号，切换账号后回到未知状态。
    ref.watch(accountSessionVersionProvider);
    return const TopicFavouriteState();
  }

  /// 从收藏夹 [folderId] 的列表进入时，将初始未知状态标记为已收藏（不覆盖本页手动取消后的状态）。
  void markKnownFavourited(int folderId) {
    if (state.favourite == FavouriteStatus.unknown) {
      state = TopicFavouriteState(
        favourite: FavouriteStatus.favourited,
        folderId: folderId,
      );
    }
  }

  /// 已收藏时从所在收藏夹移除，否则（含状态未知）加入默认收藏夹，返回服务端提示。
  ///
  /// 请求进行中再次调用返回 null，不重复提交。
  Future<String?> toggleFavourite() async {
    if (state.favouriteBusy) return null;
    final session = ref.read(accountSessionVersionProvider);
    bool isCurrent() =>
        ref.mounted && ref.read(accountSessionVersionProvider) == session;

    final repository = ref.read(topicRepositoryProvider);
    final folderNotifier = ref.read(favouriteFolderListProvider.notifier);
    final remove = state.favourite == FavouriteStatus.favourited;
    state = state.withBusy(true);
    try {
      // 收藏夹未知时取默认夹（排在首位）；它可能已在网页端改变，所以总是重新加载。
      final folderId =
          state.folderId ?? (await folderNotifier.refresh()).firstOrNull?.id;

      if (!remove) {
        final message = await repository.addFavouriteTopic(
          tid,
          folderId ?? FavouriteFolder.createNewId,
        );
        if (isCurrent()) {
          state = TopicFavouriteState(
            favourite: FavouriteStatus.favourited,
            folderId: folderId,
          );
        }
        return message;
      }

      if (folderId == null) throw '没有找到帖子所在的收藏夹';
      final message = await repository.deleteFavouriteTopic(
        tid,
        folderId,
        pid: null,
      );
      if (isCurrent()) {
        state = const TopicFavouriteState(
          favourite: FavouriteStatus.notFavourited,
        );
        _removeFromList(folderId);
      }
      return message;
    } catch (_) {
      if (isCurrent()) state = state.withBusy(false);
      rethrow;
    }
  }

  /// 收藏到 [target]；已知帖子在其他收藏夹时改为移动。
  /// 返回提示文案。
  ///
  /// 请求进行中再次调用，或 [target] 就是当前所在收藏夹时返回 null，不提交。
  Future<String?> favouriteTo(FavouriteTarget target) async {
    final sourceId = state.folderId;
    if (state.favouriteBusy) return null;
    if (target case ExistingFolderTarget(:final folder)
        when folder.id == sourceId) {
      return null;
    }
    final session = ref.read(accountSessionVersionProvider);
    bool isCurrent() =>
        ref.mounted && ref.read(accountSessionVersionProvider) == session;

    state = state.withBusy(true);
    try {
      final result = await ref
          .read(favouriteFolderListProvider.notifier)
          .saveTopic(tid, target: target, sourceId: sourceId);
      if (isCurrent()) {
        final folder = result.folder;
        // 没查到新建的收藏夹时回到未知状态，否则取消收藏会误删默认夹里的帖子。
        state = folder == null
            ? const TopicFavouriteState()
            : TopicFavouriteState(
                favourite: FavouriteStatus.favourited,
                folderId: folder.id,
              );
        if (sourceId != null) _removeFromList(sourceId);
      }
      return favouriteSavedMessage(result, moved: sourceId != null);
    } catch (_) {
      if (isCurrent()) state = state.withBusy(false);
      rethrow;
    }
  }

  void _removeFromList(int folderId) {
    final listProvider = favouriteTopicListProvider(folderId);
    if (ref.read(listProvider.exists)) {
      ref.read(listProvider.notifier).removeConfirmedByTid(tid);
    }
  }
}

final topicFavouriteProvider = NotifierProvider.autoDispose
    .family<TopicFavouriteNotifier, TopicFavouriteState, int>(
      TopicFavouriteNotifier.new,
    );

/// 按 `tid` 共享的回帖成功计数，供同一帖子的全帖与「只看他」视图直接监听。
class TopicReplyPublishedNotifier extends Notifier<int> {
  TopicReplyPublishedNotifier(int _);

  @override
  int build() => 0;

  void notifyPublished() => state++;
}

final topicReplyPublishedTickProvider = NotifierProvider.autoDispose
    .family<TopicReplyPublishedNotifier, int, int>(
      TopicReplyPublishedNotifier.new,
    );

/// 按 `tid` 共享的楼层编辑成功计数，用于触发当前浏览页刷新并使同帖已访问页缓存失效。
final topicReplyEditedTickProvider = NotifierProvider.autoDispose
    .family<TopicReplyPublishedNotifier, int, int>(
      TopicReplyPublishedNotifier.new,
    );

class TopicDetailState {
  final int currentPage;
  final int maxPage;
  final int maxFloor;
  final int replyPageRows;
  final Topic? topic;
  final String? fallbackSubject;
  final bool preferFallbackSubject;

  const TopicDetailState({
    this.currentPage = 1,
    this.maxPage = 1,
    this.maxFloor = 1,
    this.replyPageRows = 20,
    this.topic,
    this.fallbackSubject,
    this.preferFallbackSubject = false,
  });

  String? get subject => topic?.subject;

  /// 当前视图最终展示的帖子标题：只看他优先保留原帖路由标题，全帖优先使用接口标题。
  String? get displaySubject => resolveDisplaySubject(
    preferFallback: preferFallbackSubject,
    routeSubject: fallbackSubject,
    stateSubject: subject,
  );

  static String? resolveDisplaySubject({
    required bool preferFallback,
    required String? routeSubject,
    required String? stateSubject,
  }) {
    return preferFallback
        ? code_utils.firstNonBlank(routeSubject, stateSubject)
        : code_utils.firstNonBlank(stateSubject, routeSubject);
  }

  TopicDetailState copyWith({
    int? currentPage,
    int? maxPage,
    int? maxFloor,
    int? replyPageRows,
    Topic? topic,
    String? fallbackSubject,
    bool? preferFallbackSubject,
  }) {
    return TopicDetailState(
      currentPage: currentPage ?? this.currentPage,
      maxPage: maxPage ?? this.maxPage,
      maxFloor: maxFloor ?? this.maxFloor,
      replyPageRows: replyPageRows ?? this.replyPageRows,
      topic: topic ?? this.topic,
      fallbackSubject: fallbackSubject ?? this.fallbackSubject,
      preferFallbackSubject:
          preferFallbackSubject ?? this.preferFallbackSubject,
    );
  }
}

class TopicDetailNotifier extends Notifier<TopicDetailState> {
  TopicDetailNotifier(this.key);

  /// 单帖子会话内最多保活的最近访问分页数据数，避免连续翻阅长楼时内存无限增长。
  static const int maxRetainedPages = 6;

  final TopicDetailKey key;
  final Map<int, ProviderSubscription<TopicSinglePageState>> _retainedPages =
      {};

  @visibleForTesting
  List<int> get retainedPages => _retainedPages.keys.toList(growable: false);

  @override
  TopicDetailState build() {
    ref.onDispose(_retainedPages.clear);
    ref.listen<int>(topicReplyEditedTickProvider(key.tid), (_, _) {});
    return TopicDetailState(preferFallbackSubject: key.authorid != null);
  }

  /// 在当前帖子会话存活期间按 LRU 保活最近访问的 [maxRetainedPages] 页数据缓存；
  /// 超限时淘汰最久未访问页，退出帖子时自动全部释放。
  void retainPage(int page) {
    if (page < 1) return;
    final existing = _retainedPages.remove(page);
    if (existing != null) {
      _retainedPages[page] = existing;
      return;
    }
    _retainedPages[page] = ref.listen(
      topicSinglePageProvider((
        tid: key.tid,
        page: page,
        authorid: key.authorid,
      )),
      (_, _) {},
    );
    _evictOverflowPages(page);
  }

  void _evictOverflowPages(int protectedPage) {
    while (_retainedPages.length > maxRetainedPages) {
      final victim = _retainedPages.keys.firstWhereOrNull(
        (candidate) =>
            candidate != protectedPage && candidate != state.currentPage,
      );
      if (victim == null) break;
      _retainedPages.remove(victim)?.close();
    }
  }

  void setFallbackSubject(String? subject) {
    final normalized = code_utils.firstNonBlank(subject, null);
    if (normalized == null || normalized == state.fallbackSubject) return;
    state = state.copyWith(fallbackSubject: normalized);
  }

  void updateMetadata({
    required int maxPage,
    required int maxFloor,
    int? replyPageRows,
    required Topic? topic,
    String? fallbackSubject,
  }) {
    final safeMaxPage = maxPage < 1 ? 1 : maxPage;
    var safeCurrentPage = state.currentPage;
    if (safeCurrentPage < 1) {
      safeCurrentPage = 1;
    } else if (safeCurrentPage > safeMaxPage) {
      safeCurrentPage = safeMaxPage;
    }
    _retainedPages.removeWhere((p, sub) {
      if (p <= safeMaxPage) return false;
      sub.close();
      return true;
    });
    state = state.copyWith(
      maxPage: safeMaxPage,
      maxFloor: maxFloor,
      replyPageRows: replyPageRows != null && replyPageRows > 0
          ? replyPageRows
          : null,
      currentPage: safeCurrentPage,
      topic: topic,
      fallbackSubject: fallbackSubject,
    );
  }

  /// 同步单页刷新结果到详情元数据；若越界回退到更小末页，收敛已缓存页的 `maxPage`。
  void syncFromPage(int page, TopicSinglePageState pageState) {
    retainPage(page);
    if (pageState.replyList.isEmpty && pageState.maxPage < page) {
      for (final cachedPage in {1, pageState.maxPage}) {
        final pageProvider = topicSinglePageProvider((
          tid: key.tid,
          page: cachedPage,
          authorid: key.authorid,
        ));
        if (ref.read(pageProvider.exists)) {
          ref.read(pageProvider.notifier).clampMaxPage(pageState.maxPage);
        }
      }
    }
    final hasMainPost =
        page == 1 &&
        pageState.replyList.isNotEmpty &&
        pageState.replyList.first.isMainFloor(
          authorFiltered: key.authorid != null,
        );
    final refreshedMainSubject = hasMainPost
        ? code_utils.firstNonBlank(pageState.topic?.subject, null)
        : null;
    updateMetadata(
      maxPage: pageState.maxPage,
      maxFloor: pageState.maxFloor,
      replyPageRows: pageState.replyPageRows,
      topic: pageState.topic,
      fallbackSubject: refreshedMainSubject,
    );
  }

  /// 切到同帖已缓存页时，从当前页正文缓存恢复/合并分页元数据。
  void restoreFromCachedPage() {
    final pageProvider = topicSinglePageProvider((
      tid: key.tid,
      page: state.currentPage,
      authorid: key.authorid,
    ));
    if (!ref.read(pageProvider.exists)) return;
    final cached = ref.read(pageProvider);
    if (cached.replyList.isEmpty) return;
    if (state.topic == null || cached.maxPage > state.maxPage) {
      updateMetadata(
        maxPage: cached.maxPage > state.maxPage
            ? cached.maxPage
            : state.maxPage,
        maxFloor: cached.maxFloor > state.maxFloor
            ? cached.maxFloor
            : state.maxFloor,
        replyPageRows: cached.replyPageRows,
        topic: state.topic ?? cached.topic,
      );
    }
  }

  void setCurrentPage(int currentPage) {
    final maxPage = state.maxPage < 1 ? 1 : state.maxPage;
    var safeCurrentPage = currentPage < 1 ? 1 : currentPage;
    if (safeCurrentPage > maxPage) {
      safeCurrentPage = maxPage;
    }
    if (state.currentPage != safeCurrentPage) {
      state = state.copyWith(currentPage: safeCurrentPage);
    }
    retainPage(safeCurrentPage);
  }

  /// 以指定页码打开帖子（如深链 `read.php?tid=...&page=3`）。
  ///
  /// 在接口返回真实总页数前，先将 `maxPage` 扩展到至少 [page]，
  /// 避免被默认的 `maxPage = 1` 截断；后续由 [syncFromPage] 收敛。
  void openInitialPage(int page) {
    if (page < 1) return;
    final nextMaxPage = state.maxPage < page ? page : state.maxPage;
    if (state.currentPage != page || state.maxPage != nextMaxPage) {
      state = state.copyWith(currentPage: page, maxPage: nextMaxPage);
    }
    retainPage(page);
  }
}

final topicDetailProvider = NotifierProvider.autoDispose
    .family<TopicDetailNotifier, TopicDetailState, TopicDetailKey>(
      TopicDetailNotifier.new,
    );
