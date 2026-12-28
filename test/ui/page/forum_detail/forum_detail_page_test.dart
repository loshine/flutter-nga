import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/forum_detail/forum_detail_page.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _ControllableForumDetailNotifier extends ForumDetailNotifier {
  _ControllableForumDetailNotifier(super.key, this._onRefresh, {this.gate});

  final ForumDetailState Function(ForumDetailKey key) _onRefresh;
  final Completer<void>? gate;

  @override
  ForumDetailState build() => ForumDetailState.initial();

  @override
  Future<ForumDetailState> refresh() async {
    if (gate != null) {
      await gate!.future;
    }
    state = _onRefresh(key);
    return state;
  }

  void setForumInfo(ForumInfo info) {
    state = state.copyWith(info: info);
  }
}

class _FakeFavouriteForumListNotifier extends FavouriteForumListNotifier {
  @override
  FavouriteForumListState build() => const FavouriteForumListState();
}

class _FakeReadTopicIdsNotifier extends ReadTopicIdsNotifier {
  @override
  Set<int> build() => const {};
}

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  @override
  BlocklistSettingsState build() => const BlocklistSettingsState();
}

class _FakeInterfaceSettingsNotifier extends InterfaceSettingsNotifier {
  @override
  InterfaceSettingsState build() => const InterfaceSettingsState();
}

class _FakeTopicSinglePageNotifier extends TopicSinglePageNotifier {
  _FakeTopicSinglePageNotifier(super.arg);

  @override
  Future<TopicSinglePageState> refresh() =>
      Completer<TopicSinglePageState>().future;
}

