import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';

void main() {
  group('TopicReadingProgress', () {
    test('hasResumablePosition 仅在超过第 1 页或楼层 > 0 时为 true', () {
      const p0 = TopicReadingProgress(tid: 1, page: 1, lou: 0, updatedAt: 1);
      const p1 = TopicReadingProgress(tid: 1, page: 1, lou: 5, updatedAt: 2);
      const p2 = TopicReadingProgress(tid: 1, page: 2, updatedAt: 3);

      expect(p0.hasResumablePosition, isFalse);
      expect(p1.hasResumablePosition, isTrue);
      expect(p2.hasResumablePosition, isTrue);
      expect(p1.summaryLabel, '第 1 页 · #5 楼');
      expect(p2.summaryLabel, '第 2 页');
    });

    test('fromJson 兼容非标准数字类型与缺省字段', () {
      final parsed = TopicReadingProgress.fromJson(42, {
        'page': '3',
        'lou': 45.0,
        'pid': '9001',
        'updatedAt': 12345,
      });
      expect(parsed.tid, 42);
      expect(parsed.page, 3);
      expect(parsed.lou, 45);
      expect(parsed.pid, 9001);
      expect(parsed.updatedAt, 12345);
    });
  });

  group('ngaContentToExcerpt', () {
    test('跳过引用块、不泄露加密块密文并按字素簇安全截断 emoji', () {
      const raw =
          '[quote][pid=2,1,1]Reply[/pid] [b]Post by [uid=3]别人[/uid] (2026-01-01 12:00):[/b]\n\n旧引用内容[/quote]'
          '[crypt]deadbeef0123456789[/crypt]'
          '[b]重要&amp;剧情[/b]👨‍👩‍👧‍👦🎉🚀🌟✨🔥';
      final excerpt = ngaContentToExcerpt(raw, maxLength: 14);
      expect(excerpt, isNot(contains('旧引用')));
      expect(excerpt, isNot(contains('deadbeef')));
      expect(excerpt, contains('[加密内容]'));
      expect(excerpt, contains('重要&剧情'));
      expect(excerpt.endsWith('…'), isTrue);
      // 使用 String.runes 完整解码不应出现 U+FFFD 替换字符（无孤立代理码元）
      expect(String.fromCharCodes(excerpt.runes), isNot(contains('\uFFFD')));
    });
  });

  group('ReadingProgressDataRepository', () {
    late Database database;
    late ReadingProgressDataRepository repo;

    setUp(() async {
      database = await databaseFactoryMemory.openDatabase(
        'reading-progress-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      repo = ReadingProgressDataRepository(database, maxProgressCount: 3);
    });

    tearDown(() async {
      await database.close();
    });

    test('按 tid 保存、覆盖、批量读取并在超出上限时淘汰最旧记录', () async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 100,
          page: 2,
          lou: 25,
          pid: 10025,
          updatedAt: 1000,
        ),
      );
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 200,
          page: 3,
          lou: 44,
          pid: 20044,
          updatedAt: 2000,
        ),
      );
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 300,
          page: 4,
          lou: 65,
          pid: 30065,
          updatedAt: 3000,
        ),
      );
      // 覆盖 tid=100 的进度并刷新时间戳，使其变为最新
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 100,
          page: 6,
          lou: 108,
          pid: 10108,
          updatedAt: 4000,
        ),
      );
      // 新增第 4 条触发上限淘汰，最旧的 tid=200 应被淘汰
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 400,
          page: 2,
          lou: 21,
          pid: 40021,
          updatedAt: 5000,
        ),
      );

      final map = await repo.getReadingProgressMap([100, 200, 300, 400]);
      expect(map.keys, unorderedEquals([100, 300, 400]));
      expect(map[100]?.page, 6);
      expect(map[100]?.lou, 108);
      expect(await repo.getReadingProgress(200), isNull);
    });

    test('系统时间戳回拨或毫秒相同时仍严格保持容量上限并保留当前写入记录', () async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(tid: 1, page: 2, updatedAt: 100),
      );
      await repo.saveReadingProgress(
        const TopicReadingProgress(tid: 2, page: 2, updatedAt: 200),
      );
      await repo.saveReadingProgress(
        const TopicReadingProgress(tid: 3, page: 2, updatedAt: 300),
      );
      // 新记录时间戳比已有全部记录都小（模拟系统时间回拨）
      await repo.saveReadingProgress(
        const TopicReadingProgress(tid: 4, page: 5, updatedAt: 50),
      );

      final map = await repo.getReadingProgressMap([1, 2, 3, 4]);
      expect(map.length, 3);
      expect(map.containsKey(4), isTrue);
      expect(map.containsKey(1), isFalse);
    });

    test('楼层书签支持同帖多书签、按时间倒序全量读取且不受清空阅读进度影响', () async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(tid: 10, page: 5, lou: 88, updatedAt: 100),
      );
      await repo.saveReplyBookmark(
        const ReplyBookmark(
          pid: 501,
          tid: 10,
          fid: -7,
          lou: 12,
          subject: '长安科帖',
          author: '作者A',
          excerpt: '第一段书签',
          createdAt: 1000,
        ),
      );
      await repo.saveReplyBookmark(
        const ReplyBookmark(
          pid: 502,
          tid: 10,
          fid: -7,
          lou: 88,
          subject: '长安科帖',
          author: '作者A',
          excerpt: '第二段书签',
          createdAt: 2000,
        ),
      );
      await repo.saveReplyBookmark(
        const ReplyBookmark(
          pid: 601,
          tid: 20,
          fid: -7,
          lou: 3,
          subject: '另一个帖',
          excerpt: '第三段书签',
          createdAt: 2000,
        ),
      );
      // 非法 pid <= 0 应被忽略
      await repo.saveReplyBookmark(
        const ReplyBookmark(pid: 0, tid: 10, subject: '主楼', createdAt: 4000),
      );

      await repo.clearAllReadingProgress();
      expect(await repo.getReadingProgress(10), isNull);

      final all = await repo.getAllReplyBookmarks();
      // 同 createdAt 按 pid 降序
      expect(all.map((b) => b.pid).toList(), [601, 502, 501]);

      await repo.deleteReplyBookmark(502);
      expect((await repo.getAllReplyBookmarks()).map((b) => b.pid).toList(), [
        601,
        501,
      ]);

      final cleared = await repo.deleteAllReplyBookmarks();
      expect(cleared, 2);
      expect(await repo.getAllReplyBookmarks(), isEmpty);
    });
  });
}
