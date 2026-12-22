import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

/// 主题阅读进度内存缓存与持久化协调器（按 `tid` 分桶）。
///
/// - 使用版本令牌与清空代次防止在途异步读取覆盖新进度或复活已清空进度；
/// - 仅对真正落库成功的位置去重，写库失败后允许再次重试落库；
/// - 内存缓存与数据库维持相同上限，避免长会话无界增长与状态漂移。
class ReadingProgressNotifier extends Notifier<Map<int, TopicReadingProgress>> {
  static const int maxCacheEntries =
      ReadingProgressDataRepository.defaultMaxProgressCount;

  int _clearEpoch = 0;
  final Map<int, int> _tidVersion = {};
  final Map<int, TopicReadingProgress> _persisted = {};

  @override
  Map<int, TopicReadingProgress> build() => const {};

  ReadingProgressRepository? get _repoOrNull =>
      ref.read(readingProgressRepositoryOrNullProvider);

  /// 读取指定 [tid] 的阅读进度（优先命中内存缓存，未命中则查询 Sembast）。
  Future<TopicReadingProgress?> loadProgress(int tid) async {
    if (tid <= 0) return null;
    final cached = state[tid];
    if (cached != null) return cached;
    final repo = _repoOrNull;
    if (repo == null) return null;

    final startEpoch = _clearEpoch;
    final startVersion = _tidVersion[tid] ?? 0;
    try {
      final progress = await repo.getReadingProgress(tid);
      if (!ref.mounted) return progress;
      if (_clearEpoch != startEpoch) return state[tid];
      if ((_tidVersion[tid] ?? 0) != startVersion) return state[tid];
      if (progress != null) {
        _persisted[tid] = progress;
        state = _putWithCap(state, tid, progress);
      }
      return progress;
    } catch (err) {
      debugPrint('读取主题阅读进度失败: $err');
      return state[tid];
    }
  }

  /// 批量加载浏览历史条目对应的阅读进度，仅填充当前仍缺失且未并发变更的 `tid`。
  Future<void> ensureLoaded(Iterable<int> tids) async {
    final missing = [
      for (final tid in {...tids})
        if (tid > 0 && !state.containsKey(tid)) tid,
    ];
    if (missing.isEmpty) return;
    final repo = _repoOrNull;
    if (repo == null) return;

    final startEpoch = _clearEpoch;
    final startVersions = {
      for (final tid in missing) tid: _tidVersion[tid] ?? 0,
    };
    try {
      final fetched = await repo.getReadingProgressMap(missing);
      if (!ref.mounted || _clearEpoch != startEpoch || fetched.isEmpty) return;
      var next = Map<int, TopicReadingProgress>.of(state);
      var changed = false;
      for (final entry in fetched.entries) {
        final tid = entry.key;
        if (next.containsKey(tid)) continue;
        if ((_tidVersion[tid] ?? 0) != startVersions[tid]) continue;
        next[tid] = entry.value;
        _persisted[tid] = entry.value;
        changed = true;
      }
      if (!changed) return;
      state = _trimToCap(next);
    } catch (err) {
      debugPrint('批量读取主题阅读进度失败: $err');
    }
  }