void main() {
  Future<ProviderContainer> pumpForumPage(
    WidgetTester tester, {
    required List<ChildForum> subForums,
    int? topForumId,
    int topicCount = 1,
    AppDesignStyle style = AppDesignStyle.material,
    Size? surfaceSize,
    void Function(Uri uri)? onOpenTopic,
    Completer<void>? loadGate,
  }) async {
    if (surfaceSize != null) {
      tester.view.physicalSize = surfaceSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    final generatedTopics = List.generate(
      topicCount,
      (index) => Topic(
        tid: index + 1,
        fid: -7955747,
        type: 0,
        subject: index == 0 ? '测试主题' : '测试主题 ${index + 1}',
        author: '测试作者',
        replies: 5 + index,
        lastPost: 1700000000 - index * 60,
      ),
    );

    final container = ProviderContainer(
      overrides: [
        forumDetailProvider.overrideWith2(
          (key) => _ControllableForumDetailNotifier(
            key,
            (k) => ForumDetailState(
              page: 1,
              maxPage: 1,
              list: generatedTopics,
              info: ForumInfo(
                fid: k.fid,
                topForumId: topForumId,
                subForums: subForums,
              ),
            ),
            gate: loadGate,
          ),
        ),
        favouriteForumListProvider.overrideWith(
          _FakeFavouriteForumListNotifier.new,
        ),
        topicSinglePageProvider.overrideWith2(_FakeTopicSinglePageNotifier.new),
        readTopicIdsProvider.overrideWith(_FakeReadTopicIdsNotifier.new),
        blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
        interfaceSettingsProvider.overrideWith(
          _FakeInterfaceSettingsNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);

    final resolvedTheme = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown),
      isAppleStyle: style == AppDesignStyle.apple,
    );
    const forumPage = ForumDetailPage(fid: -7955747, name: '晴风村', type: 0);
    final Widget app;
    if (onOpenTopic != null) {
      final router = GoRouter(
        initialLocation: Routes.FORUM_DETAIL,
        routes: [
          GoRoute(path: Routes.FORUM_DETAIL, builder: (_, _) => forumPage),
          GoRoute(
            path: Routes.TOPIC_DETAIL,
            builder: (_, state) {
              onOpenTopic(state.uri);
              return const Scaffold(body: Text('已打开版头帖'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      app = MaterialApp.router(theme: resolvedTheme, routerConfig: router);
    } else {
      app = MaterialApp(theme: resolvedTheme, home: forumPage);
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: ObjectKey(container),
        container: container,
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: app,
        ),
      ),
    );
    await settleFrames(tester, frames: loadGate == null ? 25 : 15);
    return container;
  }

  testWidgets('无子版块时隐藏「子版」Tab（Material 与 Apple 风格）', (tester) async {
    await pumpForumPage(tester, subForums: const []);
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);

    await pumpForumPage(
      tester,
      subForums: const [],
      style: AppDesignStyle.apple,
    );
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有子版块时显示「子版」Tab，子版消失时平滑回退到「最新」', (tester) async {
    final child = ChildForum(101, '测试子版块', 202, parentId: -7955747);
    final container = await pumpForumPage(tester, subForums: [child]);

    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsOneWidget);

    // 切换到「子版」Tab 可正常展示子版块条目
    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(find.text('测试子版块'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 子版块被清空后，隐藏「子版」Tab 且无 TabController 越界异常
    final notifier = container.read(
      forumDetailProvider((fid: -7955747, type: 0, recommend: false)).notifier,
    ) as _ControllableForumDetailNotifier;
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);

    expect(find.text('子版'), findsNothing);
    expect(find.text('测试主题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple 风格下有子版切换到无子版平滑回退，且「精华」Tab 在 2->3->2 切换中保持选中', (
    tester,
  ) async {
    final child = ChildForum(101, 'Apple子版', 202, parentId: -7955747);
    final container = await pumpForumPage(
      tester,
      subForums: [child],
      style: AppDesignStyle.apple,
    );

    expect(find.text('子版'), findsOneWidget);
    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(find.text('Apple子版'), findsOneWidget);

    final notifier = container.read(
      forumDetailProvider((fid: -7955747, type: 0, recommend: false)).notifier,
    ) as _ControllableForumDetailNotifier;

    // 3 -> 2：当前在「子版」时安全回退到「最新」
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);

    // 切到「精华」后动态经历 2 -> 3 -> 2，仍保持在「精华」无异常
    await tester.tap(find.text('精华'));
    await settleFrames(tester);
    notifier.setForumInfo(ForumInfo(fid: -7955747, subForums: [child]));
    await settleFrames(tester);
    expect(find.text('子版'), findsOneWidget);
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无版头或 topForumId <= 0 时不展示「查看版头」入口', (tester) async {
    for (final style in [AppDesignStyle.material, AppDesignStyle.apple]) {
      for (final invalidId in [null, 0, -1]) {
        await pumpForumPage(
          tester,
          subForums: const [],
          topForumId: invalidId,
          style: style,
          surfaceSize: const Size(390, 844),
        );
        expect(find.byTooltip('查看版头'), findsNothing);
        if (style == AppDesignStyle.material) {
          // Material 手机端无版头时直接显示收藏与搜索，不显示更多菜单
          expect(find.byTooltip('更多'), findsNothing);
          expect(find.byTooltip('收藏版块'), findsOneWidget);
          expect(find.byTooltip('搜索本版'), findsOneWidget);
        } else {
          // Apple 手机端发帖占 1 位，更多菜单内不含「查看版头」
          await tester.tap(find.byTooltip('更多'));
          await settleFrames(tester);
          expect(find.text('查看版头'), findsNothing);
          expect(find.text('搜索本版'), findsOneWidget);
          expect(find.text('收藏版块'), findsOneWidget);
          await tester.tap(find.text('取消'));
          await settleFrames(tester);
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('手机状态有版头时右上角限制最多 2 个图标，通过「更多」菜单打开版头帖', (tester) async {
    Uri? openedUri;
    await pumpForumPage(
      tester,
      subForums: const [],
      topForumId: 23905315,
      style: AppDesignStyle.material,
      surfaceSize: const Size(390, 844),
      onOpenTopic: (uri) => openedUri = uri,
    );
    // Material 手机端：搜索 + 更多（2 个图标）
    expect(find.byTooltip('搜索本版'), findsOneWidget);
    expect(find.byTooltip('更多'), findsOneWidget);
    expect(find.byTooltip('查看版头'), findsNothing);
    expect(find.byTooltip('收藏版块'), findsNothing);

    await tester.tap(find.byTooltip('更多'));
    await settleFrames(tester);
    expect(find.text('查看版头'), findsOneWidget);
    expect(find.text('收藏版块'), findsOneWidget);

    await tester.tap(find.text('查看版头'));
    await settleFrames(tester);
    expect(find.text('已打开版头帖'), findsOneWidget);
    expect(openedUri?.path, Routes.TOPIC_DETAIL);
    expect(openedUri?.queryParameters['tid'], '23905315');
    expect(openedUri?.queryParameters['fid'], '-7955747');

    openedUri = null;
    await pumpForumPage(
      tester,
      subForums: const [],
      topForumId: 23905315,
      style: AppDesignStyle.apple,
      surfaceSize: const Size(390, 844),
      onOpenTopic: (uri) => openedUri = uri,
    );
    // Apple 手机端：更多 + 发帖（2 个图标）
    expect(find.byTooltip('更多'), findsOneWidget);
    expect(find.byTooltip('发帖'), findsOneWidget);
    expect(find.byTooltip('搜索本版'), findsNothing);
    expect(find.byTooltip('查看版头'), findsNothing);

    await tester.tap(find.byTooltip('更多'));
    await settleFrames(tester);
    expect(find.text('搜索本版'), findsOneWidget);
    expect(find.text('查看版头'), findsOneWidget);
    expect(find.text('收藏版块'), findsOneWidget);

    await tester.tap(find.text('查看版头'));
    await settleFrames(tester);
    expect(find.text('已打开版头帖'), findsOneWidget);
    expect(openedUri?.queryParameters['tid'], '23905315');
    expect(openedUri?.queryParameters['fid'], '-7955747');
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板单栏与双栏大屏直接平铺「查看版头」图标，双栏点击在右侧面板打开', (tester) async {
    Uri? openedUri;
    // 宽度 700（平板单栏，非手机 compact）：平铺展示图标
    await pumpForumPage(
      tester,
      subForums: const [],
      topForumId: 23905315,
      style: AppDesignStyle.apple,
      surfaceSize: const Size(700, 900),
      onOpenTopic: (uri) => openedUri = uri,
    );
    expect(find.byTooltip('查看版头'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.pin), findsOneWidget);
    expect(find.byTooltip('更多'), findsNothing);

    await tester.tap(find.byTooltip('查看版头'));
    await settleFrames(tester);
    expect(openedUri?.queryParameters['tid'], '23905315');

    // 宽度 1200（大屏双栏）：点击直接在右侧面板打开
    await pumpForumPage(
      tester,
      subForums: const [],
      topForumId: 23905315,
      surfaceSize: const Size(1200, 800),
    );
    expect(find.byTooltip('查看版头'), findsOneWidget);
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
    expect(find.byType(TopicDetailPage), findsNothing);

    await tester.tap(find.byTooltip('查看版头'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(TopicDetailPage), findsOneWidget);
    final detail = tester.widget<TopicDetailPage>(find.byType(TopicDetailPage));
    expect(detail.embedded, isTrue);
    expect(detail.tid, 23905315);
    expect(detail.fid, -7955747);

    // 关闭右侧版头面板，清理未完成的刷新定时器并恢复空态
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(TopicDetailPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未加载数据时隐藏右上角 actions，数据返回后以淡入动画显现', (tester) async {
    for (final style in [AppDesignStyle.material, AppDesignStyle.apple]) {
      final gate = Completer<void>();
      await pumpForumPage(
        tester,
        subForums: const [],
        topForumId: 23905315,
        style: style,
        surfaceSize: const Size(390, 844),
        loadGate: gate,
      );

      final beforeOpacity = tester.widget<AnimatedOpacity>(
        find.byKey(const ValueKey('forum_actions_opacity')),
      );
      expect(beforeOpacity.opacity, 0.0);
      expect(find.byTooltip('搜索本版'), findsNothing);
      expect(find.byTooltip('收藏版块'), findsNothing);
      expect(find.byTooltip('查看版头'), findsNothing);
      expect(find.byTooltip('更多'), findsNothing);
      if (style == AppDesignStyle.apple) {
        expect(find.byTooltip('发帖'), findsNothing);
      }

      gate.complete();
      await settleFrames(tester);

      final afterOpacity = tester.widget<AnimatedOpacity>(
        find.byKey(const ValueKey('forum_actions_opacity')),
      );
      expect(afterOpacity.opacity, 1.0);
      expect(find.byTooltip('更多'), findsOneWidget);
      if (style == AppDesignStyle.material) {
        expect(find.byTooltip('搜索本版'), findsOneWidget);
      } else {
        expect(find.byTooltip('发帖'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Material 版块详情页 AppBar 放行 TabBarView 内层垂直滚动并忽略横向滑动', (
    tester,
  ) async {
    await pumpForumPage(
      tester,
      subForums: const [],
      style: AppDesignStyle.material,
    );

    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    final appBarElement = tester.element(find.byType(AppBar));
    final nestedVertical = ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 500,
        pixels: 120,
        viewportDimension: 400,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      ),
      context: appBarElement,
      depth: 1,
    );
    final horizontalSwipe = ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 500,
        pixels: 120,
        viewportDimension: 400,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 1,
      ),
      context: appBarElement,
      depth: 0,
    );

    expect(appBar.notificationPredicate(nestedVertical), isTrue);
    expect(appBar.notificationPredicate(horizontalSwipe), isFalse);
  });

  testWidgets('Material 版块详情使用左对齐 TabBar 避免动态子版跳动、最新帖避让 FAB 且宽屏子版使用圆角卡片', (
    tester,
  ) async {
    final child = ChildForum(101, '卡片子版', 202, parentId: -7955747);
    await pumpForumPage(
      tester,
      subForums: [child],
      style: AppDesignStyle.material,
      surfaceSize: const Size(900, 800),
    );

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.isScrollable, isTrue);
    expect(tabBar.tabAlignment, TabAlignment.start);

    final latestList = tester.widget<ListView>(find.byType(ListView).first);
    expect((latestList.padding as EdgeInsets).bottom, greaterThanOrEqualTo(88));

    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(find.text('卡片子版'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Divider),
      ),
      findsNothing,
    );
  });

  testWidgets('Material 版块详情切去顶部子版再切回已滚动的最新列表时同步恢复 AppBar 滚动态底色', (
    tester,
  ) async {
    final child = ChildForum(101, '子版一', 202, parentId: -7955747);
    await pumpForumPage(
      tester,
      subForums: [child],
      topicCount: 25,
      style: AppDesignStyle.material,
      surfaceSize: const Size(390, 844),
    );

    final colorScheme = Theme.of(tester.element(find.byType(AppBar)))
        .colorScheme;
    Color? appBarBg() => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;

    expect(appBarBg(), colorScheme.surface);

    // 滚动「最新」列表至 430dp，AppBar 变为滚动态 surfaceContainer
    await tester.drag(
      find.byKey(const ValueKey('forum_latest_tab')),
      const Offset(0, -430),
    );
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surfaceContainer);

    // 切到位于顶部的「子版」Tab，AppBar 回到未滚动底色 surface
    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surface);

    // 切回保持滚动位置的「最新」Tab，AppBar 立即恢复 surfaceContainer 无需二次滚动
    await tester.tap(find.text('最新'));
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surfaceContainer);
  });

  testWidgets('Material 版块详情从已滚动的最新切到顶部的精华（含 EasyRefresh）时 AppBar 恢复未滚动底色', (
    tester,
  ) async {
    final prevHeader = EasyRefresh.defaultHeaderBuilder;
    final prevFooter = EasyRefresh.defaultFooterBuilder;
    EasyRefresh.defaultHeaderBuilder = () => const M3ExpressiveRefreshHeader();
    EasyRefresh.defaultFooterBuilder = () => const M3ExpressiveLoadFooter();
    addTearDown(() {
      EasyRefresh.defaultHeaderBuilder = prevHeader;
      EasyRefresh.defaultFooterBuilder = prevFooter;
    });

    await pumpForumPage(
      tester,
      subForums: const [],
      topicCount: 25,
      style: AppDesignStyle.material,
      surfaceSize: const Size(390, 844),
    );

    final colorScheme = Theme.of(tester.element(find.byType(AppBar)))
        .colorScheme;
    Color? appBarBg() => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;

    expect(appBarBg(), colorScheme.surface);

    // 滚动「最新」列表至 430dp，AppBar 变为滚动态 surfaceContainer
    await tester.drag(
      find.byKey(const ValueKey('forum_latest_tab')),
      const Offset(0, -430),
    );
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surfaceContainer);

    // 首次切到位于顶部的「精华」Tab（含 EasyRefresh 自动刷新），AppBar 应恢复未滚动底色 surface
    await tester.tap(find.text('精华'));
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surface);

    // 切回已滚动的「最新」Tab，AppBar 恢复 surfaceContainer
    await tester.tap(find.text('最新'));
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surfaceContainer);

    // 再次切到已加载的「精华」Tab（仍在顶部），AppBar 仍应恢复 surface
    await tester.tap(find.text('精华'));
    await settleFrames(tester);
    expect(appBarBg(), colorScheme.surface);
  });

  testWidgets('Material 窄屏子版列表保持无背景通栏分割线样式', (tester) async {
    final child = ChildForum(101, '窄屏子版', 202, parentId: -7955747);
    await pumpForumPage(
      tester,
      subForums: [child],
      style: AppDesignStyle.material,
      surfaceSize: const Size(390, 844),
    );

    await tester.tap(find.text('子版'));
    await settleFrames(tester);

    expect(find.text('窄屏子版'), findsOneWidget);
    expect(find.byType(M3SegmentedCardItem), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
  });
}
