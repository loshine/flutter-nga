import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

ReadingProgressRepository? _tryReadProgressRepo(Ref ref) {
  try {
    return ref.read(readingProgressRepositoryProvider);
  } catch (_) {
    return null;
  }
}

/// 主题阅读进度内存缓存与持久化协调器（按 `tid` 分桶）。
///
/// 在内存里维护最近读写过的进度映射，使浏览历史页与帖子详情页实时同步；
/// 当本地存储尚未初始化（例如隔离的 Widget 测试）时安全降级为空。
class ReadingProgressNotifier extends Notifier<Map<int, TopicReadingProgress>> {
  @override
  Map<int, TopicReadingProgress> build() => const {};

  /// 读取指定 [tid] 的阅读进度（优先命中内存缓存，未命中则查询 Sembast）。
  Future<TopicReadingProgress?> loadProgress(int tid) async {
    if (tid <= 0) return null;
    final cached = state[tid];
    if (cached != null) return cached;
    final repo = _tryReadProgressRepo(ref);
    if (repo == null) return null;
    try {
      final progress = await repo.getReadingProgress(tid);
      if (progress != null && ref.mounted) {
        state = {...state, tid: progress};
      }
      return progress;
    } catch (err) {
      debugPrint('读取主题阅读进度失败: $err');
      return null;
    }
  }

  /// 批量加载浏览历史条目对应的阅读进度，写入内存缓存供列表项即时展示。
  Future<void> ensureLoaded(Iterable<int> tids) async {
    final missing = [
      for (final tid in {...tids})
        if (tid > 0 && !state.containsKey(tid)) tid,
    ];
    if (missing.isEmpty) return;
    final repo = _tryReadProgressRepo(ref);
    if (repo == null) return;
    try {
      final fetched = await repo.getReadingProgressMap(missing);
      if (fetched.isEmpty || !ref.mounted) return;
      state = {...state, ...fetched};
    } catch (err) {
      debugPrint('批量读取主题阅读进度失败: $err');
    }
  }

  /// 保存最新阅读进度（若页码/楼层/pid 均无变化则跳过落盘）。
  Future<void> saveProgress({
    required int tid,
    required int page,
    int? lou,
    int? pid,
  }) async {
    if (tid <= 0 || page < 1) return;
    final normalizedLou = lou != null && lou >= 0 ? lou : null;
    final normalizedPid = pid != null && pid > 0 ? pid : null;
    final current = state[tid];
    if (current != null &&
        current.page == page &&
        current.lou == normalizedLou &&
        current.pid == normalizedPid) {
      return;
    }
    final next = TopicReadingProgress(
      tid: tid,
      page: page,
      lou: normalizedLou,
      pid: normalizedPid,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    state = {...state, tid: next};
    final repo = _tryReadProgressRepo(ref);
    if (repo == null) return;
    try {
      await repo.saveReadingProgress(next);
    } catch (err) {
      debugPrint('保存主题阅读进度失败: $err');
    }
  }

  /// 清空全部自动阅读进度（不影响手动书签）。
  Future<void> clearAll() async {
    state = const {};
    final repo = _tryReadProgressRepo(ref);
    if (repo == null) return;
    try {
      await repo.clearAllReadingProgress();
    } catch (err) {
      debugPrint('清空主题阅读进度失败: $err');
    }
  }
}

final readingProgressProvider =
    NotifierProvider<ReadingProgressNotifier, Map<int, TopicReadingProgress>>(
      ReadingProgressNotifier.new,
    );

/// 已收藏书签的楼层 `pid` 集合，用于楼层卡片 O(1) 判断是否展示书签标记。
///
/// 模式与 `readTopicIdsProvider` 对齐：首次读取一次全量 key，之后增删增量更新。
class BookmarkedReplyIdsNotifier extends Notifier<Set<int>> {
  int _version = 0;

  @override
  Set<int> build() {
    Future.microtask(reload);
    return const {};
  }

  Future<void> reload() async {
    final repo = _tryReadProgressRepo(ref);
    if (repo == null) return;
    final startVersion = _version;
    try {
      final ids = await repo.getBookmarkedReplyIds();
      if (ref.mounted && _version == startVersion) {
        state = ids;
      }
    } catch (err) {
      debugPrint('读取楼层书签集合失败: $err');
    }
  }

  /// 切换楼层书签状态；返回 `true` 表示已加入书签，`false` 表示已移除书签。
  Future<bool> toggleBookmark(ReplyBookmark bookmark) async {
    final pid = bookmark.pid;
    if (pid <= 0) return false;
    _version++;
    final wasBookmarked = state.contains(pid);
    if (wasBookmarked) {
      state = {...state}..remove(pid);
      try {
        await ref
            .read(readingProgressRepositoryProvider)
            .deleteReplyBookmark(pid);
      } catch (_) {
        if (ref.mounted) state = {...state, pid};
        rethrow;
      }
      return false;
    }
    state = {...state, pid};
    try {
      await ref
          .read(readingProgressRepositoryProvider)
          .saveReplyBookmark(bookmark);
    } catch (_) {
      if (ref.mounted) state = {...state}..remove(pid);
      rethrow;
    }
    return true;
  }

  void markBookmarked(int pid) {
    if (pid <= 0 || state.contains(pid)) return;
    _version++;
    state = {...state, pid};
  }

  void markUnbookmarked(int pid) {
    if (!state.contains(pid)) return;
    _version++;
    state = {...state}..remove(pid);
  }
}

final bookmarkedReplyIdsProvider =
    NotifierProvider<BookmarkedReplyIdsNotifier, Set<int>>(
      BookmarkedReplyIdsNotifier.new,
    );