  /// 保存最新阅读进度（仅当与已落库位置一致时去重；写库失败不锁定去重状态）。
  ///
  /// [keepDeeperPage] 为 `true` 时，若已有进度的页码大于 [page] 则放弃本次写入，
  /// 用于用户重新进帖、尚未续读或翻页时保护原进度。
  Future<void> saveProgress({
    required int tid,
    required int page,
    int? lou,
    int? pid,
    bool keepDeeperPage = false,
  }) async {
    if (tid <= 0 || page < 1) return;
    if (keepDeeperPage) {
      // 「关闭」模式等入口不会预先读取进度，必须查库确认，不能只看内存缓存。
      final startEpoch = _clearEpoch;
      final existing = await loadProgress(tid);
      if (!ref.mounted || _clearEpoch != startEpoch) return;
      if (existing != null && existing.page > page) return;
    }
    final normalizedLou = lou != null && lou >= 0 ? lou : null;
    final normalizedPid = pid != null && pid > 0 ? pid : null;

    final persisted = _persisted[tid];
    if (persisted != null &&
        persisted.page == page &&
        persisted.lou == normalizedLou &&
        persisted.pid == normalizedPid) {
      return;
    }

    final opVersion = (_tidVersion[tid] ?? 0) + 1;
    _tidVersion[tid] = opVersion;
    final startEpoch = _clearEpoch;
    final previousInMemory = state[tid];

    final next = TopicReadingProgress(
      tid: tid,
      page: page,
      lou: normalizedLou,
      pid: normalizedPid,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    state = _putWithCap(state, tid, next);

    final repo = _repoOrNull;
    if (repo == null) {
      _persisted[tid] = next;
      return;
    }
    try {
      await repo.saveReadingProgress(next);
      if (ref.mounted &&
          _clearEpoch == startEpoch &&
          _tidVersion[tid] == opVersion) {
        _persisted[tid] = next;
      }
    } catch (err) {
      debugPrint('保存主题阅读进度失败: $err');
      // 仅当期间无更新操作时回滚内存态，且不更新 _persisted，确保后续同位置可重试落库。
      if (ref.mounted &&
          _clearEpoch == startEpoch &&
          _tidVersion[tid] == opVersion) {
        final rolled = Map<int, TopicReadingProgress>.of(state);
        if (previousInMemory != null) {
          rolled[tid] = previousInMemory;
        } else {
          rolled.remove(tid);
        }
        state = rolled;
      }
    }
  }

  /// 清空全部自动阅读进度（不影响手动书签）；数据库删除失败会向上抛出。
  Future<void> clearAll() async {
    final repo = _repoOrNull;
    if (repo != null) {
      await repo.clearAllReadingProgress();
    }
    _clearEpoch++;
    _tidVersion.clear();
    _persisted.clear();
    if (ref.mounted) {
      state = const {};
    }
  }

  Map<int, TopicReadingProgress> _putWithCap(
    Map<int, TopicReadingProgress> current,
    int tid,
    TopicReadingProgress progress,
  ) {
    final next = Map<int, TopicReadingProgress>.of(current);
    next[tid] = progress;
    return _trimToCap(next, protectedTid: tid);
  }

  Map<int, TopicReadingProgress> _trimToCap(
    Map<int, TopicReadingProgress> map, {
    int? protectedTid,
  }) {
    if (map.length <= maxCacheEntries) return map;
    final entries = map.entries.toList()
      ..sort((a, b) {
        final timeCmp = a.value.updatedAt.compareTo(b.value.updatedAt);
        if (timeCmp != 0) return timeCmp;
        return a.key.compareTo(b.key);
      });
    var overflow = map.length - maxCacheEntries;
    for (final entry in entries) {
      if (overflow <= 0) break;
      if (entry.key == protectedTid) continue;
      map.remove(entry.key);
      _persisted.remove(entry.key);
      overflow--;
    }
    return map;
  }
}

final readingProgressProvider =
    NotifierProvider<ReadingProgressNotifier, Map<int, TopicReadingProgress>>(
      ReadingProgressNotifier.new,
    );

/// 书签删除撤销令牌：绑定清空代次与该 `pid` 的操作序号，防止旧撤销覆盖新操作。
typedef BookmarkUndoToken = ({int clearEpoch, int pidSeq});

/// 楼层书签的单一权威状态（有序列表 + O(1) pid 集合）。
class ReplyBookmarksState {
  ReplyBookmarksState({this.bookmarks = const [], this.initialized = false});

  final List<ReplyBookmark> bookmarks;
  final bool initialized;

  late final Set<int> ids = {for (final item in bookmarks) item.pid};

  bool get isEmpty => bookmarks.isEmpty;

  bool contains(int pid) => ids.contains(pid);
}

/// 楼层书签单一权威 Notifier：所有读写与撤销均通过此唯一入口落库后再更新状态，
/// 彻底消除多状态双向同步与延迟删除竞态。
class ReplyBookmarksNotifier extends Notifier<ReplyBookmarksState> {
  int _clearEpoch = 0;
  final Map<int, int> _pidOpSeq = {};
  Future<void>? _loadFuture;

  @override
  ReplyBookmarksState build() {
    Future.microtask(ensureLoaded);
    return ReplyBookmarksState();
  }

  ReadingProgressRepository? get _repoOrNull =>
      ref.read(readingProgressRepositoryOrNullProvider);

  /// 确保至少从本地存储加载过一次全量书签（并发调用共享同一 Future）。
  Future<void> ensureLoaded() {
    if (state.initialized) return Future.value();
    return _loadFuture ??= reload().whenComplete(() => _loadFuture = null);
  }

