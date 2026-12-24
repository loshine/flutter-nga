import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';
import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_page_select_dialog.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_single_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _PendingTopicSinglePageNotifier extends TopicSinglePageNotifier {
  _PendingTopicSinglePageNotifier(
    super.key,
    this.completer,
    this.started, {
    this.onRefresh,
  });

  final Completer<TopicSinglePageState> completer;
  final Completer<void> started;
  final VoidCallback? onRefresh;
  int refreshCount = 0;

  @override
  Future<TopicSinglePageState> refresh() async {
    refreshCount++;
    onRefresh?.call();
    if (!started.isCompleted) started.complete();
    return state = await completer.future;
  }
}

class _TopicRequestHarness {
  final requests = <TopicSinglePageKey, Completer<TopicSinglePageState>>{};
  final refreshStarts = <TopicSinglePageKey, Completer<void>>{};
  final refreshCounts = <TopicSinglePageKey, int>{};

  TopicSinglePageNotifier createNotifier(TopicSinglePageKey key) {
    final completer = requests.putIfAbsent(
      key,
      () => Completer<TopicSinglePageState>(),
    );
    final started = refreshStarts.putIfAbsent(key, Completer<void>.new);
    return _PendingTopicSinglePageNotifier(
      key,
      completer,
      started,
      onRefresh: () => refreshCounts[key] = (refreshCounts[key] ?? 0) + 1,
    );
  }

  /// 清理已释放页的旧 completer，便于重进同一帖子时捕获新一次请求。
  void reset(TopicSinglePageKey key) {
    requests.remove(key);
    refreshStarts.remove(key);
  }

  Future<void> waitForRefreshStart(
    WidgetTester tester,
    TopicSinglePageKey key,
  ) async {
    final started = refreshStarts[key]!;
    for (var i = 0; i < 50 && !started.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      started.isCompleted,
      isTrue,
      reason: 'Initial refresh did not start.',
    );
  }

  ProviderContainer createContainer() => ProviderContainer(
    overrides: [topicSinglePageProvider.overrideWith2(createNotifier)],
  );

  Future<void> completeAndSettle(
    WidgetTester tester,
    TopicSinglePageKey key,
    TopicSinglePageState result,
  ) async {
    requests[key]!.complete(result);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }
}

TopicSinglePageState _cachedPageState({
  required int maxPage,
  int maxFloor = 40,
  String subject = '原帖标题',
  String content = '',
  int pid = 1,
  int lou = 0,
}) {
  return TopicSinglePageState(
    maxPage: maxPage,
    maxFloor: maxFloor,
    topic: Topic(tid: 2, subject: subject),
    replyList: [
      Reply.fromJson({
        'tid': 2,
        'pid': pid,
        'lou': lou,
        'content': content,
        'postdate': '12:00',
      }),
    ],
  );
}

