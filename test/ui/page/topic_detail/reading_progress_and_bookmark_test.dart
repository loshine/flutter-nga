import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/reading_progress_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/bookmark/reply_bookmark_list_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_single_page.dart';
import 'package:flutter_nga/ui/widget/topic_history_list_item_widget.dart';

import '../../../test_utils/preferences.dart';

class _InMemoryReadingProgressRepository implements ReadingProgressRepository {
  final Map<int, TopicReadingProgress> _progress = {};
  final Map<int, ReplyBookmark> _bookmarks = {};

  @override
  Future<TopicReadingProgress?> getReadingProgress(int tid) async =>
      _progress[tid];

  @override
  Future<Map<int, TopicReadingProgress>> getReadingProgressMap(
    Iterable<int> tids,
  ) async {
    return {
      for (final tid in tids)
        if (_progress.containsKey(tid)) tid: _progress[tid]!,
    };
  }

  @override
  Future<void> saveReadingProgress(TopicReadingProgress progress) async {
    _progress[progress.tid] = progress;
  }

  @override
  Future<int> clearAllReadingProgress() async {
    final count = _progress.length;
    _progress.clear();
    return count;
  }

  @override
  Future<Set<int>> getBookmarkedReplyIds() async => _bookmarks.keys.toSet();

  @override
  Future<List<ReplyBookmark>> getReplyBookmarks(int limit, int offset) async {
    final sorted = _bookmarks.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (offset >= sorted.length) return const [];
    return sorted.skip(offset).take(limit).toList();
  }

  @override
  Future<void> saveReplyBookmark(ReplyBookmark bookmark) async {
    if (bookmark.pid <= 0 || bookmark.tid <= 0) return;
    _bookmarks[bookmark.pid] = bookmark;
  }

  @override
  Future<void> deleteReplyBookmark(int pid) async {
    _bookmarks.remove(pid);
  }

  @override
  Future<int> deleteAllReplyBookmarks() async {
    final count = _bookmarks.length;
    _bookmarks.clear();
    return count;
  }
}

class _StubLocateTopicRepository implements TopicRepository {
  @override
  Future<LocatedReplyTarget?> locateReplyPage(int pid) async =>
      (tid: 55, page: 1);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubTopicSinglePageNotifier extends TopicSinglePageNotifier {
  _StubTopicSinglePageNotifier(super.key, this.onRequest);

  final TopicSinglePageState Function(TopicSinglePageKey key) onRequest;

  @override
  Future<TopicSinglePageState> refresh() async {
    return state = onRequest(key);
  }
}

class _StubTopicReplyNotifier extends TopicReplyNotifier {
  _StubTopicReplyNotifier(super.pid, this.result);

  final TopicReplyState result;

