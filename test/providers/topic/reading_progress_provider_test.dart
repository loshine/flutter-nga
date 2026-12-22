import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';

class _ControlledProgressRepository implements ReadingProgressRepository {
  _ControlledProgressRepository(this.delegate);

  final ReadingProgressRepository delegate;
  Completer<void>? getProgressGate;
  Completer<void>? getProgressMapGate;
  bool failNextSaveProgress = false;
  bool failNextClearProgress = false;
  int saveProgressCalls = 0;

  @override
  Future<TopicReadingProgress?> getReadingProgress(int tid) async {
    final gate = getProgressGate;
    if (gate != null) await gate.future;
    return delegate.getReadingProgress(tid);
  }

  @override
  Future<Map<int, TopicReadingProgress>> getReadingProgressMap(
    Iterable<int> tids,
  ) async {
    final gate = getProgressMapGate;
    if (gate != null) await gate.future;
    return delegate.getReadingProgressMap(tids);
  }

  @override
  Future<void> saveReadingProgress(TopicReadingProgress progress) async {
    saveProgressCalls++;
    if (failNextSaveProgress) {
      failNextSaveProgress = false;
      throw StateError('模拟写库失败');
    }
    return delegate.saveReadingProgress(progress);
  }

  @override
  Future<int> clearAllReadingProgress() async {
    if (failNextClearProgress) {
      failNextClearProgress = false;
      throw StateError('模拟清空失败');
    }
    return delegate.clearAllReadingProgress();
  }

  @override
  Future<List<ReplyBookmark>> getAllReplyBookmarks() =>
      delegate.getAllReplyBookmarks();

  @override
  Future<void> saveReplyBookmark(ReplyBookmark bookmark) =>
      delegate.saveReplyBookmark(bookmark);

  @override
  Future<void> deleteReplyBookmark(int pid) =>
      delegate.deleteReplyBookmark(pid);

  @override
  Future<int> deleteAllReplyBookmarks() => delegate.deleteAllReplyBookmarks();
}