void main() {
  testWidgets('new topic starts with its route title and first page', (
    tester,
  ) async {
    final harness = _TopicRequestHarness();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
      ],
    );
    const oldKey = (tid: 1, authorid: null);
    final oldProvider = topicDetailProvider(oldKey);
    final oldSubscription = container.listen(oldProvider, (_, _) {});
    addTearDown(() {
      oldSubscription.close();
      container.dispose();
    });
    container
        .read(oldProvider.notifier)
        .updateMetadata(
          maxPage: 5,
          maxFloor: 100,
          topic: const Topic(tid: 1, subject: '旧标题'),
        );
    container.read(oldProvider.notifier).setCurrentPage(3);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10, subject: '新标题')),
      ),
    );

    expect(find.text('新标题'), findsOneWidget);
    expect(find.text('旧标题'), findsNothing);
    expect(find.text('1/1'), findsOneWidget);
    await harness.waitForRefreshStart(tester, (
      tid: 2,
      page: 1,
      authorid: null,
    ));
  });

  testWidgets('network title replaces an empty route title', (tester) async {
    final harness = _TopicRequestHarness();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
      ],
    );
    addTearDown(container.dispose);
    const requestKey = (tid: 2, page: 1, authorid: null);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );
    await harness.waitForRefreshStart(tester, requestKey);

    harness.requests[requestKey]!.complete(
      const TopicSinglePageState(
        maxPage: 4,
        maxFloor: 80,
        topic: Topic(tid: 2, subject: '接口标题'),
      ),
    );
    await tester.pump();
    await tester.pump();
    // Advance EasyRefresh's processed-state timer before test teardown.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('接口标题'), findsOneWidget);
    expect(find.text('1/4'), findsOneWidget);
  });

  testWidgets(
    'exiting topic disposes cached pages so reopening fetches fresh pagination, while in-topic paging keeps cache',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);
      const page1Key = (tid: 2, page: 1, authorid: 3);
      const page2Key = (tid: 2, page: 2, authorid: 3);
      const detail = TopicDetailPage(2, 10, authorid: 3);
      final detailProvider = topicDetailProvider((tid: 2, authorid: 3));

      Future<void> show(Widget page) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: page),
        ),
      );

      // 首次进入加载第 1 页（共 82 页）
      await show(detail);
      await harness.waitForRefreshStart(tester, page1Key);
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 82, maxFloor: 1640, subject: '长帖标题'),
      );
      expect(find.text('1/82'), findsOneWidget);

      // 同一帖子内翻到第 2 页再切回第 1 页：复用会话内缓存，不重复请求第 1 页
      await tester.tap(find.byTooltip('下一页'));
      await tester.pump(const Duration(milliseconds: 50));
      await harness.waitForRefreshStart(tester, page2Key);
      await harness.completeAndSettle(
        tester,
        page2Key,
        _cachedPageState(
          maxPage: 82,
          maxFloor: 1640,
          subject: '长帖标题',
          pid: 2,
          lou: 20,
        ),
      );
      expect(find.text('2/82'), findsOneWidget);

      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(find.text('1/82'), findsOneWidget);
      expect(harness.refreshCounts[page1Key], 1);
      expect(harness.refreshCounts[page2Key], 1);

      // 退出帖子后，detail 与单页缓存均 autoDispose 释放
      await show(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(container.read(detailProvider.exists), isFalse);
      expect(container.read(topicSinglePageProvider(page1Key).exists), isFalse);
      expect(container.read(topicSinglePageProvider(page2Key).exists), isFalse);

      // 再次进入同一帖子时重新请求，拿到最新的 83 页
      harness.reset(page1Key);
      await show(detail);
      await harness.waitForRefreshStart(tester, page1Key);
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 83, maxFloor: 1650, subject: '长帖标题'),
      );

      expect(harness.refreshCounts[page1Key], 2);
      expect(find.text('1/83'), findsOneWidget);
      expect(container.read(detailProvider).maxFloor, 1650);
    },
  );

  testWidgets('a completed request does not update a disposed detail page', (
    tester,
  ) async {
    final harness = _TopicRequestHarness();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
      ],
    );
    addTearDown(container.dispose);
    const requestKey = (tid: 2, page: 1, authorid: null);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );
    await harness.waitForRefreshStart(tester, requestKey);
    await tester.pumpWidget(const SizedBox.shrink());

    harness.requests[requestKey]!.complete(
      const TopicSinglePageState(
        maxPage: 4,
        maxFloor: 80,
        topic: Topic(tid: 2, subject: '迟到的标题'),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom bar has tooltips and really disables page buttons', (
    tester,
  ) async {
    final harness = _TopicRequestHarness();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
      ],
    );
    addTearDown(container.dispose);
    const detailKey = (tid: 2, authorid: null);
    final detail = container.listen(topicDetailProvider(detailKey), (_, _) {});
    addTearDown(detail.close);
    container
        .read(topicDetailProvider(detailKey).notifier)
        .updateMetadata(maxPage: 3, maxFloor: 60, topic: null);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );
    await harness.waitForRefreshStart(tester, (
      tid: 2,
      page: 1,
      authorid: null,
    ));

    IconButton button(String tooltip) => tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button('上一页').onPressed, isNull);
    expect(button('下一页').onPressed, isNotNull);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(find.byTooltip('回复'), findsOneWidget);

    await tester.tap(find.byTooltip('更多'));
    // 首次刷新挂起时 EasyRefresh 指示器一直在动，不能 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('切换到夜间模式'), findsOneWidget);
    expect(find.text('复制帖子链接'), findsOneWidget);
    expect(find.text('在浏览器中打开'), findsOneWidget);
  });

  group('更多菜单「复制标题」', () {
    const page1 = (tid: 2, page: 1, authorid: null);

    Future<_TopicRequestHarness> pumpDetail(
      WidgetTester tester, {
      String? subject,
      AppDesignStyle style = AppDesignStyle.material,
    }) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: AppDesignStyleScope(
            style: style,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: ToastificationWrapper(
              child: MaterialApp(
                home: TopicDetailPage(2, 10, subject: subject),
              ),
            ),
          ),
        ),
      );
      await harness.waitForRefreshStart(tester, page1);
      return harness;
    }

    for (final style in AppDesignStyle.values) {
      testWidgets('${style.name} 风格复制转义后的完整标题', (tester) async {
        String? clipboard;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final harness = await pumpDetail(tester, style: style);
        await harness.completeAndSettle(
          tester,
          page1,
          _cachedPageState(maxPage: 1, subject: '[讨论] A &amp; B'),
        );

        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('复制标题'));
        await tester.pumpAndSettle();

        expect(clipboard, '[讨论] A & B');
        expect(find.text('已复制标题'), findsOneWidget);
        await cleanUpToasts(tester);
      });
    }

    testWidgets('标题未加载时不显示', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.byTooltip('更多'));
      // 首次刷新挂起时 EasyRefresh 指示器一直在动，不能 pumpAndSettle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('复制帖子链接'), findsOneWidget);
      expect(find.text('复制标题'), findsNothing);
    });
  });

  testWidgets('首次加载完成前禁用跳转页码，加载后按真实页数弹出', (tester) async {
    final harness = _TopicRequestHarness();
    final container = harness.createContainer();
    addTearDown(container.dispose);
    const pageKey = (tid: 2, page: 1, authorid: null);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );
    await harness.waitForRefreshStart(tester, pageKey);

    await tester.tap(find.byTooltip('跳转页码'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TopicPageSelectDialog), findsNothing);

    await harness.completeAndSettle(
      tester,
      pageKey,
      _cachedPageState(maxPage: 10, maxFloor: 200),
    );
    expect(find.byType(TopicPageSelectDialog), findsNothing);

    await tester.tap(find.byTooltip('跳转页码'));
    await tester.pumpAndSettle();
    expect(find.text('共 10 页'), findsOneWidget);
  });

  testWidgets('macOS 首次加载完成前禁用跳转页码与快捷键，加载后均可弹出', (tester) async {
    final harness = _TopicRequestHarness();
    final container = harness.createContainer();
    addTearDown(container.dispose);
    const pageKey = (tid: 2, page: 1, authorid: null);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      ),
    );
    await harness.waitForRefreshStart(tester, pageKey);

    final pageJump = find.byTooltip('跳转页码');
    // 桌面工具栏用 InkWell，底栏用 TextButton，确认测的是工具栏。
    expect(
      find.descendant(of: pageJump, matching: find.byType(TextButton)),
      findsNothing,
    );

    Future<void> pressShortcut() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    }

    await pressShortcut();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TopicPageSelectDialog), findsNothing);
    await tester.tap(pageJump);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TopicPageSelectDialog), findsNothing);

    await harness.completeAndSettle(
      tester,
      pageKey,
      _cachedPageState(maxPage: 10, maxFloor: 200),
    );

    await pressShortcut();
    await tester.pumpAndSettle();
    expect(find.text('共 10 页'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TopicPageSelectDialog), findsNothing);

    await tester.tap(pageJump);
    await tester.pumpAndSettle();
    expect(find.text('共 10 页'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('long press and menu both open the folder picker', (
    tester,
  ) async {
    final harness = _TopicRequestHarness();
    final repository = _PickFolderRepository();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
        topicRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      ToastificationWrapper(
        child: UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      ),
    );

    await tester.longPress(find.byTooltip('收藏'));
    await settleFrames(tester);
    expect(find.text('收藏到'), findsOneWidget);
    await tester.tap(find.text('攻略'));
    await settleFrames(tester);
    expect(repository.calls, ['add 2 22']);

    await tester.tap(find.byTooltip('更多'));
    await settleFrames(tester);
    await tester.tap(find.text('选择收藏夹'));
    await settleFrames(tester);
    expect(find.text('移动到收藏夹'), findsOneWidget);
    await tester.tap(find.text('默认夹'));
    await settleFrames(tester);
    expect(repository.calls, ['add 2 22', 'add 2 11', 'del 2 22']);
    await settleFrames(tester, frames: 60);
  });

  testWidgets('folder picker offers retry when loading fails', (tester) async {
    final harness = _TopicRequestHarness();
    final repository = _PickFolderRepository()..folderError = '连接超时';
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
        topicRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );

    await tester.longPress(find.byTooltip('收藏'));
    await settleFrames(tester);
    expect(find.text('连接超时'), findsOneWidget);
    repository.folderError = null;
    await tester.tap(find.text('重试'));
    await settleFrames(tester);
    expect(find.text('攻略'), findsOneWidget);
  });

  testWidgets('dark theme offers switching to light', (tester) async {
    final harness = _TopicRequestHarness();
    final container = ProviderContainer(
      overrides: [
        topicSinglePageProvider.overrideWith2(harness.createNotifier),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: const TopicDetailPage(2, 10),
        ),
      ),
    );
    await harness.waitForRefreshStart(tester, (
      tid: 2,
      page: 1,
      authorid: null,
    ));
    await tester.tap(find.byTooltip('更多'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('切换到日间模式'), findsOneWidget);
  });

  testWidgets(
    'author-filtered view starts from page 1, keeps original subject, and does not overwrite full topic state',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      const fullKey = (tid: 2, authorid: null);
      final fullSub = container.listen(topicDetailProvider(fullKey), (_, _) {});
      final favSub = container.listen(topicFavouriteProvider(2), (_, _) {});
      addTearDown(() {
        fullSub.close();
        favSub.close();
        container.dispose();
      });

      container
          .read(topicDetailProvider(fullKey).notifier)
          .updateMetadata(
            maxPage: 50,
            maxFloor: 1000,
            topic: const Topic(tid: 2, subject: '原帖标题'),
          );
      container.read(topicDetailProvider(fullKey).notifier).setCurrentPage(10);
      container
          .read(topicFavouriteProvider(2).notifier)
          .markKnownFavourited(11);

      const authorRequestKey = (tid: 2, page: 1, authorid: 99);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, subject: '原帖标题', authorid: 99),
          ),
        ),
      );

      // 只看他从第 1 页开始请求，不沿用全帖第 10/50 页，同时共享收藏状态
      expect(find.text('1/1'), findsOneWidget);
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      await harness.waitForRefreshStart(tester, authorRequestKey);

      await harness.completeAndSettle(
        tester,
        authorRequestKey,
        _cachedPageState(
          maxPage: 2,
          maxFloor: 23,
          subject: '搜索指定用户的发帖',
          pid: 10,
          lou: 5,
        ),
      );

      // 只看他保留传入的原帖标题，且不覆盖全帖的第 10/50 页
      expect(find.text('原帖标题'), findsOneWidget);
      expect(find.text('搜索指定用户的发帖'), findsNothing);
      expect(find.text('1/2'), findsOneWidget);
      expect(container.read(topicDetailProvider(fullKey)).currentPage, 10);
      expect(container.read(topicDetailProvider(fullKey)).maxPage, 50);
    },
  );

  testWidgets(
    'navigating to a cached page with higher maxPage restores updated pagination',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: 99);
      const page2Key = (tid: 2, page: 2, authorid: 99);
      final page2Sub = container.listen(
        topicSinglePageProvider(page2Key),
        (_, _) {},
      );
      addTearDown(page2Sub.close);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 40);
      container.read(topicSinglePageProvider(page2Key).notifier).state =
          _cachedPageState(maxPage: 3, maxFloor: 60, pid: 2, lou: 20);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, subject: '原帖标题', authorid: 99),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);

      // 翻到已缓存的第 2 页，应恢复其保存的 maxPage=3，保留继续翻到第 3 页的能力
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2/3'), findsOneWidget);

      // 只看他打开页码跳转弹窗时不展示「楼层」切换
      await tester.tap(find.text('2/3'));
      await tester.pumpAndSettle();
      expect(find.text('楼层'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'fast maxPage growth during page transition animation keeps user on target page',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: 99);
      const page2Key = (tid: 2, page: 2, authorid: 99);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 40);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, subject: '原帖标题', authorid: 99),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);

      // 点击下一页并在 300ms 动画完成前立刻返回 maxPage=3，应留在第 2 页而非弹回第 1 页
      await tester.tap(find.byTooltip('下一页'));
      await tester.pump(const Duration(milliseconds: 50));
      await harness.waitForRefreshStart(tester, page2Key);

      await harness.completeAndSettle(
        tester,
        page2Key,
        _cachedPageState(maxPage: 3, maxFloor: 60, pid: 2, lou: 20),
      );

      expect(find.text('2/3'), findsOneWidget);
    },
  );

  testWidgets(
    'overflow response clamps cached page 1 maxPage and exiting disposes cached pages',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: 99);
      const page2Key = (tid: 2, page: 2, authorid: 99);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 40);

      Future<void> show(Widget page) => tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: page),
        ),
      );

      await show(const TopicDetailPage(2, 10, subject: '原帖标题', authorid: 99));
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);

      await tester.tap(find.byTooltip('下一页'));
      await tester.pump(const Duration(milliseconds: 50));
      await harness.waitForRefreshStart(tester, page2Key);
      await harness.completeAndSettle(
        tester,
        page2Key,
        const TopicSinglePageState(
          maxPage: 1,
          maxFloor: 20,
          topic: Topic(tid: 2, subject: '原帖标题'),
          replyList: [],
        ),
      );
      expect(find.text('1/1'), findsOneWidget);
      expect(container.read(topicSinglePageProvider(page1Key)).maxPage, 1);

      // 退出页面后缓存随之释放
      await show(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(container.read(topicSinglePageProvider(page1Key).exists), isFalse);
      expect(container.read(topicSinglePageProvider(page2Key).exists), isFalse);
    },
  );

  testWidgets(
    'editing a reply on a non-last page refreshes the current page immediately',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: null);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 3, maxFloor: 60);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1/3'), findsOneWidget);

      // 非末页收到普通回帖通知不刷新第 1 页
      final page1Notifier = container.read(
        topicSinglePageProvider(page1Key).notifier,
      ) as _PendingTopicSinglePageNotifier;
      container
          .read(topicReplyPublishedTickProvider(2).notifier)
          .notifyPublished();
      await tester.pump(const Duration(milliseconds: 50));
      expect(harness.refreshStarts[page1Key]!.isCompleted, isFalse);
      expect(page1Notifier.refreshCount, 0);

      // 非末页收到编辑通知立即刷新当前页；即使刷新在途发生重建，新正文仍应覆盖旧楼层缓存
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();
      await tester.pump(const Duration(milliseconds: 50));
      await harness.waitForRefreshStart(tester, page1Key);
      expect(page1Notifier.refreshCount, 1);

      // 模拟刷新在途软键盘收起/视口变化触发重绘
      tester.view.viewInsets = const FakeViewPadding(bottom: 120);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      tester.view.resetViewInsets();
      await tester.pump();

      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 3, maxFloor: 60, content: '编辑后的最新楼层正文'),
      );
      expect(
        find.textContaining('编辑后的最新楼层正文', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'reopening previously cached author-filtered view refreshes after editing in full topic',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const authorPage1Key = (tid: 2, page: 1, authorid: 123);
      container.read(topicSinglePageProvider(authorPage1Key).notifier).state =
          _cachedPageState(maxPage: 1, maxFloor: 5, content: '旧正文');

      // 在全帖完成编辑后递增编辑版本号
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10, authorid: 123)),
        ),
      );
      await harness.waitForRefreshStart(tester, authorPage1Key);
      await harness.completeAndSettle(
        tester,
        authorPage1Key,
        _cachedPageState(maxPage: 1, maxFloor: 5, content: '同步后的新正文'),
      );

      expect(
        find.textContaining('同步后的新正文', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'edit tick arriving during an in-flight refresh triggers a follow-up refresh',
    (tester) async {
      final firstCompleter = Completer<TopicSinglePageState>();
      final secondCompleter = Completer<TopicSinglePageState>();
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      var callCount = 0;

      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(
            (key) => _QueuedTopicSinglePageNotifier(key, () {
              callCount++;
              if (callCount == 1) {
                firstStarted.complete();
                return firstCompleter.future;
              }
              secondStarted.complete();
              return secondCompleter.future;
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      for (var i = 0; i < 50 && !firstStarted.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(firstStarted.isCompleted, isTrue);

      // 首次刷新仍在途时收到编辑成功通知，应排队等待补刷
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();
      await tester.pump();

      firstCompleter.complete(
        _cachedPageState(maxPage: 1, maxFloor: 5, content: '旧请求返回的正文'),
      );
      for (var i = 0; i < 50 && !secondStarted.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(secondStarted.isCompleted, isTrue);
      expect(callCount, 2);

      secondCompleter.complete(
        _cachedPageState(maxPage: 1, maxFloor: 5, content: '补刷得到的编辑后正文'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('补刷得到的编辑后正文', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'floors missing pid do not collide in widget cache and author view syncs edited main title',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const authorPage1Key = (tid: 2, page: 1, authorid: 123);
      container
          .read(topicSinglePageProvider(authorPage1Key).notifier)
          .state = TopicSinglePageState(
        maxPage: 1,
        maxFloor: 2,
        topic: const Topic(tid: 2, subject: '旧主楼标题'),
        replyList: [
          Reply.fromJson({
            'tid': 2,
            'fid': 10,
            'pid': 0,
            'lou': 0,
            'content': '主楼独立正文',
            'postdate': '12:00',
          }),
          Reply.fromJson({
            'tid': 2,
            'fid': 10,
            'pid': 0,
            'lou': 1,
            'content': '普通回复独立正文',
            'postdate': '12:01',
          }),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, subject: '旧主楼标题', authorid: 123),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 两个缺 pid 楼层各自展示正确正文，不串用主楼缓存
      expect(find.textContaining('主楼独立正文', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('普通回复独立正文', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('旧主楼标题'), findsOneWidget);

      // 在含明确主楼（pid == 0）的「只看他」视图完成主楼编辑后，顶部标题应同步更新
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();
      await harness.waitForRefreshStart(tester, authorPage1Key);
      await harness.completeAndSettle(
        tester,
        authorPage1Key,
        _cachedPageState(
          maxPage: 1,
          maxFloor: 2,
          subject: '修改后的新主楼标题',
          content: '主楼最新正文',
          pid: 0,
          lou: 0,
        ),
      );
      expect(find.text('修改后的新主楼标题'), findsOneWidget);
    },
  );

  testWidgets('silent edit refresh preserves scroll offset on current page', (
    tester,
  ) async {
    final harness = _TopicRequestHarness();
    final container = harness.createContainer();
    addTearDown(container.dispose);

    const page1Key = (tid: 2, page: 1, authorid: null);
    List<Reply> buildFloors(String suffix) => [
      for (var i = 0; i < 15; i++)
        Reply.fromJson({
          'tid': 2,
          'fid': 10,
          'pid': i,
          'lou': i,
          'content': '第 $i 楼正文内容 $suffix\n第二行\n第三行\n第四行',
          'postdate': '12:00',
        }),
    ];

    container
        .read(topicSinglePageProvider(page1Key).notifier)
        .state = TopicSinglePageState(
      maxPage: 1,
      maxFloor: 15,
      topic: const Topic(tid: 2, subject: '长页帖子'),
      replyList: buildFloors('旧版'),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TopicDetailPage(2, 10)),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(600);
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(400));

    container.read(topicReplyEditedTickProvider(2).notifier).notifyPublished();
    await harness.waitForRefreshStart(tester, page1Key);
    await harness.completeAndSettle(
      tester,
      page1Key,
      TopicSinglePageState(
        maxPage: 1,
        maxFloor: 15,
        topic: const Topic(tid: 2, subject: '长页帖子'),
        replyList: buildFloors('新版'),
      ),
    );

    expect(scrollable.position.pixels, greaterThan(400));
  });

  testWidgets(
    'pull-to-refresh overlapping a silent edit refresh finishes EasyRefresh cleanly',
    (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: null);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 1, maxFloor: 5, content: '旧正文');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      // 先触发静默编辑刷新（保持在途）
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();
      await harness.waitForRefreshStart(tester, page1Key);

      // 静默刷新未完成时手动触发 EasyRefresh 下拉刷新
      final easyRefresh = tester.widget<EasyRefresh>(find.byType(EasyRefresh));
      final controller = easyRefresh.controller!;
      unawaited(controller.callRefresh(duration: null));
      await tester.pump();

      // 完成在途的静默刷新后，EasyRefresh 应被正常 finishRefresh，收起后回到 inactive
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 1, maxFloor: 5, content: '最新正文'),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(controller.headerState?.mode, IndicatorMode.inactive);
    },
  );

  testWidgets(
    'published tick arriving during an in-flight silent edit refresh on last page triggers a follow-up refresh',
    (tester) async {
      final firstCompleter = Completer<TopicSinglePageState>();
      final secondCompleter = Completer<TopicSinglePageState>();
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      var callCount = 0;

      const page1Key = (tid: 2, page: 1, authorid: null);
      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(
            (key) => _QueuedTopicSinglePageNotifier(key, () {
              callCount++;
              if (callCount == 1) {
                firstStarted.complete();
                return firstCompleter.future;
              }
              secondStarted.complete();
              return secondCompleter.future;
            }),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 1, maxFloor: 5, content: '初始正文');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      // 末页先触发静默编辑刷新
      container
          .read(topicReplyEditedTickProvider(2).notifier)
          .notifyPublished();
      for (var i = 0; i < 50 && !firstStarted.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(firstStarted.isCompleted, isTrue);

      // 静默刷新在途期间又发表了新回复
      container
          .read(topicReplyPublishedTickProvider(2).notifier)
          .notifyPublished();
      await tester.pump();

      firstCompleter.complete(
        _cachedPageState(maxPage: 1, maxFloor: 5, content: '编辑后尚未含新回复'),
      );
      for (var i = 0; i < 50 && !secondStarted.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(secondStarted.isCompleted, isTrue);
      expect(callCount, 2);

      secondCompleter.complete(
        _cachedPageState(maxPage: 1, maxFloor: 6, content: '补刷后包含新回复'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('补刷后包含新回复', findRichText: true),
        findsOneWidget,
      );
    },
  );

  group('底部上拉翻页/刷新与可选左右滑动翻页', () {
    testWidgets('非末页上拉加载更多直接翻到下一页，末页保持上拉刷新当前页', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      const page2Key = (tid: 2, page: 2, authorid: null);
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);

      final page2Sub = container.listen(
        topicSinglePageProvider(page2Key),
        (_, _) {},
      );
      addTearDown(page2Sub.close);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 25, pid: 10, content: '第一页');
      container.read(topicSinglePageProvider(page2Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 25, pid: 20, content: '第二页');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      // 第 1 页（非末页）挂载 onLoad，关闭 infiniteOffset，文案提示加载下一页。
      final page1Refresh = tester.widget<EasyRefresh>(find.byType(EasyRefresh));
      expect(page1Refresh.onLoad, isNotNull);
      expect(page1Refresh.footer, isA<M3ExpressiveLoadFooter>());
      final page1Footer = page1Refresh.footer as M3ExpressiveLoadFooter;
      expect(page1Footer.infiniteOffset, isNull);
      expect(page1Footer.avoidFloatingBottomBar, isTrue);
      expect(page1Footer.safeArea, isFalse);
      expect(page1Footer.dragText, '上拉加载下一页');

      // 触发非末页上拉加载更多：不重拉第 1 页，直接翻到第 2 页。
      await page1Refresh.onLoad!();
      await tester.pumpAndSettle();

      expect(harness.refreshStarts[page1Key]!.isCompleted, isFalse);
      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        2,
      );
      expect(find.textContaining('第二页', findRichText: true), findsOneWidget);

      // 第 2 页（末页）同样挂载 onLoad，文案提示刷新当前页。
      final page2Refresh = tester.widget<EasyRefresh>(
        find.byType(EasyRefresh).last,
      );
      expect(page2Refresh.onLoad, isNotNull);
      expect(page2Refresh.footer, isA<M3ExpressiveLoadFooter>());
      final page2Footer = page2Refresh.footer as M3ExpressiveLoadFooter;
      expect(page2Footer.infiniteOffset, isNull);
      expect(page2Footer.avoidFloatingBottomBar, isTrue);
      expect(page2Footer.safeArea, isFalse);
      expect(page2Footer.dragText, '上拉刷新当前页');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('末页上拉刷新本页无新增但跨入下一页时自动跳转', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      final page2Started = Completer<void>();
      final page2Completer = Completer<TopicSinglePageState>();

      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2((key) {
            if (key == page1Key) {
              return _QueuedTopicSinglePageNotifier(
                key,
                () async => _cachedPageState(
                  maxPage: 2,
                  maxFloor: 21,
                  pid: 10,
                  content: '第一页原内容',
                ),
              );
            }
            return _QueuedTopicSinglePageNotifier(key, () {
              if (!page2Started.isCompleted) page2Started.complete();
              return page2Completer.future;
            });
          }),
        ],
      );
      addTearDown(container.dispose);

      // 初始只有 1 页，最后一条 pid=10。
      container
          .read(topicSinglePageProvider(page1Key).notifier)
          .state = _cachedPageState(
        maxPage: 1,
        maxFloor: 20,
        pid: 10,
        content: '第一页原内容',
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      // 触发末页底部 onLoad：本页仍为 pid=10，但 maxPage 增长到 2。
      final easyRefresh = tester.widget<EasyRefresh>(find.byType(EasyRefresh));
      expect(easyRefresh.onLoad, isNotNull);
      await easyRefresh.onLoad!();
      await tester.pump();
      await tester.pump();

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        2,
      );
      for (var i = 0; i < 50 && !page2Started.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(page2Started.isCompleted, isTrue);

      page2Completer.complete(
        _cachedPageState(maxPage: 2, maxFloor: 21, pid: 21, content: '第二页新楼层'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('第二页新楼层', findRichText: true), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('末页上拉刷新本页有新增楼层时停留在当前页展示新内容', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(
            (key) => _QueuedTopicSinglePageNotifier(
              key,
              () async => TopicSinglePageState(
                maxPage: 1,
                maxFloor: 2,
                topic: const Topic(tid: 2, subject: '原帖标题'),
                replyList: [
                  Reply.fromJson({
                    'tid': 2,
                    'pid': 10,
                    'lou': 0,
                    'content': '原有楼层',
                    'postdate': '12:00',
                  }),
                  Reply.fromJson({
                    'tid': 2,
                    'pid': 11,
                    'lou': 1,
                    'content': '新增楼层',
                    'postdate': '12:05',
                  }),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 1, maxFloor: 1, pid: 10, content: '原有楼层');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      final easyRefresh = tester.widget<EasyRefresh>(find.byType(EasyRefresh));
      await easyRefresh.onLoad!();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        1,
      );
      expect(find.textContaining('新增楼层', findRichText: true), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    Future<
      ({
        _TopicRequestHarness harness,
        ProviderContainer container,
        EasyRefresh easyRefresh,
      })
    >
    pumpAutoNextPageDisabled(
      WidgetTester tester, {
      required TopicSinglePageState initialPage1,
    }) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      final harness = _TopicRequestHarness();
      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              const InterfaceSettingsState(pullUpAutoNextPage: false),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          initialPage1;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      return (
        harness: harness,
        container: container,
        easyRefresh: tester.widget<EasyRefresh>(find.byType(EasyRefresh)),
      );
    }

    testWidgets('关闭上拉自动翻页时，非末页上拉改为刷新当前页且不翻页', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      final (
        :harness,
        :container,
        :easyRefresh,
      ) = await pumpAutoNextPageDisabled(
        tester,
        initialPage1: _cachedPageState(
          maxPage: 2,
          maxFloor: 25,
          pid: 10,
          content: '第一页旧内容',
        ),
      );

      expect(easyRefresh.onLoad, isNotNull);
      final footer = easyRefresh.footer as M3ExpressiveLoadFooter;
      expect(footer.dragText, '上拉刷新当前页');

      final loadFuture = easyRefresh.onLoad!();
      await harness.waitForRefreshStart(tester, page1Key);
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(
          maxPage: 3,
          maxFloor: 45,
          pid: 10,
          content: '第一页刷新后内容',
        ),
      );
      await loadFuture;

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        1,
      );
      expect(find.text('1/3'), findsOneWidget);
      expect(
        find.textContaining('第一页刷新后内容', findRichText: true),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('关闭上拉自动翻页时，末页上拉刷新跨入下一页也不自动跳转', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      const page2Key = (tid: 2, page: 2, authorid: null);
      final (
        :harness,
        :container,
        :easyRefresh,
      ) = await pumpAutoNextPageDisabled(
        tester,
        initialPage1: _cachedPageState(
          maxPage: 1,
          maxFloor: 20,
          pid: 10,
          content: '第一页原内容',
        ),
      );

      expect(easyRefresh.onLoad, isNotNull);
      final loadFuture = easyRefresh.onLoad!();
      await harness.waitForRefreshStart(tester, page1Key);
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 2, maxFloor: 21, pid: 10, content: '第一页原内容'),
      );
      await loadFuture;

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        1,
      );
      expect(find.text('1/2'), findsOneWidget);
      expect(harness.requests.containsKey(page2Key), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('左右滑动翻页开关控制 TabBarView 手势翻页，macOS 保持禁用', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      const page2Key = (tid: 2, page: 2, authorid: null);
      final harness = _TopicRequestHarness();
      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              const InterfaceSettingsState(swipePageTurnEnabled: false),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final page2Sub = container.listen(
        topicSinglePageProvider(page2Key),
        (_, _) {},
      );
      addTearDown(page2Sub.close);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 25, pid: 10, content: '第一页');
      container.read(topicSinglePageProvider(page2Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 25, pid: 20, content: '第二页');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TabBarView>(find.byType(TabBarView)).physics,
        isA<NeverScrollableScrollPhysics>(),
      );

      // 开启左右滑动翻页后，TabBarView 支持横滑切页并同步当前页码。
      container.read(interfaceSettingsProvider.notifier).state =
          const InterfaceSettingsState(swipePageTurnEnabled: true);
      await tester.pumpAndSettle();

      expect(
        tester.widget<TabBarView>(find.byType(TabBarView)).physics,
        isA<PageScrollPhysics>(),
      );

      await tester.drag(find.byType(TabBarView), const Offset(-500, 0));
      await tester.pumpAndSettle();

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        2,
      );
      expect(find.textContaining('第二页', findRichText: true), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('macOS 桌面端即使开启开关也保持禁用横滑翻页', (tester) async {
      const page1Key = (tid: 2, page: 1, authorid: null);
      final harness = _TopicRequestHarness();
      final container = ProviderContainer(
        overrides: [
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              const InterfaceSettingsState(swipePageTurnEnabled: true),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(topicSinglePageProvider(page1Key).notifier).state =
          _cachedPageState(maxPage: 2, maxFloor: 25, pid: 10, content: '第一页');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: TopicDetailPage(2, 10)),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TabBarView>(find.byType(TabBarView)).physics,
        isA<NeverScrollableScrollPhysics>(),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('传入 initialPage 时直接加载目标页而不提前请求第 1 页', (tester) async {
      final harness = _TopicRequestHarness();
      final container = harness.createContainer();
      addTearDown(container.dispose);
      const page1Key = (tid: 2, page: 1, authorid: null);
      const page3Key = (tid: 2, page: 3, authorid: null);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, initialPage: 3),
          ),
        ),
      );
      await harness.waitForRefreshStart(tester, page3Key);
      expect(harness.refreshStarts.containsKey(page1Key), isFalse);

      await harness.completeAndSettle(
        tester,
        page3Key,
        _cachedPageState(
          maxPage: 5,
          maxFloor: 95,
          pid: 300,
          content: '第 3 页内容',
        ),
      );

      expect(
        container
            .read(topicDetailProvider((tid: 2, authorid: null)))
            .currentPage,
        3,
      );
      expect(
        container.read(topicDetailProvider((tid: 2, authorid: null))).maxPage,
        5,
      );
      expect(find.text('3/5'), findsOneWidget);
      expect(
        find.textContaining('第 3 页内容', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('传入 initialPid 时先定位目标页而不提前请求第 1 页，加载后滚动并高亮目标楼层', (
      tester,
    ) async {
      final harness = _TopicRequestHarness();
      final locateCompleter = Completer<LocatedReplyTarget?>();
      final fakeRepo = _LocateTopicRepository((pid) => locateCompleter.future);
      final container = ProviderContainer(
        overrides: [
          topicRepositoryProvider.overrideWithValue(fakeRepo),
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
        ],
      );
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: null);
      const page3Key = (tid: 2, page: 3, authorid: null);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(2, 10, subject: '定位原帖', initialPid: 315),
          ),
        ),
      );
      await tester.pump();

      // 定位完成前显示定位态，绝不提前请求第 1 页
      expect(find.text('正在定位回复...'), findsOneWidget);
      expect(harness.refreshStarts.containsKey(page1Key), isFalse);
      expect(fakeRepo.requestedPids, [315]);

      locateCompleter.complete((tid: 2, page: 3));
      await tester.pump();
      await tester.pump();
      await harness.waitForRefreshStart(tester, page3Key);
      expect(harness.refreshStarts.containsKey(page1Key), isFalse);

      // 构造 16 条较高楼层，目标 pid=315 在末尾区域，验证滚动进入视口
      final replies = [
        for (var i = 0; i < 16; i++)
          Reply.fromJson({
            'tid': 2,
            'pid': 300 + i,
            'lou': 40 + i,
            'content': List.filled(6, '第${40 + i}楼占位正文内容').join('<br/>'),
            'postdate': '12:${i.toString().padLeft(2, '0')}',
          }),
      ];

      await harness.completeAndSettle(
        tester,
        page3Key,
        TopicSinglePageState(
          page: 3,
          maxPage: 5,
          maxFloor: 100,
          topic: const Topic(tid: 2, subject: '定位原帖'),
          replyList: replies,
        ),
      );

      expect(find.text('3/5'), findsOneWidget);
      final targetFinder = find.textContaining(
        '第55楼占位正文内容',
        findRichText: true,
      );
      expect(targetFinder, findsOneWidget);
      final viewportHeight = tester.getSize(find.byType(ListView)).height;
      final targetTop = tester.getTopLeft(targetFinder.first).dy;
      expect(targetTop, greaterThanOrEqualTo(0));
      expect(targetTop, lessThan(viewportHeight));

      // 推进高亮淡出计时器，验证无未清理 timer
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('仅传 initialPid（无 tid）时通过定位回填 tid 与页码并打开目标页', (tester) async {
      final harness = _TopicRequestHarness();
      final fakeRepo = _LocateTopicRepository(
        (pid) async => (tid: 88, page: 2),
      );
      final container = ProviderContainer(
        overrides: [
          topicRepositoryProvider.overrideWithValue(fakeRepo),
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
        ],
      );
      addTearDown(container.dispose);

      const page2Key = (tid: 88, page: 2, authorid: null);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(null, null, initialPid: 8801),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await harness.waitForRefreshStart(tester, page2Key);
      await harness.completeAndSettle(
        tester,
        page2Key,
        TopicSinglePageState(
          page: 2,
          maxPage: 4,
          maxFloor: 80,
          topic: const Topic(tid: 88, subject: '深链回填主题'),
          replyList: [
            Reply.fromJson({
              'tid': 88,
              'pid': 8801,
              'lou': 25,
              'content': '深链目标回复正文',
              'postdate': '13:00',
            }),
          ],
        ),
      );

      expect(find.text('深链回填主题'), findsOneWidget);
      expect(find.text('2/4'), findsOneWidget);
      expect(
        find.textContaining('深链目标回复正文', findRichText: true),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('initialPid 定位返回 null 时：有 tid 回退首页，无 tid 展示重试', (tester) async {
      final harness = _TopicRequestHarness();
      final fakeRepo = _LocateTopicRepository((_) async => null);
      final container = ProviderContainer(
        overrides: [
          topicRepositoryProvider.overrideWithValue(fakeRepo),
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
        ],
      );
      addTearDown(container.dispose);

      const page1Key = (tid: 2, page: 1, authorid: null);
      await tester.pumpWidget(
        ToastificationWrapper(
          child: UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: TopicDetailPage(2, 10, subject: '兜底主题', initialPid: 999),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await harness.waitForRefreshStart(tester, page1Key);
      await harness.completeAndSettle(
        tester,
        page1Key,
        _cachedPageState(maxPage: 2, maxFloor: 30, pid: 1, content: '首页正文'),
      );
      expect(find.textContaining('首页正文', findRichText: true), findsOneWidget);

      // 无 tid 且定位失败时展示重试入口
      await tester.pumpWidget(
        ToastificationWrapper(
          child: UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: TopicDetailPage(null, null, initialPid: 999),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未找到该回复所在的主题'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      await cleanUpToasts(tester);
    });

    testWidgets('onlyPost 模式单栏仅拉单条回复，隐藏 0 楼并点击进入主题跳转完整原帖定位', (tester) async {
      Uri? enteredUri;
      final fakeRepo = _LocateTopicRepository(
        (_) async => (tid: 88, page: 2),
        onGetTopicReplies: (pid) async => TopicDetailData(
          userList: {'7': User(uid: 7, username: '单楼作者')},
          replyList: {
            '0': Reply.fromJson({
              'tid': 88,
              'fid': 10,
              'pid': pid,
              'lou': 0,
              'authorid': 7,
              'content': '这是单条回复独立视图正文',
              'postdate': '2026-12-17 12:00',
            }),
          },
          groupList: const {},
          medalList: const {},
          reputationList: const {},
          rows: 1,
          currentRows: 1,
          replyPageRows: 20,
          topic: const Topic(tid: 88, fid: 10, subject: '单条回复原帖标题'),
          hotReplies: const [],
        ),
      );

      final router = GoRouter(
        initialLocation: '/only',
        routes: [
          GoRoute(
            path: '/only',
            builder: (_, _) =>
                const TopicDetailPage(88, 10, initialPid: 8801, onlyPost: true),
          ),
          GoRoute(
            path: Routes.TOPIC_DETAIL,
            builder: (_, state) {
              enteredUri = state.uri;
              return const Scaffold(body: Text('已进入完整主题'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [topicRepositoryProvider.overrideWithValue(fakeRepo)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // onlyPost 模式不触发 locateReplyPage
      expect(fakeRepo.requestedPids, isEmpty);
      expect(
        find.textContaining('这是单条回复独立视图正文', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('[单条回复]'), findsOneWidget);
      expect(find.text('单条回复'), findsNothing);
      expect(find.text('[0 楼]'), findsNothing);
      expect(find.text('进入主题'), findsOneWidget);

      // 正文上方的原帖标题可选择，菜单也提供「复制标题」
      expect(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.text('单条回复原帖标题'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('复制标题'), findsOneWidget);
      expect(find.text('复制回复链接'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      final semanticsHandle = tester.ensureSemantics();
      try {
        final enterSemantics = tester.getSemantics(
          find.byKey(const ValueKey('topic_only_post_enter_topic')),
        );
        expect(enterSemantics.label, '进入主题');
        expect(enterSemantics.flagsCollection.isButton, isTrue);
        expect(
          enterSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
      } finally {
        semanticsHandle.dispose();
      }

      await tester.tap(
        find.byKey(const ValueKey('topic_only_post_enter_topic')),
      );
      await tester.pumpAndSettle();

      expect(enteredUri?.path, Routes.TOPIC_DETAIL);
      expect(enteredUri?.queryParameters['tid'], '88');
      expect(enteredUri?.queryParameters['pid'], '8801');
      expect(enteredUri?.queryParameters.containsKey('onlyPost'), isFalse);
    });

    testWidgets('onlyPost 双栏内嵌模式点击进入主题首帧直接显示定位中，不闪现错误页', (tester) async {
      final harness = _TopicRequestHarness();
      final locateCompleter = Completer<LocatedReplyTarget?>();
      final fakeRepo = _LocateTopicRepository(
        (_) => locateCompleter.future,
        onGetTopicReplies: (pid) async => TopicDetailData(
          userList: {'7': User(uid: 7, username: '单楼作者')},
          replyList: {
            '0': Reply.fromJson({
              'tid': 88,
              'fid': 10,
              'pid': pid,
              'lou': 0,
              'authorid': 7,
              'content': '双栏单条回复正文',
              'postdate': '2026-12-17 12:00',
            }),
          },
          groupList: const {},
          medalList: const {},
          reputationList: const {},
          rows: 1,
          currentRows: 1,
          replyPageRows: 20,
          topic: const Topic(tid: 88, fid: 10, subject: '双栏原帖标题'),
          hotReplies: const [],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          topicRepositoryProvider.overrideWithValue(fakeRepo),
          topicSinglePageProvider.overrideWith2(harness.createNotifier),
        ],
      );
      addTearDown(container.dispose);

      const page2Key = (tid: 88, page: 2, authorid: null);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(
              88,
              10,
              initialPid: 8801,
              onlyPost: true,
              embedded: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fakeRepo.requestedPids, isEmpty);
      expect(
        find.textContaining('双栏单条回复正文', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('topic_only_post_enter_topic')),
      );
      // 切换过渡首帧应直接展示「正在定位回复...」，绝不闪现错误占位页
      await tester.pump();
      expect(find.text('正在定位回复...'), findsOneWidget);
      expect(find.text('未找到该回复所在的主题'), findsNothing);

      locateCompleter.complete((tid: 88, page: 2));
      await tester.pump();
      await tester.pump();

      expect(fakeRepo.requestedPids, [8801]);
      await harness.waitForRefreshStart(tester, page2Key);
      await harness.completeAndSettle(
        tester,
        page2Key,
        TopicSinglePageState(
          page: 2,
          maxPage: 3,
          maxFloor: 50,
          topic: const Topic(tid: 88, subject: '双栏原帖标题'),
          replyList: [
            Reply.fromJson({
              'tid': 88,
              'pid': 8801,
              'lou': 25,
              'content': '双栏原帖第2页目标楼层',
              'postdate': '12:00',
            }),
          ],
        ),
      );

      expect(
        find.textContaining('双栏原帖第2页目标楼层', findRichText: true),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('onlyPost 模式下编辑回复保存后自动重新加载最新内容', (tester) async {
      var fetchCount = 0;
      final fakeRepo = _LocateTopicRepository(
        (_) async => null,
        onGetTopicReplies: (pid) async {
          fetchCount++;
          return TopicDetailData(
            userList: {'7': User(uid: 7, username: '单楼作者')},
            replyList: {
              '0': Reply.fromJson({
                'tid': 88,
                'fid': 10,
                'pid': pid,
                'lou': 0,
                'authorid': 7,
                'content': fetchCount == 1 ? '编辑前单楼正文' : '编辑后最新正文',
                'postdate': '2026-12-17 12:00',
              }),
            },
            groupList: const {},
            medalList: const {},
            reputationList: const {},
            rows: 1,
            currentRows: 1,
            replyPageRows: 20,
            topic: const Topic(tid: 88, fid: 10, subject: '编辑刷新测试主题'),
            hotReplies: const [],
          );
        },
      );
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(fakeRepo)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: TopicDetailPage(88, 10, initialPid: 8801, onlyPost: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('编辑前单楼正文', findRichText: true),
        findsOneWidget,
      );

      container
          .read(topicReplyEditedTickProvider(88).notifier)
          .notifyPublished();
      await tester.pumpAndSettle();

      expect(fetchCount, 2);
      expect(
        find.textContaining('编辑后最新正文', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets(
      'Material style renders M3 Expressive Floating Toolbar while Apple keeps full-width LiquidGlass bar',
      (tester) async {
        final harness = _TopicRequestHarness();
        final page1 = (tid: 2, page: 1, authorid: null);
        final container = harness.createContainer();
        addTearDown(container.dispose);

        final baseTheme = ThemeBuilder.buildLightTheme(Colors.brown);
        Widget buildApp(AppDesignStyle style) => UncontrolledProviderScope(
          container: container,
          child: AppDesignStyleScope(
            style: style,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                baseTheme,
                isAppleStyle: style == AppDesignStyle.apple,
              ),
              home: const TopicDetailPage(2, 1, subject: '浮栏测试'),
            ),
          ),
        );

        await tester.pumpWidget(buildApp(AppDesignStyle.material));
        await harness.waitForRefreshStart(tester, page1);
        await harness.completeAndSettle(
          tester,
          page1,
          _cachedPageState(maxPage: 3, subject: '浮栏测试'),
        );

        final floatingBarFinder = find.byKey(
          const ValueKey('topic_material_floating_toolbar'),
        );
        expect(floatingBarFinder, findsOneWidget);
        expect(find.byType(BottomAppBar), findsNothing);
        final floatingMaterial = tester.widget<Material>(floatingBarFinder);
        expect(floatingMaterial.shape, isA<StadiumBorder>());
        expect(
          floatingMaterial.color,
          baseTheme.colorScheme.surfaceContainerHigh,
        );
        expect(
          tester.getSize(floatingBarFinder).height,
          greaterThanOrEqualTo(64),
        );
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).extendBody,
          isTrue,
        );
        // Material 悬浮底栏下 EasyRefresh Footer 需使用 M3ExpressiveLoadFooter 并开启悬浮底栏避让
        final materialRefresh = tester.widget<EasyRefresh>(
          find.byType(EasyRefresh),
        );
        expect(materialRefresh.footer, isA<M3ExpressiveLoadFooter>());
        final materialFooter = materialRefresh.footer as M3ExpressiveLoadFooter;
        expect(materialFooter.avoidFloatingBottomBar, isTrue);
        expect(materialFooter.safeArea, isFalse);
        // AppBar 放行 TabBarView 内层（depth == 1）垂直列表滚动通知以触发 scrolledUnder 变色
        final appBar = tester.widget<AppBar>(find.byType(AppBar));
        final nestedVertical = ScrollUpdateNotification(
          metrics: FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 500,
            pixels: 120,
            viewportDimension: 400,
            axisDirection: AxisDirection.down,
            devicePixelRatio: 1,
          ),
          context: tester.element(find.byType(AppBar)),
          depth: 1,
        );
        expect(appBar.notificationPredicate(nestedVertical), isTrue);

        // 切换到 Apple 风格：恢复全宽 LiquidGlassSurface 底栏且不启用 extendBody
        await tester.pumpWidget(buildApp(AppDesignStyle.apple));
        await tester.pumpAndSettle();

        expect(floatingBarFinder, findsNothing);
        expect(find.byType(LiquidGlassSurface), findsWidgets);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).extendBody,
          isFalse,
        );
        final appleRefresh = tester.widget<EasyRefresh>(
          find.byType(EasyRefresh),
        );
        expect(appleRefresh.footer, isA<CupertinoFooter>());
      },
    );

    testWidgets(
      'TopicPageSelectDialog drops slider divisions when maxVal > 20 and disables isDense in Material',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeBuilder.buildLightTheme(Colors.brown),
            home: const Scaffold(
              body: TopicPageSelectDialog(currentPage: 5, maxPage: 50),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.widget<Slider>(find.byType(Slider)).divisions, isNull);
        final input = tester.widget<TextField>(
          find.byKey(const ValueKey('page_jump_input')),
        );
        expect(input.decoration?.isDense, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeBuilder.buildLightTheme(Colors.brown),
            home: const Scaffold(
              body: TopicPageSelectDialog(currentPage: 2, maxPage: 10),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(find.byType(Slider)).divisions, 9);
      },
    );

    testWidgets(
      'ReplyDetailDialog uses surfaceContainerHighest StadiumBorder capsule and 48dp hit targets in Material',
      (tester) async {
        final theme = ThemeBuilder.buildLightTheme(Colors.brown);
        final repo = _LocateTopicRepository(
          (_) async => null,
          onGetTopicReplies: (_) async => TopicDetailData(
            replyList: {
              '0': Reply.fromJson({
                'tid': 2,
                'pid': 100,
                'lou': 1,
                'authorid': 7,
                'content': '测试回复内容',
                'postdate': '2026-07-20 12:00',
                'score': 3,
              }),
            },
            userList: {'7': User(uid: 7, username: '测试作者')},
            groupList: const {},
            medalList: const {},
            reputationList: const {},
            rows: 1,
            currentRows: 1,
            replyPageRows: 20,
            topic: const Topic(tid: 2, subject: '测试主题'),
            hotReplies: const [],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [topicRepositoryProvider.overrideWithValue(repo)],
            child: MaterialApp(
              theme: theme,
              home: const Scaffold(body: ReplyDetailDialog(pid: 100, tid: 2)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final likeFinder = find.byTooltip('赞');
        expect(likeFinder, findsOneWidget);
        expect(tester.getSize(likeFinder), const Size(48, 48));

        final capsule = tester.widget<Material>(
          find
              .ancestor(of: find.text('3'), matching: find.byType(Material))
              .first,
        );
        expect(capsule.color, theme.colorScheme.surfaceContainerHighest);
        expect(capsule.shape, const StadiumBorder());
      },
    );

    testWidgets(
      'Material onlyPost floating pill exposes Semantics button and title uses Tooltip',
      (tester) async {
        final repo = _LocateTopicRepository(
          (_) async => null,
          onGetTopicReplies: (_) async => TopicDetailData(
            topic: const Topic(tid: 2, subject: '这是一个非常长的帖子标题用于测试提示'),
            replyList: {
              '0': Reply.fromJson({
                'tid': 2,
                'pid': 100,
                'lou': 0,
                'authorid': 7,
                'content': '单楼正文',
                'postdate': '2026-07-20 12:00',
              }),
            },
            userList: {'7': User(uid: 7, username: '测试作者')},
            groupList: const {},
            medalList: const {},
            reputationList: const {},
            rows: 1,
            currentRows: 1,
            replyPageRows: 20,
            hotReplies: const [],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [topicRepositoryProvider.overrideWithValue(repo)],
            child: MaterialApp(
              theme: ThemeBuilder.buildLightTheme(Colors.brown),
              home: const TopicDetailPage(
                2,
                10,
                initialPid: 100,
                onlyPost: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == '这是一个非常长的帖子标题用于测试提示',
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                w.properties.button == true &&
                w.properties.label == '进入主题',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Material topic error status clears floating bottom bar in landscape viewport and retry is tappable',
      (tester) async {
        tester.view.physicalSize = const Size(640, 360);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
        final previousHeaderBuilder = EasyRefresh.defaultHeaderBuilder;
        EasyRefresh.defaultHeaderBuilder = () =>
            const M3ExpressiveRefreshHeader();
        addTearDown(() {
          EasyRefresh.defaultHeaderBuilder = previousHeaderBuilder;
          tester.view.reset();
        });

        var refreshCount = 0;
        final container = ProviderContainer(
          overrides: [
            topicSinglePageProvider.overrideWith2(
              (key) => _QueuedTopicSinglePageNotifier(key, () async {
                refreshCount++;
                throw Exception('网络请求失败');
              }),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: AppDesignStyleScope(
              style: AppDesignStyle.material,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: ThemeBuilder.applyDesignStyle(
                  ThemeBuilder.buildLightTheme(Colors.brown),
                  isAppleStyle: false,
                ),
                home: const TopicDetailPage(2, 10),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(refreshCount, 1);

        final retryFinder = find.text('重试');
        expect(retryFinder, findsOneWidget);
        final scrollable = tester.widget<CustomScrollView>(
          find.byType(CustomScrollView),
        );
        expect(scrollable, isNotNull);

        // 滚到底部后，重试按钮完整热区应露出在悬浮底栏胶囊上方且零重叠
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
        await tester.pumpAndSettle();

        final retryButtonFinder = find.ancestor(
          of: retryFinder,
          matching: find.byType(FilledButton),
        );
        final retryRect = tester.getRect(retryButtonFinder);
        final floatingToolbarRect = tester.getRect(
          find.byKey(const ValueKey('topic_material_floating_toolbar')),
        );
        expect(retryRect.overlaps(floatingToolbarRect), isFalse);
        expect(retryRect.bottom, lessThanOrEqualTo(floatingToolbarRect.top));

        await tester.tap(retryFinder);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(refreshCount, 2);
      },
    );

    testWidgets(
      'Material onlyPost error state avoids floating enter-topic pill in short viewport and retry does not open topic',
      (tester) async {
        tester.view.physicalSize = const Size(640, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var attempts = 0;
        final repo = _LocateTopicRepository(
          (_) async => null,
          onGetTopicReplies: (_) async {
            attempts++;
            throw Exception('加载单楼失败');
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [topicRepositoryProvider.overrideWithValue(repo)],
            child: AppDesignStyleScope(
              style: AppDesignStyle.material,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: ThemeBuilder.applyDesignStyle(
                  ThemeBuilder.buildLightTheme(Colors.brown),
                  isAppleStyle: false,
                ),
                home: const TopicDetailPage(
                  2,
                  10,
                  initialPid: 100,
                  onlyPost: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(attempts, 1);

        final retryFinder = find.text('重试');
        final enterTopicFinder = find.byKey(
          const ValueKey('topic_only_post_enter_topic'),
        );
        expect(retryFinder, findsOneWidget);
        expect(enterTopicFinder, findsOneWidget);

        final retryRect = tester.getRect(retryFinder);
        final enterTopicRect = tester.getRect(enterTopicFinder);
        expect(retryRect.overlaps(enterTopicRect), isFalse);
        expect(retryRect.bottom, lessThanOrEqualTo(enterTopicRect.top));

        await tester.tap(retryFinder);
        await tester.pumpAndSettle();
        expect(attempts, 2);
      },
    );
  });

  group('sliding window pagination and progressive target floor locating', () {
    test('updateMountedTopicPages keeps LRU window and protects active/transition pages', () {
      var pages = <int>{0};
      pages = updateMountedTopicPages(pages, pageIndex: 1, length: 10);
      pages = updateMountedTopicPages(pages, pageIndex: 2, length: 10);
      expect(pages.toList(), [0, 1, 2]);

      // 第 4 页加入后，淘汰最旧的 0
      pages = updateMountedTopicPages(pages, pageIndex: 3, length: 10);
      expect(pages.toList(), [1, 2, 3]);

      // 过渡中 prune=false 保留起始页与目标页，停稳后再裁剪
      pages = updateMountedTopicPages(
        pages,
        pageIndex: 8,
        length: 10,
        keepIndex: 3,
        prune: false,
      );
      expect(pages, containsAll([3, 8]));
      pages = updateMountedTopicPages(pages, pageIndex: 8, length: 10);
      expect(pages.length, maxMountedTopicPages);
      expect(pages.last, 8);
    });

    test('computeLocateApproachOffset advances toward unmounted target and stops at bounds', () {
      // 目标在下方且估算偏移偏小时，至少向前推进 0.85 * viewport
      final forward = computeLocateApproachOffset(
        targetIndex: 18,
        itemCount: 20,
        currentPixels: 2000,
        maxScrollExtent: 4000,
        viewportDimension: 800,
        minMountedIndex: 0,
        maxMountedIndex: 5,
      );
      expect(forward, greaterThanOrEqualTo(2000 + 800 * 0.85));

      // 目标在上方时向后推进
      final backward = computeLocateApproachOffset(
        targetIndex: 1,
        itemCount: 20,
        currentPixels: 3000,
        maxScrollExtent: 4000,
        viewportDimension: 800,
        minMountedIndex: 14,
        maxMountedIndex: 19,
      );
      expect(backward, lessThan(3000));

      // 已贴底且目标仍在下方时返回 null，避免死循环
      expect(
        computeLocateApproachOffset(
          targetIndex: 19,
          itemCount: 20,
          currentPixels: 4000,
          maxScrollExtent: 4000,
          viewportDimension: 800,
          minMountedIndex: 15,
          maxMountedIndex: 18,
        ),
        isNull,
      );

      // 无已挂载下标参考且比例估算恰好等于当前偏移时，仍主动迈出一步避免提前放弃
      final nudged = computeLocateApproachOffset(
        targetIndex: 10,
        itemCount: 21,
        currentPixels: 2000,
        maxScrollExtent: 4000,
        viewportDimension: 800,
      );
      expect(nudged, isNotNull);
      expect((nudged! - 2000).abs(), greaterThan(1.0));
    });

    testWidgets(
      'paging across 8 pages evicts earliest page provider cache and caps mounted TopicSinglePage',
      (tester) async {
        final harness = _TopicRequestHarness();
        final container = harness.createContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: TopicDetailPage(2, 10)),
          ),
        );

        for (var page = 1; page <= 8; page++) {
          final key = (tid: 2, page: page, authorid: null);
          await harness.waitForRefreshStart(tester, key);
          await harness.completeAndSettle(
            tester,
            key,
            _cachedPageState(
              maxPage: 10,
              maxFloor: 200,
              subject: '超长楼测试',
              pid: page * 100,
              lou: (page - 1) * 20,
              content: '第 $page 页正文',
            ),
          );
          if (page < 8) {
            await tester.tap(find.byTooltip('下一页'));
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        // 连续翻到第 8 页后，最早的第 1 页和第 2 页数据缓存已被 LRU 滑动窗口淘汰释放
        expect(
          container.read(
            topicSinglePageProvider((tid: 2, page: 1, authorid: null)).exists,
          ),
          isFalse,
        );
        expect(
          container.read(
            topicSinglePageProvider((tid: 2, page: 2, authorid: null)).exists,
          ),
          isFalse,
        );
        // 最近 6 页（第 3~8 页）仍保活在数据缓存中
        for (var page = 3; page <= 8; page++) {
          expect(
            container.read(
              topicSinglePageProvider((tid: 2, page: page, authorid: null))
                  .exists,
            ),
            isTrue,
            reason: 'page $page should remain retained',
          );
        }
        // TabBarView 活跃渲染树中的 TopicSinglePage 挂载数不超过窗口上限
        expect(
          find.byType(TopicSinglePage).evaluate().length,
          lessThanOrEqualTo(maxMountedTopicPages),
        );
      },
    );

    testWidgets(
      'locating far-down targetPid scrolls progressively without 100000px scrollCacheExtent',
      (tester) async {
        final harness = _TopicRequestHarness();
        final container = harness.createContainer();
        addTearDown(container.dispose);

        const key = (tid: 2, page: 1, authorid: null);
        // 构造 20 条较高内容楼层，目标位于第 19 楼（远超默认 cacheExtent）
        final replies = [
          for (var i = 0; i < 20; i++)
            Reply.fromJson({
              'tid': 2,
              'pid': 1000 + i,
              'lou': i,
              'content': '第 $i 楼目标测试正文${'<br/>填充行' * 12}',
              'postdate': '12:00',
            }),
        ];

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: TopicDetailPage(2, 10, initialPage: 1, initialPid: 1018),
            ),
          ),
        );
        await harness.waitForRefreshStart(tester, key);
        await harness.completeAndSettle(
          tester,
          key,
          TopicSinglePageState(
            maxPage: 1,
            maxFloor: 20,
            topic: const Topic(tid: 2, subject: '长页定位测试'),
            replyList: replies,
          ),
        );

        // 确认不再设置 100,000px 超大 scrollCacheExtent
        final listView = tester.widget<ListView>(find.byType(ListView).first);
        expect(listView.scrollCacheExtent, isNull);

        // 目标第 18 楼（pid=1018）已被渐进定位到可见区域
        expect(
          find.textContaining('第 18 楼目标测试正文', findRichText: true),
          findsOneWidget,
        );
      },
    );
  });
}

class _PickFolderRepository implements TopicRepository {
  final calls = <String>[];
  Object? folderError;

  @override
  Future<List<FavouriteFolder>> getFavouriteFolders() async {
    if (folderError case final error?) throw error;
    return const [
      FavouriteFolder(id: 22, name: '攻略'),
      FavouriteFolder(id: 11, name: '默认夹', isDefault: true),
    ];
  }

  @override
  Future<String?> addFavouriteTopic(int tid, int folderId, {int? pid}) async {
    calls.add('add $tid $folderId');
    return '操作成功';
  }

  @override
  Future<String?> deleteFavouriteTopic(
    int tid,
    int folderId, {
    int? pid,
  }) async {
    calls.add('del $tid $folderId');
    return '操作成功';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocateTopicRepository implements TopicRepository {
  _LocateTopicRepository(this._onLocate, {this.onGetTopicReplies});

  final Future<LocatedReplyTarget?> Function(int pid) _onLocate;
  final Future<TopicDetailData> Function(int? pid)? onGetTopicReplies;
  final List<int> requestedPids = [];

  @override
  Future<LocatedReplyTarget?> locateReplyPage(int pid) {
    requestedPids.add(pid);
    return _onLocate(pid);
  }

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) {
    final handler = onGetTopicReplies;
    if (handler != null) return handler(pid);
    throw UnimplementedError('getTopicReplies not stubbed');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QueuedTopicSinglePageNotifier extends TopicSinglePageNotifier {
  _QueuedTopicSinglePageNotifier(super.key, this._onRefresh);

  final Future<TopicSinglePageState> Function() _onRefresh;

  @override
  Future<TopicSinglePageState> refresh() async {
    return state = await _onRefresh();
  }
}
