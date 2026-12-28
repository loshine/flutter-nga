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
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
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
import '../../../test_utils/widget_test_helpers.dart';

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
  Future<List<ReplyBookmark>> getAllReplyBookmarks() async {
    final sorted = _bookmarks.values.toList()
      ..sort((a, b) {
        final cmp = b.createdAt.compareTo(a.createdAt);
        return cmp != 0 ? cmp : b.pid.compareTo(a.pid);
      });
    return sorted;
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
  const _StubLocateTopicRepository([this.target = (tid: 55, page: 1)]);

  final LocatedReplyTarget target;

  @override
  Future<LocatedReplyTarget?> locateReplyPage(int pid) async => target;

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

/// 按页延迟返回的帖子接口：每页 20 楼，记录请求过的页码。
class _SlowTopicRepository implements TopicRepository {
  _SlowTopicRepository({required this.maxPage, required this.delayOf});

  final int maxPage;
  final Duration Function(int page) delayOf;
  final requestedPages = <int>[];

  @override
  Future<TopicDetailData> getTopicDetail(
    int tid,
    int page,
    int? authorid,
  ) async {
    requestedPages.add(page);
    await Future<void>.delayed(delayOf(page));
    final startLou = (page - 1) * 20;
    return TopicDetailData(
      userList: {
        '1': User.fromJson({'uid': 1, 'username': '楼主'}),
      },
      replyList: {
        for (var i = 0; i < 20; i++)
          '$i': _reply(
            tid: tid,
            lou: startLou + i,
            pid: tid * 1000 + startLou + i,
          ),
      },
      groupList: const {},
      medalList: const {},
      reputationList: const {},
      rows: maxPage * 20,
      currentRows: 20,
      replyPageRows: 20,
      topic: Topic.fromJson({'tid': tid, 'fid': -7, 'subject': '弱网帖子'}),
      hotReplies: const [],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
  int replyPageRows = 20,
  required List<Reply> replies,
}) {
  return TopicSinglePageState(
    page: page,
    maxPage: maxPage,
    maxFloor: maxPage * replyPageRows,
    replyPageRows: replyPageRows,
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

Reply _reply({
  required int tid,
  required int lou,
  required int pid,
  String? content,
}) {
  return Reply.fromJson({
    'pid': pid,
    'tid': tid,
    'fid': -7,
    'lou': lou,
    'authorid': 1,
    'content': content ?? '第 $lou 楼正文内容',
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

      expect(resolveTargetFloorIndex(replies, (pid: 202, lou: 20)), 1);
      // pid 不存在（被删楼）时回退按 lou 就近找第一个 >= lou
      expect(resolveTargetFloorIndex(replies, (pid: 999, lou: 21)), 1);
      // 仅提供 lou 且大于全部楼层时落到页尾
      expect(resolveTargetFloorIndex(replies, (pid: null, lou: 30)), 2);
      expect(resolveTargetFloorIndex(replies, (pid: null, lou: null)), isNull);
    });

    test('pickTopVisibleFloorIndex 准确选取视口顶部正在阅读的楼层', () {
      expect(
        pickTopVisibleFloorIndex([
          (index: 0, top: -220, bottom: -10),
          (index: 1, top: -10, bottom: 180),
          (index: 2, top: 180, bottom: 400),
        ], anchor: 12),
        1,
      );
      expect(
        pickTopVisibleFloorIndex([
          (index: 0, top: 24, bottom: 180),
          (index: 1, top: 180, bottom: 360),
        ], anchor: 12),
        0,
      );
    });
  });

  group('断点续读与楼层书签 Widget 回归测试', () {
    late _InMemoryReadingProgressRepository repo;

    setUp(() {
      setUpTestPreferences();
      repo = _InMemoryReadingProgressRepository();
    });

    testWidgets('P1-01 回归：第 5 页含 80~99 楼，续读 88 楼完成后进度仍保持 88 楼不被页首覆盖', (
      tester,
    ) async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 77,
          page: 5,
          lou: 88,
          pid: 7788,
          updatedAt: 1000,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              final startLou = (k.page - 1) * 20;
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 6,
                replies: [
                  for (var i = 0; i < 20; i++)
                    _reply(
                      tid: k.tid,
                      lou: startLou + i,
                      pid: k.tid * 100 + startLou + i,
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

      expect(find.text('上次读至 第 5 页 · #88 楼'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reading_resume_action')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(
        container
            .read(topicDetailProvider((tid: 77, authorid: null)))
            .currentPage,
        5,
      );
      // 验证定位结束后仓库中的进度依然是 #88 楼而非页首 #80 楼
      final saved = await repo.getReadingProgress(77);
      expect(saved?.page, 5);
      expect(saved?.lou, 88);
      expect(saved?.pid, 7788);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('P0-2：阅读恢复提示条按钮在 iOS 保持 44x44 触控目标、macOS 保持 32x32 紧凑尺寸', (
      tester,
    ) async {
      await repo.saveReadingProgress(
        const TopicReadingProgress(
          tid: 78,
          page: 4,
          lou: 66,
          pid: 7866,
          updatedAt: 1000,
        ),
      );

      Future<void> pumpForPlatform(TargetPlatform platform) async {
        final container = ProviderContainer(
          overrides: [
            readingProgressRepositoryProvider.overrideWithValue(repo),
            topicSinglePageProvider.overrideWith2((key) {
              return _StubTopicSinglePageNotifier(key, (k) {
                return _pageState(
                  tid: k.tid,
                  page: k.page,
                  maxPage: 5,
                  replies: [
                    for (var i = 0; i < 10; i++)
                      _reply(tid: k.tid, lou: i, pid: k.tid * 100 + i),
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
            child: AppDesignStyleScope(
              style: AppDesignStyle.apple,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: ToastificationWrapper(
                child: MaterialApp(
                  theme: ThemeData(platform: platform),
                  home: const TopicDetailPage(78, -7, subject: '测试帖'),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await pumpForPlatform(TargetPlatform.iOS);
      final iosDismiss = tester.getSize(
        find.byKey(const ValueKey('reading_resume_dismiss')),
      );
      final iosAction = tester.getSize(
        find.byKey(const ValueKey('reading_resume_action')),
      );
      expect(iosDismiss.width, greaterThanOrEqualTo(44));
      expect(iosDismiss.height, greaterThanOrEqualTo(44));
      expect(iosAction.height, greaterThanOrEqualTo(44));

      await pumpForPlatform(TargetPlatform.macOS);
      final macDismiss = tester.getSize(
        find.byKey(const ValueKey('reading_resume_dismiss')),
      );
      expect(macDismiss.width, lessThan(40));
      expect(macDismiss.height, lessThan(40));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('P1-02 回归：用户滚动结束后立即退出页面，最新阅读楼层已同步持久化不丢失', (tester) async {
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 2,
                replies: [
                  for (var i = 0; i < 15; i++)
                    _reply(
                      tid: k.tid,
                      lou: i,
                      pid: 6000 + i,
                      content: '第 $i 楼长正文内容\n\n${'内容行\n' * 12}',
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
            child: MaterialApp(
              home: TopicDetailPage(60, -7, subject: '滚动持久化测试'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 连续向下滚动多层楼，停稳后立刻销毁页面（无需等待任何防抖定时）
      for (var i = 0; i < 4; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final saved = await repo.getReadingProgress(60);
      expect(saved, isNotNull);
      expect(saved!.page, 1);
      expect(saved.lou, greaterThan(0));
    });

    group('已有深页进度时重新进帖', () {
      const saved = TopicReadingProgress(
        tid: 77,
        page: 5,
        lou: 88,
        pid: 7788,
        updatedAt: 1000,
      );

      ProviderContainer createContainer() {
        final container = ProviderContainer(
          overrides: [
            readingProgressRepositoryProvider.overrideWithValue(repo),
            topicRepositoryProvider.overrideWithValue(
              const _StubLocateTopicRepository((tid: 77, page: 3)),
            ),
            topicSinglePageProvider.overrideWith2((key) {
              return _StubTopicSinglePageNotifier(key, (k) {
                final startLou = (k.page - 1) * 20;
                return _pageState(
                  tid: k.tid,
                  page: k.page,
                  maxPage: 6,
                  replies: [
                    for (var i = 0; i < 20; i++)
                      _reply(
                        tid: k.tid,
                        lou: startLou + i,
                        pid: k.tid * 100 + startLou + i,
                        content: '第 ${startLou + i} 楼长正文内容\n${'内容行\n' * 12}',
                      ),
                  ],
                );
              });
            }),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      Future<void> openTopic(
        WidgetTester tester,
        ProviderContainer container, {
        int? pid,
      }) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: ToastificationWrapper(
              child: MaterialApp(
                home: TopicDetailPage(
                  77,
                  -7,
                  subject: '长篇安科帖',
                  initialPid: pid,
                ),
              ),
            ),
          ),
        );
        // 分步等待首屏数据返回且刷新头收起，但不超过提示条 8 秒自动隐藏时间。
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      Future<void> scrollDown(WidgetTester tester) async {
        for (var i = 0; i < 4; i++) {
          await tester.drag(find.byType(ListView), const Offset(0, -350));
          await tester.pumpAndSettle();
        }
      }

      testWidgets('提示模式未点继续阅读时保留原进度，重新进入仍可续读', (tester) async {
        await repo.saveReadingProgress(saved);
        final container = createContainer();
        final resumeAction = find.byKey(
          const ValueKey('reading_resume_action'),
        );

        await openTopic(tester, container);
        expect(resumeAction, findsOneWidget);
        await scrollDown(tester);
        expect(resumeAction, findsNothing);
        expect(await repo.getReadingProgress(77), saved);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await openTopic(tester, container);
        expect(resumeAction, findsOneWidget);
        expect(find.text('上次读至 第 5 页 · #88 楼'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      });

      testWidgets('关闭模式未预先读取进度时同样保留原进度', (tester) async {
        await repo.saveReadingProgress(saved);
        final container = createContainer();
        await container
            .read(interfaceSettingsProvider.notifier)
            .setReadingResumeMode(ReadingResumeMode.off);

        await openTopic(tester, container);
        expect(container.read(readingProgressProvider), isEmpty);
        await scrollDown(tester);
        expect(await repo.getReadingProgress(77), saved);
      });

      testWidgets('翻页后恢复正常记录，返回第 1 页滚动会更新进度', (tester) async {
        await repo.saveReadingProgress(saved);
        final container = createContainer();

        await openTopic(tester, container);
        await tester.tap(find.byTooltip('下一页'));
        await tester.pumpAndSettle();
        expect((await repo.getReadingProgress(77))?.page, 2);

        await tester.tap(find.byTooltip('上一页'));
        await tester.pumpAndSettle();
        await scrollDown(tester);
        final progress = await repo.getReadingProgress(77);
        expect(progress?.page, 1);
        expect(progress?.lou, greaterThan(0));
      });

      testWidgets('通过书签或回复链接定位时不改动进度，用户滚动后才记录', (tester) async {
        await repo.saveReadingProgress(saved);
        final container = createContainer();

        await openTopic(tester, container, pid: 7745);
        await tester.pumpAndSettle();
        expect(
          container
              .read(topicDetailProvider((tid: 77, authorid: null)))
              .currentPage,
          3,
        );
        expect(find.textContaining('45 楼'), findsOneWidget);
        expect(await repo.getReadingProgress(77), saved);

        await scrollDown(tester);
        final progress = await repo.getReadingProgress(77);
        expect(progress?.page, 3);
        expect(progress?.lou, greaterThan(45));
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('通过书签或回复链接定位后翻页，正常记录新页', (tester) async {
        await repo.saveReadingProgress(saved);
        final container = createContainer();

        await openTopic(tester, container, pid: 7745);
        await tester.pumpAndSettle();
        expect(await repo.getReadingProgress(77), saved);
        await tester.tap(find.byTooltip('下一页'));
        await tester.pumpAndSettle();
        final progress = await repo.getReadingProgress(77);
        expect(progress?.page, 4);
        expect(progress?.lou, 60);
        await tester.pump(const Duration(seconds: 3));
      });
    });

    testWidgets('P1-03 回归：切换到已预加载完成的第 3 页时，激活后正确更新阅读进度', (tester) async {
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              final startLou = (k.page - 1) * 20;
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 4,
                replies: [
                  _reply(tid: k.tid, lou: startLou, pid: 7000 + startLou),
                  _reply(tid: k.tid, lou: startLou + 1, pid: 7001 + startLou),
                ],
              );
            });
          }),
        ],
      );
      addTearDown(container.dispose);

      // 先预加载第 3 页缓存，模拟横滑预挂载或重访缓存页
      final keepPage3 = container.listen(
        topicSinglePageProvider((tid: 70, page: 3, authorid: null)),
        (_, _) {},
      );
      addTearDown(keepPage3.close);
      await container
          .read(
            topicSinglePageProvider((tid: 70, page: 3, authorid: null))
                .notifier,
          )
          .refresh();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(home: TopicDetailPage(70, -7, subject: '切页测试')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 通过页码选择弹窗直接跳到第 3 页（已预加载有缓存）
      await tester.tap(find.byTooltip('跳转页码'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('page_jump_input')),
        '3',
      );
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();

      final saved = await repo.getReadingProgress(70);
      expect(saved?.page, 3);
      expect(saved?.lou, 40);
    });

    testWidgets('自动跳转模式直接打开上次页码；显式传入 initialPage=1 时不被自动续读劫持', (tester) async {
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
              final startLou = (k.page - 1) * 20;
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 5,
                replies: [
                  _reply(tid: k.tid, lou: startLou, pid: 8800 + startLou),
                  _reply(tid: k.tid, lou: 65, pid: 8865),
                ],
              );
            });
          }),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(interfaceSettingsProvider.notifier)
          .setReadingResumeMode(ReadingResumeMode.auto);

      // 1) 未传 initialPage：自动跳至第 4 页且不请求第 1 页
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(home: TopicDetailPage(88, -7, subject: '长篇安科帖')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requestedPages, [4]);
      expect(
        container
            .read(topicDetailProvider((tid: 88, authorid: null)))
            .currentPage,
        4,
      );
      await tester.pump(const Duration(seconds: 3));

      // 退出页面后以显式 initialPage: 1（如 read.php?tid=88&page=1）重新进入：应打开第 1 页
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      requestedPages.clear();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ToastificationWrapper(
            child: MaterialApp(
              home: TopicDetailPage(88, -7, subject: '长篇安科帖', initialPage: 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requestedPages, [1]);
      expect(
        container
            .read(topicDetailProvider((tid: 88, authorid: null)))
            .currentPage,
        1,
      );
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('P2-03 回归：楼层跳转使用服务端真实 replyPageRows 计算页码', (tester) async {
      final container = ProviderContainer(
        overrides: [
          readingProgressRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2((key) {
            return _StubTopicSinglePageNotifier(key, (k) {
              final startLou = (k.page - 1) * 10;
              return _pageState(
                tid: k.tid,
                page: k.page,
                maxPage: 5,
                replyPageRows: 10,
                replies: [
                  for (var i = 0; i < 10; i++)
                    _reply(
                      tid: k.tid,
                      lou: startLou + i,
                      pid: 9000 + startLou + i,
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
            child: MaterialApp(
              home: TopicDetailPage(91, -7, subject: '10条每页测试'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('跳转页码'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('楼层'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('page_jump_input')),
        '25',
      );
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();

      // 每页 10 条时 25 楼应落在第 3 页（0~9 第1页，10~19 第2页，20~29 第3页）
      expect(
        container
            .read(topicDetailProvider((tid: 91, authorid: null)))
            .currentPage,
        3,
      );
      // 用户在帖内主动跳楼仍应记录为阅读进度
      final saved = await repo.getReadingProgress(91);
      expect(saved?.page, 3);
      expect(saved?.lou, 25);
      await tester.pump(const Duration(seconds: 3));
    });

    group('页面首次加载途中设置目标楼层', () {
      Future<ProviderContainer> pumpTopic(
        WidgetTester tester,
        _SlowTopicRepository topicRepository,
      ) async {
        final container = ProviderContainer(
          overrides: [
            readingProgressRepositoryProvider.overrideWithValue(repo),
            topicRepositoryProvider.overrideWithValue(topicRepository),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ToastificationWrapper(
              child: MaterialApp(home: TopicDetailPage(92, -7)),
            ),
          ),
        );
        return container;
      }

      testWidgets('正文到达前点继续阅读，沿用进行中的请求并定位到楼层', (tester) async {
        await repo.saveReadingProgress(
          const TopicReadingProgress(tid: 92, page: 1, lou: 15, updatedAt: 1),
        );
        final topicRepository = _SlowTopicRepository(
          maxPage: 1,
          delayOf: (_) => const Duration(seconds: 4),
        );
        await pumpTopic(tester, topicRepository);
        await settleFrames(tester, frames: 10);

        await tester.tap(find.byKey(const ValueKey('reading_resume_action')));
        await settleFrames(tester, frames: 45);

        expect(topicRepository.requestedPages, [1]);
        expect(find.text('暂无回复'), findsNothing);
        expect(
          find.textContaining('第 15 楼正文内容', findRichText: true),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('翻到的页还没加载完就跳到该页楼层，不会退回第 1 页', (tester) async {
        final topicRepository = _SlowTopicRepository(
          maxPage: 6,
          delayOf: (page) => Duration(seconds: page == 1 ? 0 : 6),
        );
        final container = await pumpTopic(tester, topicRepository);
        await settleFrames(tester);

        await tester.tap(find.byTooltip('下一页'));
        await settleFrames(tester, frames: 8);
        await tester.tap(find.byTooltip('跳转页码'));
        await settleFrames(tester, frames: 6);
        await tester.tap(find.text('楼层'));
        await settleFrames(tester, frames: 4);
        await tester.enterText(
          find.byKey(const ValueKey('page_jump_input')),
          '25',
        );
        await tester.tap(find.text('确认'));
        await settleFrames(tester, frames: 80);

        final detail = container.read(
          topicDetailProvider((tid: 92, authorid: null)),
        );
        expect(topicRepository.requestedPages, [1, 2]);
        expect((detail.currentPage, detail.maxPage), (2, 6));
        expect(
          find.textContaining('第 25 楼正文内容', findRichText: true),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
      });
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

      await tester.tap(find.byTooltip('楼层操作').first);
      await tester.pumpAndSettle();
      expect(find.text('加入书签'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('楼层操作').last);
      await tester.pumpAndSettle();
      expect(find.text('加入书签'), findsOneWidget);
      await tester.tap(find.text('加入书签'));
      await tester.pumpAndSettle();

      expect(container.read(replyBookmarksProvider).contains(30005), isTrue);
      expect(find.byTooltip('已加入书签'), findsOneWidget);

      await tester.tap(find.byTooltip('楼层操作').last);
      await tester.pumpAndSettle();
      expect(find.text('移除书签'), findsOneWidget);
      await tester.tap(find.text('移除书签'));
      await tester.pumpAndSettle();

      expect(container.read(replyBookmarksProvider).contains(30005), isFalse);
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

      // 行尾没有按钮，长按弹出菜单
      expect(find.byTooltip('更多操作'), findsNothing);
      await tester.longPress(find.text('书签测试主题'));
      await settleFrames(tester);
      for (final label in ['定位到原帖', '复制楼层链接', '在浏览器中打开', '移除书签']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tapAt(const Offset(5, 5));
      await settleFrames(tester);
      expect(find.text('移除书签'), findsNothing);

      await tester.tap(find.text('书签测试主题'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final detailSingle = tester.widget<TopicDetailPage>(
        find.byType(TopicDetailPage),
      );
      expect(detailSingle.onlyPost, isTrue);
      expect(detailSingle.initialPid, 5501);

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