  @override
  Future<TopicReplyState> load() async {
    return state = result;
  }
}

TopicSinglePageState _pageState({
  required int tid,
  required int page,
  required int maxPage,
  required List<Reply> replies,
}) {
  return TopicSinglePageState(
    page: page,
    maxPage: maxPage,
    maxFloor: maxPage * 20,
    topic: Topic.fromJson({
      'tid': tid,
      'fid': -7,
      'subject': '长篇安科帖',
      'author': '楼主',
      'authorid': 1,
    }),
    replyList: replies,
    userList: [
      User.fromJson({'uid': 1, 'username': '楼主'}),
    ],
  );
}

Reply _reply({required int tid, required int lou, required int pid}) {
  return Reply.fromJson({
    'pid': pid,
    'tid': tid,
    'fid': -7,
    'lou': lou,
    'authorid': 1,
    'content': '第 $lou 楼正文内容',
    'postdate': '2026-12-20 12:00',
  });
}

void main() {
  group('楼层定位与视口楼层选择纯函数', () {
    test('resolveTargetFloorIndex 优先按 pid，回退按 lou 精确与就近匹配', () {
      final replies = [
        _reply(tid: 1, lou: 20, pid: 200),
        _reply(tid: 1, lou: 22, pid: 202),
        _reply(tid: 1, lou: 25, pid: 205),
      ];

      expect(
        resolveTargetFloorIndex(
          replies,
          const TopicFloorTarget(pid: 202, lou: 20),
        ),
        1,
      );
      // pid 不存在（被删楼）时回退按 lou 就近找第一个 >= lou
      expect(
        resolveTargetFloorIndex(
          replies,
          const TopicFloorTarget(pid: 999, lou: 21),
        ),
        1,
      );
      // 仅提供 lou 且大于全部楼层时落到页尾
      expect(
        resolveTargetFloorIndex(replies, const TopicFloorTarget(lou: 30)),
        2,
      );
      expect(
        resolveTargetFloorIndex(replies, const TopicFloorTarget()),
        isNull,
      );
    });

    test('pickTopVisibleFloorIndex 准确选取视口顶部正在阅读的楼层', () {
      // 覆盖锚线 (anchor = 12) 的楼层优先
      expect(
        pickTopVisibleFloorIndex([
          (index: 0, top: -220, bottom: -10),
          (index: 1, top: -10, bottom: 180),
          (index: 2, top: 180, bottom: 400),
        ], anchor: 12),
        1,
      );
      // 无楼层覆盖锚线时取锚线下方最近的一层
      expect(
        pickTopVisibleFloorIndex([
          (index: 0, top: 24, bottom: 180),
          (index: 1, top: 180, bottom: 360),
        ], anchor: 12),
        0,
      );
    });
  });

  group('断点续读与楼层书签 Widget 测试', () {
    late _InMemoryReadingProgressRepository repo;

    setUp(() {
      setUpTestPreferences();
      repo = _InMemoryReadingProgressRepository();
    });

    testWidgets('提示跳转模式下展示续读条，点击继续阅读跳转到目标页并收起提示条', (tester) async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 77,
          page: 3,
          lou: 42,
          pid: 7742,
          updatedAt: 1000,
        ),
      );
      final requestedPages = <int>[];
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              requestedPages.add(k.page);
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 5,
                replies: [
                  if (k.page == 3)
                    _reply(tid: k.tid, lou: 42, pid: 7742)
                  else
                    _reply(
                      tid: k.tid,
                      lou: (k.page - 1) * 20,
                      pid: k.page * 100,
                    ),
                ],
              );
            });
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(home: TopicDetailPage(77, -7, subject: '长篇安科帖')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('上次读至 第 3 页 · #42 楼'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('reading_resume_action')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('reading_resume_action')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        container
            .read(topicDetailProvider((tid: 77, authorid: null)))
            .currentPage,
        3,
      );
      expect(requestedPages, contains(3));
      expect(find.text('上次读至 第 3 页 · #42 楼'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('自动跳转模式下直接打开上次阅读页而不提前请求第 1 页', (tester) async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 88,
          page: 4,
          lou: 65,
          pid: 8865,
          updatedAt: 1000,
        ),
      );
      final requestedPages = <int>[];
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              requestedPages.add(k.page);
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 5,
                replies: [_reply(tid: k.tid, lou: 65, pid: 8865)],
              );
            });
          }),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(interfaceSettingsProvider.notifier)
          .setReadingResumeMode(ReadingResumeMode.auto);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(home: TopicDetailPage(88, -7, subject: '长篇安科帖')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(requestedPages, [4]);
      expect(
        container
            .read(topicDetailProvider((tid: 88, authorid: null)))
            .currentPage,
        4,
      );
      expect(find.byKey(const ValueKey('reading_resume_action')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('浏览历史列表项有进度时展示页码与楼层，旧历史无进度时不展示', (tester) async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 101,
          page: 5,
          lou: 88,
          pid: 10188,
          updatedAt: 1000,
        ),
      );
      final container = ProviderContainer(
        overrides: [readingProgressRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      await container.read(readingProgressProvider.notifier).ensureLoaded([
        101,
        102,
      ]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  TopicHistoryListItemWidget(
                    topicHistory: TopicHistory(
                      tid: 101,
                      fid: -7,
                      subject: '有进度的帖子',
                      author: '作者甲',
                      time: 1000,
                    ),
                  ),
                  TopicHistoryListItemWidget(
                    topicHistory: TopicHistory(
                      tid: 102,
                      fid: -7,
                      subject: '旧存量无进度帖子',
                      author: '作者乙',
                      time: 1000,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('第 5 页 · #88 楼'), findsOneWidget);
      expect(find.text('有进度的帖子'), findsOneWidget);
      expect(find.text('旧存量无进度帖子'), findsOneWidget);
    });

    testWidgets('楼层操作菜单支持加入与移除书签并切换图标，主楼 0 楼不显示书签入口', (tester) async {
      final container = ProviderContainer(
        overrides: [readingProgressRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: ToastificationWrapper(
            child: MaterialApp(
              home: Scaffold(
                body: ListView(
                  children: [
                    TopicReplyItemWidget(
                      reply: _reply(tid: 300, lou: 0, pid: 0),
                      topicTid: 300,
                      topicFid: -7,
                      topicSubject: '主帖标题',
                      user: User.fromJson({'uid': 1, 'username': '楼主'}),
                    ),
                    TopicReplyItemWidget(
                      reply: _reply(tid: 300, lou: 5, pid: 30005),
                      topicTid: 300,
                      topicFid: -7,
                      topicSubject: '主帖标题',
                      user: User.fromJson({'uid': 2, 'username': '回复者'}),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 0 楼主楼菜单不应有「加入书签」
      await tester.tap(find.byTooltip('楼层操作').first);
      await tester.pumpAndSettle();
      expect(find.text('加入书签'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 5 楼菜单支持「加入书签」
      await tester.tap(find.byTooltip('楼层操作').last);
      await tester.pumpAndSettle();
      expect(find.text('加入书签'), findsOneWidget);
      await tester.tap(find.text('加入书签'));
      await tester.pumpAndSettle();

      expect(container.read(bookmarkedReplyIdsProvider), contains(30005));
      expect(find.byTooltip('已加入书签'), findsOneWidget);

      // 再次打开菜单变为「移除书签」
      await tester.tap(find.byTooltip('楼层操作').last);
      await tester.pumpAndSettle();
      expect(find.text('移除书签'), findsOneWidget);
      await tester.tap(find.text('移除书签'));
      await tester.pumpAndSettle();

      expect(
        container.read(bookmarkedReplyIdsProvider),
        isNot(contains(30005)),
      );
      expect(find.byTooltip('已加入书签'), findsNothing);
      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('书签列表默认以单楼页打开，并随设置切换为原帖定位模式', (tester) async {
      await repo.saveReplyBookmark(
        const ReplyBookmark(
          pid: 5501,
          tid: 55,
          fid: -7,
          lou: 18,
          subject: '书签测试主题',
          author: '作者丙',
          excerpt: '这段剧情非常关键',
          createdAt: 1700000000000,
        ),
      );

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1100, 760);
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicRepositoryProvider.overrideWithValue(
            _StubLocateTopicRepository(),
          ),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(
              key,
              (k) => _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 1,
                replies: [_reply(tid: k.tid, lou: 18, pid: 5501)],
              ),
            );
          }),
          topicReplyProvider.overrideWith2((pid) {
            return _StubTopicReplyNotifier(
              pid,
              TopicReplyState(
                hasLoaded: true,
                topic: Topic.fromJson({
                  'tid': 55,
                  'fid': -7,
                  'subject': '书签测试主题',
                }),
                replyList: [_reply(tid: 55, lou: 0, pid: 5501)],
                userList: [
                  User.fromJson({'uid': 1, 'username': '作者丙'}),
                ],
              ),
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(home: ReplyBookmarkListPage()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('书签测试主题'), findsOneWidget);
      expect(find.text('这段剧情非常关键'), findsOneWidget);
      expect(find.text('#18 楼'), findsOneWidget);

      // 默认单楼页模式：点击右侧内嵌 TopicDetailPage.onlyPost 应为 true
      await tester.tap(find.text('书签测试主题'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final detailSingle = tester.widget<TopicDetailPage>(
        find.byType(TopicDetailPage),
      );
      expect(detailSingle.onlyPost, isTrue);
      expect(detailSingle.initialPid, 5501);

      // 切换书签打开方式为「定位原帖」，再次点击书签应以 onlyPost: false 打开
      await container
          .read(interfaceSettingsProvider.notifier)
          .setBookmarkOpenMode(ReplyOpenMode.locateInTopic);
      await tester.pump();
      await tester.tap(find.text('书签测试主题').first);
      await tester.pump();

      final detailLocate = tester.widget<TopicDetailPage>(
        find.byType(TopicDetailPage),
      );
      expect(detailLocate.onlyPost, isFalse);
      expect(detailLocate.initialPid, 5501);
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
