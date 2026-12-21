import 'package:sembast/sembast.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';

/// 本地阅读进度（按 `tid`）与楼层书签（按 `pid`）仓储。
abstract class ReadingProgressRepository {
  Future<TopicReadingProgress?> getReadingProgress(int tid);

  Future<Map<int, TopicReadingProgress>> getReadingProgressMap(
    Iterable<int> tids,
  );

  Future<void> saveReadingProgress(TopicReadingProgress progress);

  Future<int> clearAllReadingProgress();

  Future<Set<int>> getBookmarkedReplyIds();

  Future<List<ReplyBookmark>> getReplyBookmarks(int limit, int offset);

  Future<void> saveReplyBookmark(ReplyBookmark bookmark);

  Future<void> deleteReplyBookmark(int pid);

  Future<int> deleteAllReplyBookmarks();
}

class ReadingProgressDataRepository implements ReadingProgressRepository {
  static const int defaultMaxProgressCount = 500;

  ReadingProgressDataRepository(
    this.database, {
    this.maxProgressCount = defaultMaxProgressCount,
  }) : assert(maxProgressCount > 0);

  final Database database;
  final int maxProgressCount;

  final StoreRef<int, dynamic> _progressStore = intMapStoreFactory.store(
    'topic_reading_progress',
  );
  final StoreRef<int, dynamic> _bookmarkStore = intMapStoreFactory.store(
    'reply_bookmarks',
  );

  @override
  Future<TopicReadingProgress?> getReadingProgress(int tid) async {
    if (tid <= 0) return null;
    final raw = await _progressStore.record(tid).get(database);
    if (raw is! Map) return null;
    return TopicReadingProgress.fromJson(tid, raw);
  }

  @override
  Future<Map<int, TopicReadingProgress>> getReadingProgressMap(
    Iterable<int> tids,
  ) async {
    final uniqueTids = [
      for (final tid in {...tids})
        if (tid > 0) tid,
    ];
    if (uniqueTids.isEmpty) return const {};
    final values = await _progressStore.records(uniqueTids).get(database);
    final result = <int, TopicReadingProgress>{};
    for (var i = 0; i < uniqueTids.length; i++) {
      final raw = values[i];
      if (raw is Map) {
        final tid = uniqueTids[i];
        result[tid] = TopicReadingProgress.fromJson(tid, raw);
      }
    }
    return result;
  }

  @override
  Future<void> saveReadingProgress(TopicReadingProgress progress) async {
    if (progress.tid <= 0) return;
    await database.transaction((txn) async {
      await _progressStore.record(progress.tid).put(txn, progress.toJson());
      final totalCount = await _progressStore.count(txn);
      if (totalCount > maxProgressCount) {
        final overflow = totalCount - maxProgressCount;
        if (overflow == 1) {
          final oldestKey = await _findOldestProgressKey(txn);
          if (oldestKey != null && oldestKey != progress.tid) {
            await _progressStore.record(oldestKey).delete(txn);
          }
        } else {
          final oldestKeys = await _progressStore.findKeys(
            txn,
            finder: Finder(
              sortOrders: [
                SortOrder('updatedAt', true),
                SortOrder(Field.key, true),
              ],
              limit: overflow,
            ),
          );
          final toDelete = [
            for (final key in oldestKeys)
              if (key != progress.tid) key,
          ];
          if (toDelete.isNotEmpty) {
            await _progressStore.records(toDelete).delete(txn);
          }
        }
      }
    });
  }

  Future<int?> _findOldestProgressKey(Transaction txn) async {
    final records = await _progressStore.find(txn);
    int? oldestKey;
    num? oldestTime;
    for (final record in records) {
      final rawTime = record.value is Map ? record.value['updatedAt'] : null;
      final time = rawTime is num ? rawTime : null;
      if (oldestKey == null ||
          _isOlderRecord(time, record.key, oldestTime, oldestKey)) {
        oldestKey = record.key;
        oldestTime = time;
      }
    }
    return oldestKey;
  }

  static bool _isOlderRecord(num? timeA, int keyA, num? timeB, int keyB) {
    if (timeA == null && timeB == null) return keyA < keyB;
    if (timeA == null) return true;
    if (timeB == null) return false;
    if (timeA != timeB) return timeA < timeB;
    return keyA < keyB;
  }

  @override
  Future<int> clearAllReadingProgress() {
    return _progressStore.delete(database);
  }

  @override
  Future<Set<int>> getBookmarkedReplyIds() async {
    final keys = await _bookmarkStore.findKeys(database);
    return {
      for (final key in keys)
        if (key > 0) key,
    };
  }

  @override
  Future<List<ReplyBookmark>> getReplyBookmarks(int limit, int offset) async {
    final records = await _bookmarkStore.find(
      database,
      finder: Finder(
        limit: limit,
        offset: offset,
        sortOrders: [
          SortOrder('createdAt', false),
          SortOrder(Field.key, false),
        ],
      ),
    );
    return [
      for (final record in records)
        if (record.value is Map)
          ReplyBookmark.fromJson(record.key, record.value as Map),
    ];
  }

  @override
  Future<void> saveReplyBookmark(ReplyBookmark bookmark) async {
    if (bookmark.pid <= 0 || bookmark.tid <= 0) return;
    await _bookmarkStore.record(bookmark.pid).put(database, bookmark.toJson());
  }

  @override
  Future<void> deleteReplyBookmark(int pid) async {
    if (pid <= 0) return;
    await _bookmarkStore.record(pid).delete(database);
  }

  @override
  Future<int> deleteAllReplyBookmarks() {
    return _bookmarkStore.delete(database);
  }
}