void main() {
  late Database database;
  late ReadingProgressDataRepository baseRepo;
  late _ControlledProgressRepository repo;

  setUp(() async {
    database = await databaseFactoryMemory.openDatabase(
      'reading-provider-test-${DateTime.now().microsecondsSinceEpoch}.db',
    );
    baseRepo = ReadingProgressDataRepository(database);
    repo = _ControlledProgressRepository(baseRepo);
  });

  tearDown(() async {
    await database.close();
  });

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [readingProgressRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('ReadingProgressNotifier 并发与容错', () {
    test('旧进度异步读取期间写入新进度，旧读取返回后不覆盖新进度', () async {
      await baseRepo.saveReadingProgress(
        const TopicReadingProgress(tid: 11, page: 3, lou: 45, updatedAt: 1000),
      );
      final gate = Completer<void>();
      repo.getProgressMapGate = gate;

      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      final loadFuture = notifier.ensureLoaded([11]);
      await notifier.saveProgress(tid: 11, page: 6, lou: 108, pid: 11108);

      gate.complete();
      await loadFuture;

      expect(container.read(readingProgressProvider)[11]?.page, 6);
      expect(container.read(readingProgressProvider)[11]?.lou, 108);
    });

    test('清空时存在在途读取，清空后不复活旧进度且清空失败向上传播', () async {
      await baseRepo.saveReadingProgress(
        const TopicReadingProgress(tid: 22, page: 4, lou: 70, updatedAt: 1000),
      );
      final gate = Completer<void>();
      repo.getProgressGate = gate;

      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      final inFlight = notifier.loadProgress(22);
      await notifier.clearAll();
      gate.complete();
      await inFlight;

      expect(container.read(readingProgressProvider), isEmpty);

      // 清空失败必须向上抛出
      repo.failNextClearProgress = true;
      await expectLater(notifier.clearAll(), throwsA(isA<StateError>()));
    });

    test('数据库保存失败后回滚且不锁定去重，再次保存相同位置能成功落库', () async {
      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      repo.failNextSaveProgress = true;
      await notifier.saveProgress(tid: 33, page: 5, lou: 88, pid: 33088);
      expect(container.read(readingProgressProvider)[33], isNull);
      expect(await baseRepo.getReadingProgress(33), isNull);

      // 再次保存相同位置应能重新触发落库
      await notifier.saveProgress(tid: 33, page: 5, lou: 88, pid: 33088);
      expect(repo.saveProgressCalls, 2);
      expect(container.read(readingProgressProvider)[33]?.lou, 88);
      expect((await baseRepo.getReadingProgress(33))?.lou, 88);
    });

    test('新位置尚未写完就回到已落库位置，最终以最后上报的位置为准', () async {
      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      await notifier.saveProgress(tid: 34, page: 2, lou: 20);
      await Future.wait([
        notifier.saveProgress(tid: 34, page: 3, lou: 40),
        notifier.saveProgress(tid: 34, page: 2, lou: 20),
      ]);

      expect(container.read(readingProgressProvider)[34]?.lou, 20);
      expect((await baseRepo.getReadingProgress(34))?.lou, 20);

      // 位置未变化时仍然去重，不重复写库
      await notifier.saveProgress(tid: 34, page: 2, lou: 20);
      expect(repo.saveProgressCalls, 3);
    });

    test('keepDeeperPage 查库确认后保留更深页进度，同页或无进度时正常写入', () async {
      const deep = TopicReadingProgress(
        tid: 44,
        page: 5,
        lou: 88,
        updatedAt: 1000,
      );
      await baseRepo.saveReadingProgress(deep);
      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      await notifier.saveProgress(
        tid: 44,
        page: 1,
        lou: 3,
        keepDeeperPage: true,
      );
      expect(repo.saveProgressCalls, 0);
      expect(await baseRepo.getReadingProgress(44), deep);

      for (final lou in [3, 6]) {
        await notifier.saveProgress(
          tid: 45,
          page: 1,
          lou: lou,
          keepDeeperPage: true,
        );
        expect((await baseRepo.getReadingProgress(45))?.lou, lou);
      }
    });

    test('keepDeeperPage 查库期间翻页或清空，不覆盖新进度也不复活旧位置', () async {
      final gate = Completer<void>();
      repo.getProgressGate = gate;
      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      final beforeTurn = notifier.saveProgress(
        tid: 46,
        page: 1,
        lou: 3,
        keepDeeperPage: true,
      );
      await notifier.saveProgress(tid: 46, page: 2, lou: 20);
      gate.complete();
      await beforeTurn;
      expect((await baseRepo.getReadingProgress(46))?.page, 2);

      repo.getProgressGate = Completer<void>();
      final cleared = notifier.saveProgress(
        tid: 47,
        page: 1,
        lou: 3,
        keepDeeperPage: true,
      );
      await notifier.clearAll();
      repo.getProgressGate!.complete();
      await cleared;
      expect(container.read(readingProgressProvider), isEmpty);
      expect(await baseRepo.getReadingProgress(47), isNull);
    });

    test('内存缓存超过容量上限时同步淘汰最旧记录', () async {
      final container = createContainer();
      final notifier = container.read(readingProgressProvider.notifier);

      for (var i = 1; i <= ReadingProgressNotifier.maxCacheEntries + 5; i++) {
        await notifier.saveProgress(tid: i, page: 2, lou: 20);
      }

      expect(
        container.read(readingProgressProvider).length,
        ReadingProgressNotifier.maxCacheEntries,
      );
      expect(
        container
            .read(readingProgressProvider)
            .containsKey(ReadingProgressNotifier.maxCacheEntries + 5),
        isTrue,
      );
    });
  });

  group('ReplyBookmarksNotifier 单一数据源与撤销安全', () {
    const b1 = ReplyBookmark(
      pid: 901,
      tid: 50,
      fid: -7,
      lou: 23,
      subject: '测试主题',
      author: '路人甲',
      excerpt: '第一条书签',
      createdAt: 1000,
    );
    const b2 = ReplyBookmark(
      pid: 902,
      tid: 50,
      fid: -7,
      lou: 40,
      subject: '测试主题',
      author: '路人乙',
      excerpt: '第二条书签',
      createdAt: 2000,
    );

    test('增删与撤销立即落库并按原始 createdAt 恢复顺序，刷新后撤销仍有效', () async {
      final container = createContainer();
      final notifier = container.read(replyBookmarksProvider.notifier);
      await notifier.ensureLoaded();

      expect(await notifier.toggleBookmark(b1), isTrue);
      expect(await notifier.toggleBookmark(b2), isTrue);
      expect(
        container.read(replyBookmarksProvider).bookmarks.map((b) => b.pid),
        [902, 901],
      );

      // 删除 b2（立即落库）
      final token = await notifier.removeBookmark(902);
      expect((await baseRepo.getAllReplyBookmarks()).map((b) => b.pid), [901]);
      expect(container.read(replyBookmarksProvider).contains(902), isFalse);

      // 期间执行下拉刷新后再点撤销，仍能原样恢复并排回第 1 位
      await notifier.reload();
      final restored = await notifier.restoreBookmark(b2, expectedToken: token);
      expect(restored, isTrue);
      expect(
        container.read(replyBookmarksProvider).bookmarks.map((b) => b.pid),
        [902, 901],
      );
      expect((await baseRepo.getAllReplyBookmarks()).map((b) => b.pid), [
        902,
        901,
      ]);
    });

    test('删除后用户立即重新收藏同一 pid，旧撤销令牌失效且不覆盖新书签', () async {
      final container = createContainer();
      final notifier = container.read(replyBookmarksProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.toggleBookmark(b1);
      final staleToken = await notifier.removeBookmark(901);

      // 用户重新收藏同一 pid（带新摘要与新时间戳）
      const readded = ReplyBookmark(
        pid: 901,
        tid: 50,
        fid: -7,
        lou: 23,
        subject: '测试主题',
        excerpt: '重新加入的新摘要',
        createdAt: 9999,
      );
      expect(await notifier.toggleBookmark(readded), isTrue);

      // 旧撤销触发应被拒绝
      final restored = await notifier.restoreBookmark(
        b1,
        expectedToken: staleToken,
      );
      expect(restored, isFalse);
      final current = container.read(replyBookmarksProvider).bookmarks.single;
      expect(current.excerpt, '重新加入的新摘要');
      expect(
        (await baseRepo.getAllReplyBookmarks()).single.excerpt,
        '重新加入的新摘要',
      );
    });

    test('清空书签后旧撤销令牌失效', () async {
      final container = createContainer();
      final notifier = container.read(replyBookmarksProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.toggleBookmark(b1);
      final token = await notifier.removeBookmark(901);
      await notifier.clearAll();

      expect(await notifier.restoreBookmark(b1, expectedToken: token), isFalse);
      expect(container.read(replyBookmarksProvider).isEmpty, isTrue);
    });
  });
}
