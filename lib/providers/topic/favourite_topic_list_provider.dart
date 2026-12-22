import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';

class FavouriteTopicListState {
  final int size;
  final int page;
  final int maxPage;
  final bool enablePullUp;
  final List<Topic> list;
  final bool isLoading;

  const FavouriteTopicListState({
    this.size = 35,
    this.page = 1,
    this.maxPage = 1,
    this.enablePullUp = false,
    this.list = const [],
    this.isLoading = false,
  });

  FavouriteTopicListState copyWith({
    int? size,
    int? page,
    int? maxPage,
    bool? enablePullUp,
    List<Topic>? list,
    bool? isLoading,
  }) {
    return FavouriteTopicListState(
      size: size ?? this.size,
      page: page ?? this.page,
      maxPage: maxPage ?? this.maxPage,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      list: list ?? this.list,
      isLoading: isLoading ?? this.isLoading,
    );
  }

  factory FavouriteTopicListState.initial() => const FavouriteTopicListState();
}

/// 已从列表移除、等待提交到服务端的收藏删除（`index` 为移除前位置，撤销或失败时按原位插回）
typedef _PendingDeletion = ({Topic topic, int index});

/// 收藏条目的标识。同一帖子的主楼与单条回复可以分别收藏，只用 tid 无法区分。
typedef FavouriteItemKey = ({int? tid, int? pid});

extension FavouriteTopicKey on Topic {
  FavouriteItemKey get favouriteKey => (tid: tid, pid: reply?.validPid);
}

/// 单个收藏夹的帖子列表，按收藏夹 id 分桶。
class FavouriteTopicListNotifier extends Notifier<FavouriteTopicListState> {
  FavouriteTopicListNotifier(this.folderId);

  final int folderId;

  /// 待提交的删除。删除先只改本地列表，撤销窗口结束后再调接口，
  /// 这样撤销能真正恢复原状（重新收藏会改变排序）。
  final _pending = <FavouriteItemKey, _PendingDeletion>{};

  /// 已发出、尚未返回的删除或移动请求。刷新前必须等它们完成，否则服务端还没删掉，
  /// 刷新结果会把条目带回来，之后删除成功也不会再移除。
  final _inFlight = <Future<void>>{};

  /// 有待删条目或在途请求时保活，全部结算后自动放行 `autoDispose`。
  KeepAliveLink? _mutationKeepAlive;

  @override
  FavouriteTopicListState build() => FavouriteTopicListState.initial();

  bool get hasPendingDeletion => _pending.isNotEmpty;

  void _syncKeepAlive() {
    if (_pending.isNotEmpty || _inFlight.isNotEmpty) {
      if (_mutationKeepAlive == null && ref.mounted) {
        _mutationKeepAlive = ref.keepAlive();
      }
    } else {
      _mutationKeepAlive?.close();
      _mutationKeepAlive = null;
    }
  }

  /// 先从本地列表移除，等待 [commitDeletion] 或 [undoDeletion]。
  void removeLocally(Topic topic) {
    if (topic.tid == null) return;
    final removed = _take(topic.favouriteKey);
    if (removed == null) return;
    _pending[topic.favouriteKey] = removed;
    _syncKeepAlive();
  }

  /// 撤销删除：按原位置插回。
  void undoDeletion(Topic topic) {
    final pending = _pending.remove(topic.favouriteKey);
    _syncKeepAlive();
    if (pending != null) _restore(pending);
  }

  /// 提交删除到服务端；失败时插回列表并抛出错误。已提交或已撤销时返回 null。
  Future<String?> commitDeletion(Topic topic) async {
    final (:tid, :pid) = topic.favouriteKey;
    final pending = _pending.remove(topic.favouriteKey);
    if (tid == null || pending == null) return null;
    return _trackRemoval(
      pending,
      ref
          .read(topicRepositoryProvider)
          .deleteFavouriteTopic(tid, folderId, pid: pid),
    );
  }

  /// 移动到 [target]（为 null 时新建收藏夹），返回实际移入的收藏夹。
  /// 先从本地列表移除，失败时插回并抛出错误。
  Future<FavouriteFolder?> moveTopic(
    Topic topic,
    FavouriteFolder? target,
  ) async {
    final (:tid, :pid) = topic.favouriteKey;
    final removed = _take(topic.favouriteKey);
    if (tid == null || removed == null) throw '帖子已不在当前收藏夹';
    return _trackRemoval(
      removed,
      ref
          .read(favouriteFolderListProvider.notifier)
          .saveTopic(tid, pid: pid, target: target, sourceId: folderId),
    );
  }

  /// 等待已从本地移除的条目在服务端生效，失败时插回列表并抛出错误。
  Future<T> _trackRemoval<T>(
    _PendingDeletion removed,
    Future<T> request,
  ) async {
    final tracked = request.then<void>((_) {}, onError: (_) {});
    _inFlight.add(tracked);
    _syncKeepAlive();
    try {
      return await request;
    } catch (err) {
      if (ref.mounted) _restore(removed);
      rethrow;
    } finally {
      _inFlight.remove(tracked);
      _syncKeepAlive();
    }
  }

