import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/reply_bookmark_list_provider.dart';

void main() {
  late Database database;
  late ReadingProgressDataRepository repo;

  setUp(() async {
    database = await databaseFactoryMemory.openDatabase(
      'reading-provider-test-${DateTime.now().microsecondsSinceEpoch}.db',
    );
    repo = ReadingProgressDataRepository(database);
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

  test('ReadingProgressNotifier 支持加载、缓存、保存与清空', () async {
    await repo.saveReadingProgress(
      const TopicReadingProgress(
        tid: 11,
        page: 3,
        lou: 45,
        pid: 11045,
        updatedAt: 1000,
      ),
    );
    final container = createContainer();
    final notifier = container.read(readingProgressProvider.notifier);

    final loaded = await notifier.loadProgress(11);
    expect(loaded?.page, 3);
    expect(container.read(readingProgressProvider)[11]?.lou, 45);

    await notifier.saveProgress(tid: 11, page: 4, lou: 66, pid: 11066);
    expect(container.read(readingProgressProvider)[11]?.page, 4);
    expect((await repo.getReadingProgress(11))?.lou, 66);

    await notifier.clearAll();
    expect(container.read(readingProgressProvider), isEmpty);
    expect(await repo.getReadingProgress(11), isNull);
  });

  test(
    'BookmarkedReplyIdsNotifier 与 ReplyBookmarkListNotifier 支持增删与撤销',
    () async {
      final container = createContainer();
      final idsNotifier = container.read(bookmarkedReplyIdsProvider.notifier);
      await idsNotifier.reload();

      const bookmark = ReplyBookmark(
        pid: 901,
        tid: 50,
        fid: -7,
        lou: 23,
        subject: '测试主题',
        author: '路人甲',
        excerpt: '精彩回复内容',
        createdAt: 1000,
      );

      final added = await idsNotifier.toggleBookmark(bookmark);
      expect(added, isTrue);
      expect(container.read(bookmarkedReplyIdsProvider), contains(901));

      final listNotifier = container.read(replyBookmarkListProvider.notifier);
      final refreshed = await listNotifier.refresh();
      expect(refreshed.bookmarks.map((b) => b.pid), [901]);

      // 本地移除后支持撤销恢复
      listNotifier.removeLocally(bookmark);
      expect(container.read(replyBookmarkListProvider).bookmarks, isEmpty);
      expect(container.read(bookmarkedReplyIdsProvider), isNot(contains(901)));

      listNotifier.undoDeletion(901);
      expect(container.read(replyBookmarkListProvider).bookmarks, hasLength(1));
      expect(container.read(bookmarkedReplyIdsProvider), contains(901));

      // 提交删除后从仓库持久化删除
      listNotifier.removeLocally(bookmark);
      await listNotifier.commitDeletion(901);
      expect(await repo.getReplyBookmarks(20, 0), isEmpty);
      expect(container.read(bookmarkedReplyIdsProvider), isEmpty);
    },
  );
}
