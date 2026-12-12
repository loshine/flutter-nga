import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_history_list_provider.dart';
import 'package:flutter_nga/ui/page/history/topic_history_list_page.dart';

import '../../../test_utils/widget_test_helpers.dart';

TopicHistory _history(int id, {required int tid, required DateTime time}) =>
    TopicHistory(
      tid: tid,
      fid: 10,
      subject: '历史$id',
      author: '作者',
      type: 0,
      time: time.millisecondsSinceEpoch,
    )..id = id;

class _FakeHistoryRepository implements TopicRepository {
  _FakeHistoryRepository()
    : items = [
        _history(1, tid: 101, time: DateTime(2026, 5, 2, 12, 0)),
        _history(2, tid: 102, time: DateTime(2026, 5, 2, 11, 0)),
        _history(3, tid: 103, time: DateTime(2026, 5, 1, 10, 0)),
      ];

  final List<TopicHistory> items;
  final deletedIds = <int>[];
  bool failDelete = false;
  int readIdsReloadCount = 0;

  @override
  Future<List<TopicHistory>> getTopicHistories(int limit, int offset) async {
    if (offset >= items.length) return const [];
    final end = (offset + limit).clamp(0, items.length);
    return items.sublist(offset, end);
  }

  @override
  Future<int> deleteTopicHistoryById(int id) async {
    if (failDelete) throw Exception('删除历史失败');
    deletedIds.add(id);
    items.removeWhere((item) => item.id == id);
    return 1;
  }

  @override
  Future<Set<int>> getHistoryTopicIds() async {
    readIdsReloadCount++;
    return items.map((e) => e.tid).toSet();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<int?> _historyIds(ProviderContainer container) => container
    .read(topicHistoryListProvider)
    .list
    .whereType<TopicHistory>()
    .map((h) => h.id)
    .toList();

void main() {
  group('TopicHistoryListNotifier', () {
    late _FakeHistoryRepository repository;
    late ProviderContainer container;
    late TopicHistoryListNotifier notifier;

    setUp(() async {
      repository = _FakeHistoryRepository();
      container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repository)],
      );
      notifier = container.read(topicHistoryListProvider.notifier);
      await notifier.refresh();
    });

    tearDown(() => container.dispose());

    test(
      'undo restores history item at its original position without deleting',
      () {
        notifier.removeLocally(repository.items[1]);
        expect(_historyIds(container), [1, 3]);

        notifier.undoDeletion(2);
        expect(_historyIds(container), [1, 2, 3]);
        expect(repository.deletedIds, isEmpty);
      },
    );

    test('commit deletes once and reloads read topic ids', () async {
      final beforeReloads = repository.readIdsReloadCount;
      notifier.removeLocally(repository.items[1]);

      await notifier.commitDeletion(2);
      await notifier.commitDeletion(2);
      expect(repository.deletedIds, [2]);
      expect(_historyIds(container), [1, 3]);
      expect(repository.readIdsReloadCount, greaterThan(beforeReloads));
    });

    test('failed commit restores item and rethrows', () async {
      repository.failDelete = true;
      notifier.removeLocally(repository.items[0]);

      await expectLater(notifier.commitDeletion(1), throwsException);
      expect(_historyIds(container), [1, 2, 3]);
    });

    test('refresh flushes pending deletions first', () async {
      notifier.removeLocally(repository.items[2]);
      await notifier.refresh();

      expect(repository.deletedIds, [3]);
      expect(_historyIds(container), [1, 2]);
    });
  });

  group('TopicHistoryListPage', () {
    Future<_FakeHistoryRepository> pump(WidgetTester tester) async {
      final repository = _FakeHistoryRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [topicRepositoryProvider.overrideWithValue(repository)],
          child: const ToastificationWrapper(
            child: MaterialApp(home: TopicHistoryListPage()),
          ),
        ),
      );
      await settleFrames(tester);
      expect(find.text('历史2'), findsOneWidget);
      return repository;
    }

    testWidgets('swiping left does not remove history item', (tester) async {
      final repository = await pump(tester);

      expect(find.byType(Dismissible), findsNothing);

      await tester.drag(find.text('历史1'), const Offset(-600, 0));
      await settleFrames(tester);
      await tester.drag(find.text('历史1'), const Offset(600, 0));
      await settleFrames(tester);

      expect(find.text('历史1'), findsOneWidget);
      expect(find.text('已删除浏览记录'), findsNothing);
      expect(repository.deletedIds, isEmpty);
    });

    testWidgets('menu removal can be undone', (tester) async {
      final repository = await pump(tester);

      await tester.tap(find.byTooltip('更多操作').at(1));
      await settleFrames(tester);
      await tester.tap(find.text('删除记录'));
      await settleFrames(tester);
      expect(find.text('历史2'), findsNothing);
      expect(find.text('已删除浏览记录'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await settleFrames(tester);
      expect(find.text('历史2'), findsOneWidget);
      expect(repository.deletedIds, isEmpty);
    });

    testWidgets('long press removal commits after the snack bar times out', (
      tester,
    ) async {
      final repository = await pump(tester);

      await tester.longPress(find.text('历史1'));
      await settleFrames(tester);
      await tester.tap(find.text('删除记录'));
      await settleFrames(tester);
      expect(find.text('历史1'), findsNothing);
      expect(repository.deletedIds, isEmpty);

      await tester.pump(const Duration(seconds: 5));
      await settleFrames(tester);
      expect(repository.deletedIds, [1]);
    });

    testWidgets('leaving the page commits pending deletions', (tester) async {
      final repository = await pump(tester);

      await tester.tap(find.byTooltip('更多操作').first);
      await settleFrames(tester);
      await tester.tap(find.text('删除记录'));
      await settleFrames(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(repository.deletedIds, [1]);
    });
  });
}