  /// 提交全部待删条目，并等待已在进行中的删除请求结束；
  /// 返回本次提交的第一个错误（全部成功为 null）。
  Future<Object?> commitAllDeletions() async {
    if (_pending.isEmpty && _inFlight.isEmpty) return null;
    Object? firstError;
    for (final pending in [..._pending.values]) {
      try {
        await commitDeletion(pending.topic);
      } catch (err) {
        firstError ??= err;
      }
    }
    await Future.wait([..._inFlight]);
    return firstError;
  }

  int _indexOf(FavouriteItemKey key) =>
      state.list.indexWhere((t) => t.favouriteKey == key);

  /// 从本地列表取出条目，不在列表中时返回 null；[_restore] 可将其插回原位。
  _PendingDeletion? _take(FavouriteItemKey key) {
    final index = _indexOf(key);
    if (index < 0) return null;
    final topic = state.list[index];
    state = state.copyWith(list: [...state.list]..removeAt(index));
    return (topic: topic, index: index);
  }

  void _restore(_PendingDeletion pending) {
    if (_indexOf(pending.topic.favouriteKey) >= 0) return;
    final index = pending.index.clamp(0, state.list.length);
    state = state.copyWith(list: [...state.list]..insert(index, pending.topic));
  }

  /// 刷新 / 翻页前先提交待删条目，否则服务端数据会把它们带回来；
  /// 提交失败的条目会随刷新结果重新出现。
  Future<void> _flushBeforeLoading() async {
    final err = await commitAllDeletions();
    if (err != null) debugPrint('提交收藏删除失败: $err');
  }

  /// 详情页已成功取消收藏或移走帖子时直接从本地列表移除（不再进入待撤销队列）。
  void removeConfirmedByTid(int tid) {
    final key = (tid: tid, pid: null);
    _pending.remove(key);
    _syncKeepAlive();
    _take(key);
  }

  Future<FavouriteTopicListState> refresh() async {
    final session = ref.read(accountSessionVersionProvider);
    await _flushBeforeLoading();
    if (!ref.mounted || ref.read(accountSessionVersionProvider) != session) {
      return FavouriteTopicListState.initial();
    }
    state = state.copyWith(isLoading: true);
    try {
      TopicListData data = await ref
          .read(topicRepositoryProvider)
          .getFavouriteTopicList(folderId, 1);
      if (!ref.mounted || ref.read(accountSessionVersionProvider) != session) {
        return FavouriteTopicListState.initial();
      }
      state = FavouriteTopicListState(
        size: data.topicRows,
        page: 1,
        maxPage: data.maxPage,
        enablePullUp: 1 < data.maxPage,
        list: data.topicList.values.toList(),
        isLoading: false,
      );
      return state;
    } catch (err) {
      if (ref.mounted && ref.read(accountSessionVersionProvider) == session) {
        state = state.copyWith(isLoading: false);
      }
      rethrow;
    }
  }

  Future<FavouriteTopicListState> loadMore() async {
    if (state.isLoading) return state;
    final session = ref.read(accountSessionVersionProvider);
    await _flushBeforeLoading();
    if (!ref.mounted || ref.read(accountSessionVersionProvider) != session) {
      return FavouriteTopicListState.initial();
    }
    state = state.copyWith(isLoading: true);
    try {
      TopicListData data = await ref
          .read(topicRepositoryProvider)
          .getFavouriteTopicList(folderId, state.page + 1);
      if (!ref.mounted || ref.read(accountSessionVersionProvider) != session) {
        return FavouriteTopicListState.initial();
      }
      final loadedKeys = {for (final t in state.list) t.favouriteKey};
      state = FavouriteTopicListState(
        size: data.topicRows,
        page: state.page + 1,
        maxPage: data.maxPage,
        enablePullUp: state.page + 1 < data.maxPage,
        // 删除后服务端分页前移，下一页可能与已加载内容重叠，按条目去重
        list: [
          ...state.list,
          ...data.topicList.values.where(
            (t) => !loadedKeys.contains(t.favouriteKey),
          ),
        ],
        isLoading: false,
      );
      return state;
    } catch (err) {
      if (ref.mounted && ref.read(accountSessionVersionProvider) == session) {
        state = state.copyWith(isLoading: false);
      }
      rethrow;
    }
  }
}

/// 离开页面即释放，避免常驻内存或在切换账号后残留旧账号的收藏列表。
final favouriteTopicListProvider = NotifierProvider.autoDispose
    .family<FavouriteTopicListNotifier, FavouriteTopicListState, int>(
      FavouriteTopicListNotifier.new,
    );