  /// 从本地存储刷新全量有序书签列表。
  Future<List<ReplyBookmark>> reload() async {
    final repo = _repoOrNull;
    if (repo == null) {
      if (ref.mounted && !state.initialized) {
        state = ReplyBookmarksState(bookmarks: const [], initialized: true);
      }
      return state.bookmarks;
    }
    final items = await repo.getAllReplyBookmarks();
    if (!ref.mounted) return items;
    state = ReplyBookmarksState(bookmarks: _sorted(items), initialized: true);
    return state.bookmarks;
  }

  /// 切换楼层书签状态；先落库成功后再更新权威状态，返回 `true` 表示已加入，`false` 表示已移除。
  Future<bool> toggleBookmark(ReplyBookmark bookmark) async {
    final pid = bookmark.pid;
    if (pid <= 0 || bookmark.tid <= 0) return false;
    await ensureLoaded();
    if (!ref.mounted) return false;

    final repo = _repoOrNull;
    final wasBookmarked = state.contains(pid);
    _pidOpSeq[pid] = (_pidOpSeq[pid] ?? 0) + 1;

    if (wasBookmarked) {
      if (repo != null) {
        await repo.deleteReplyBookmark(pid);
      }
      if (!ref.mounted) return false;
      state = ReplyBookmarksState(
        bookmarks: [
          for (final item in state.bookmarks)
            if (item.pid != pid) item,
        ],
        initialized: true,
      );
      return false;
    }

    if (repo != null) {
      await repo.saveReplyBookmark(bookmark);
    }
    if (!ref.mounted) return true;
    state = ReplyBookmarksState(
      bookmarks: _sorted([
        bookmark,
        for (final item in state.bookmarks)
          if (item.pid != pid) item,
      ]),
      initialized: true,
    );
    return true;
  }

  /// 立即从数据库与列表移除指定书签，返回撤销令牌供短时撤销使用。
  Future<BookmarkUndoToken> removeBookmark(int pid) async {
    await ensureLoaded();
    final repo = _repoOrNull;
    if (repo != null) {
      await repo.deleteReplyBookmark(pid);
    }
    final nextSeq = (_pidOpSeq[pid] ?? 0) + 1;
    _pidOpSeq[pid] = nextSeq;
    final token = (clearEpoch: _clearEpoch, pidSeq: nextSeq);
    if (ref.mounted) {
      state = ReplyBookmarksState(
        bookmarks: [
          for (final item in state.bookmarks)
            if (item.pid != pid) item,
        ],
        initialized: true,
      );
    }
    return token;
  }

  /// 撤销单条移除：仅当期间未发生清空或对该 `pid` 的新操作时，原样写回并恢复原始排序位置。
  Future<bool> restoreBookmark(
    ReplyBookmark bookmark, {
    required BookmarkUndoToken expectedToken,
  }) async {
    final pid = bookmark.pid;
    if (_clearEpoch != expectedToken.clearEpoch ||
        (_pidOpSeq[pid] ?? 0) != expectedToken.pidSeq) {
      return false;
    }
    final repo = _repoOrNull;
    if (repo != null) {
      await repo.saveReplyBookmark(bookmark);
    }
    if (!ref.mounted) return false;
    // 落库期间若发生新的清空或同 pid 操作，则不再覆写内存态。
    if (_clearEpoch != expectedToken.clearEpoch ||
        (_pidOpSeq[pid] ?? 0) != expectedToken.pidSeq) {
      return false;
    }
    _pidOpSeq[pid] = expectedToken.pidSeq + 1;
    state = ReplyBookmarksState(
      bookmarks: _sorted([
        bookmark,
        for (final item in state.bookmarks)
          if (item.pid != pid) item,
      ]),
      initialized: true,
    );
    return true;
  }

  /// 清空全部本地楼层书签（先落库，失败向上传播）。
  Future<int> clearAll() async {
    final repo = _repoOrNull;
    final count = repo != null
        ? await repo.deleteAllReplyBookmarks()
        : state.bookmarks.length;
    _clearEpoch++;
    _pidOpSeq.clear();
    if (ref.mounted) {
      state = ReplyBookmarksState(bookmarks: const [], initialized: true);
    }
    return count;
  }

  static List<ReplyBookmark> _sorted(Iterable<ReplyBookmark> items) {
    final list = items.toList()
      ..sort((a, b) {
        final timeCmp = b.createdAt.compareTo(a.createdAt);
        if (timeCmp != 0) return timeCmp;
        return b.pid.compareTo(a.pid);
      });
    return List.unmodifiable(list);
  }
}

final replyBookmarksProvider =
    NotifierProvider<ReplyBookmarksNotifier, ReplyBookmarksState>(
      ReplyBookmarksNotifier.new,
    );
