import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';

class TopicHistoryListState {
  final int page;
  final bool enablePullUp;
  final Map<String, List<TopicHistory>> dateTopicHistoryMap;

  /// 按日期分组展平后的渲染列表（日期标题 + 历史条目），按状态实例缓存一次。
  late final List<dynamic> list = [
    for (final entry in dateTopicHistoryMap.entries) ...[
      entry.key,
      ...entry.value,
    ],
  ];

  bool get isEmpty => dateTopicHistoryMap.isEmpty;

  TopicHistoryListState({
    this.page = 1,
    this.enablePullUp = false,
    this.dateTopicHistoryMap = const {},
  });

  TopicHistoryListState copyWith({
    int? page,
    bool? enablePullUp,
    Map<String, List<TopicHistory>>? dateTopicHistoryMap,
  }) {
    return TopicHistoryListState(
      page: page ?? this.page,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      dateTopicHistoryMap: dateTopicHistoryMap ?? this.dateTopicHistoryMap,
    );
  }

  factory TopicHistoryListState.initial() => TopicHistoryListState(
    page: 1,
    enablePullUp: false,
    dateTopicHistoryMap: {},
  );
}

typedef _PendingHistoryDeletion = ({
  String dateKey,
  TopicHistory history,
  int index,
});

class TopicHistoryListNotifier extends Notifier<TopicHistoryListState> {
  final _limit = 20;
  final _formatter = DateFormat('yyyy-MM-dd');
  final _pending = <int, _PendingHistoryDeletion>{};
  TopicRepository? _cachedRepository;

  TopicRepository get _repository {
    final cached = _cachedRepository;
    if (cached != null) return cached;
    final repo = ref.read(topicRepositoryProvider);
    _cachedRepository = repo;
    return repo;
  }

  bool get hasPendingDeletion => _pending.isNotEmpty;

  @override
  TopicHistoryListState build() => TopicHistoryListState.initial();

  int get _offset => state.page * 20;

  void _appendHistories(
    Map<String, List<TopicHistory>> map,
    List<TopicHistory> histories, {
    Set<int>? seenIds,
  }) {
    for (final history in histories) {
      final id = history.id;
      if (seenIds != null && id != null && !seenIds.add(id)) {
        continue;
      }
      final date = DateTime.fromMillisecondsSinceEpoch(history.time!);
      final dateString = _formatter.format(date);
      map.putIfAbsent(dateString, () => []).add(history);
    }
  }

  Future<TopicHistoryListState> refresh() async {
    await commitAllDeletions();
    if (!ref.mounted) return TopicHistoryListState.initial();
    List<TopicHistory> histories = await _repository.getTopicHistories(
      _limit,
      0,
    );
    if (!ref.mounted) return TopicHistoryListState.initial();
    final map = <String, List<TopicHistory>>{};
    _appendHistories(map, histories);
    state = TopicHistoryListState(
      page: 1,
      enablePullUp: histories.length == _limit,
      dateTopicHistoryMap: map,
    );
    return state;
  }

  Future<TopicHistoryListState> loadMore() async {
    List<TopicHistory> histories = await _repository.getTopicHistories(
      _limit,
      _offset,
    );
    if (!ref.mounted) return TopicHistoryListState.initial();
    if (histories.isEmpty) {
      state = state.copyWith(page: state.page + 1, enablePullUp: false);
      return state;
    }
    final seenIds = <int>{
      ..._pending.keys,
      for (final items in state.dateTopicHistoryMap.values)
        for (final item in items) ?item.id,
    };
    final incoming = <String, List<TopicHistory>>{};
    _appendHistories(incoming, histories, seenIds: seenIds);
    final map = Map<String, List<TopicHistory>>.of(state.dateTopicHistoryMap);
    for (final entry in incoming.entries) {
      final existing = map[entry.key];
      map[entry.key] = existing == null
          ? entry.value
          : [...existing, ...entry.value];
    }
    state = TopicHistoryListState(
      page: state.page + 1,
      enablePullUp: histories.length == _limit,
      dateTopicHistoryMap: map,
    );
    return state;
  }

  /// 先从本地列表移除，等待 [commitDeletion] 或 [undoDeletion]。
  void removeLocally(TopicHistory history) {
    final id = history.id;
    if (id == null) return;
    _cachedRepository ??= ref.read(topicRepositoryProvider);
    final map = <String, List<TopicHistory>>{};
    for (final entry in state.dateTopicHistoryMap.entries) {
      final index = entry.value.indexWhere((it) => it.id == id);
      if (index > -1) {
        _pending[id] = (dateKey: entry.key, history: history, index: index);
        if (entry.value.length > 1) {
          map[entry.key] = entry.value.where((it) => it.id != id).toList();
        }
      } else {
        map[entry.key] = entry.value;
      }
    }
    state = state.copyWith(dateTopicHistoryMap: map);
  }

  /// 撤销单条历史删除，按原日期组与位置插回。
  void undoDeletion(int id) {
    final pending = _pending.remove(id);
    if (pending == null) return;
    _restore(pending);
  }

  /// 提交单条历史删除到本地数据库；失败时插回列表并抛出错误。
  Future<void> commitDeletion(int id) async {
    final pending = _pending.remove(id);
    if (pending == null) return;
    final link = ref.mounted ? ref.keepAlive() : null;
    final readTopicIds = ref.mounted
        ? ref.read(readTopicIdsProvider.notifier)
        : null;
    try {
      await _repository.deleteTopicHistoryById(id);
      readTopicIds?.reload();
    } catch (_) {
      if (ref.mounted) _restore(pending);
      rethrow;
    } finally {
      link?.close();
    }
  }

  /// 离开页面时立即提交全部待删历史。
  Future<Object?> commitAllDeletions() async {
    final link = ref.mounted ? ref.keepAlive() : null;
    Object? firstError;
    try {
      for (final id in [..._pending.keys]) {
        try {
          await commitDeletion(id);
        } catch (err) {
          firstError ??= err;
        }
      }
      return firstError;
    } finally {
      link?.close();
    }
  }

  void _restore(_PendingHistoryDeletion pending) {
    final map = <String, List<TopicHistory>>{
      for (final entry in state.dateTopicHistoryMap.entries)
        entry.key: [...entry.value],
    };
    final list = map.putIfAbsent(pending.dateKey, () => []);
    if (!list.any((it) => it.id == pending.history.id)) {
      final index = pending.index.clamp(0, list.length);
      list.insert(index, pending.history);
    }
    state = state.copyWith(dateTopicHistoryMap: map);
  }

  Future<int> clean() async {
    _pending.clear();
    final link = ref.mounted ? ref.keepAlive() : null;
    final readTopicIds = ref.mounted
        ? ref.read(readTopicIdsProvider.notifier)
        : null;
    try {
      final count = await _repository.deleteAllTopicHistory();
      if (ref.mounted) {
        state = TopicHistoryListState.initial();
      }
      readTopicIds?.reload();
      return count;
    } finally {
      link?.close();
    }
  }
}

/// 离开页面即释放，避免切走 Tab 后整张历史列表常驻内存。
final topicHistoryListProvider =
    NotifierProvider.autoDispose<
      TopicHistoryListNotifier,
      TopicHistoryListState
    >(TopicHistoryListNotifier.new);
