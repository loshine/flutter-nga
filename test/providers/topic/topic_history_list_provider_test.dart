import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_history_list_provider.dart';

TopicHistory _history(int id, {required int tid, required DateTime time}) =>
    TopicHistory(
      tid: tid,
      fid: -7,
      subject: '历史$id',
      author: '作者',
      type: 0,
      time: time.millisecondsSinceEpoch,
    )..id = id;

class _FakePagedHistoryRepository implements TopicRepository {
  _FakePagedHistoryRepository(this.items);

  final List<TopicHistory> items;

  @override
  Future<List<TopicHistory>> getTopicHistories(int limit, int offset) async {
    if (offset >= items.length) return const [];
    final end = (offset + limit).clamp(0, items.length);
    return items.sublist(offset, end);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('TopicHistoryListNotifier.loadMore', () {
    test('翻页加载按毫秒时间戳归入正确的 yyyy-MM-dd 日期组且不修改旧 state 列表', () async {
      final page1 = [
        for (var i = 0; i < 20; i++)
          _history(
            i + 1,
            tid: 1000 + i,
            time: DateTime(2026, 5, 2, 20, 0).subtract(Duration(minutes: i)),
          ),
      ];
      final page2 = [
        _history(21, tid: 2001, time: DateTime(2026, 5, 2, 9, 0)),
        _history(22, tid: 2002, time: DateTime(2026, 5, 1, 22, 15)),
        _history(23, tid: 2003, time: DateTime(2026, 4, 30, 14, 0)),
      ];

      final container = ProviderContainer(
        overrides: [
          topicRepositoryProvider.overrideWithValue(
            _FakePagedHistoryRepository([...page1, ...page2]),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(topicHistoryListProvider.notifier);
      final firstState = await notifier.refresh();
      expect(firstState.page, 1);
      expect(firstState.enablePullUp, isTrue);
      expect(firstState.dateTopicHistoryMap.keys, ['2026-05-02']);
      expect(firstState.dateTopicHistoryMap['2026-05-02'], hasLength(20));

      final secondState = await notifier.loadMore();
      expect(secondState.page, 2);
      expect(secondState.enablePullUp, isFalse);
      expect(secondState.dateTopicHistoryMap.keys, [
        '2026-05-02',
        '2026-05-01',
        '2026-04-30',
      ]);
      expect(
        secondState.dateTopicHistoryMap.keys.any((k) => k.startsWith('1970-')),
        isFalse,
      );
      expect(secondState.dateTopicHistoryMap['2026-05-02'], hasLength(21));
      expect(secondState.dateTopicHistoryMap['2026-05-02']!.last.id, 21);
      expect(secondState.dateTopicHistoryMap['2026-05-01']!.map((e) => e.id), [
        22,
      ]);
      expect(secondState.dateTopicHistoryMap['2026-04-30']!.map((e) => e.id), [
        23,
      ]);
      // 验证旧 state 的列表未被 loadMore 原地修改
      expect(firstState.dateTopicHistoryMap['2026-05-02'], hasLength(20));
    });

    test('翻页前发生跨天重访导致偏移后，loadMore 会按历史记录 id 去重而不重复追加', () async {
      final items = [
        for (var i = 0; i < 23; i++)
          _history(
            i + 1,
            tid: 1000 + i,
            time: DateTime(2026, 5, 1, 20, 0).subtract(Duration(minutes: i)),
          ),
      ];
      final repo = _FakePagedHistoryRepository(items);
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(topicHistoryListProvider.notifier);
      final firstState = await notifier.refresh();
      expect(
        firstState.dateTopicHistoryMap['2026-05-01']!.map((e) => e.id),
        List.generate(20, (i) => i + 1),
      );

      // 模拟跨天重访某旧帖子：顶部新增一条记录，使原有记录整体后移 1 位
      items.insert(
        0,
        _history(99, tid: 1005, time: DateTime(2026, 5, 2, 9, 0)),
      );

      final secondState = await notifier.loadMore();
      final loadedIds = secondState.list
          .whereType<TopicHistory>()
          .map((e) => e.id)
          .toList();
      // 原第 20 条记录（id: 20）不会重复出现，新增的 21/22/23 正常追加
      expect(loadedIds, List.generate(23, (i) => i + 1));
      expect(loadedIds.toSet().length, loadedIds.length);
    });
  });
}
