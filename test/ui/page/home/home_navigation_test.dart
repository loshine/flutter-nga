import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/my_app.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/forum/forum_category_list_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/message/conversation_list_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_list_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';
import 'package:flutter_nga/ui/page/forum_detail/forum_detail_page.dart';
import 'package:flutter_nga/ui/page/home/apple_workspace_shell.dart';
import 'package:flutter_nga/ui/page/home/home_page.dart';
import 'package:flutter_nga/ui/page/mine/mine_page.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/fake_check_in.dart';
import '../../../test_utils/preferences.dart';
import '../../../test_utils/widget_test_helpers.dart';

class _FakeMessageRepository implements MessageRepository {
  @override
  Future<NotificationInfo> getNotificationInfo() async => NotificationInfo(
    unreadReplyCount: 2,
    unreadSystemNotificationCount: 1,
    unreadMessageCount: 4,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  @override
  Future<void> init() async {}

  @override
  void loopSyncBlockList() {}
}

class _FakeInterfaceSettingsNotifier extends InterfaceSettingsNotifier {
  @override
  Future<void> init() async {}
}

class _FakeFavouriteForumListNotifier extends FavouriteForumListNotifier {
  _FakeFavouriteForumListNotifier([this._forums = const []]);

  final List<Forum> _forums;

  @override
  FavouriteForumListState build() =>
      FavouriteForumListState(forums: _forums, isInitialized: true);

  @override
  Future<void> refresh() async {}

  void setStateForTest(FavouriteForumListState next) {
    state = next;
  }
}

class _FakeFavouriteTopicListNotifier extends FavouriteTopicListNotifier {
  _FakeFavouriteTopicListNotifier(super.folderId, this._topics);

  final List<Topic> _topics;

  @override
  FavouriteTopicListState build() => FavouriteTopicListState(list: _topics);

  @override
  Future<FavouriteTopicListState> refresh() async => state;
}

class _RecordingForumDetailNotifier extends ForumDetailNotifier {
  _RecordingForumDetailNotifier(super.key, this.refreshedFids);

  final List<int> refreshedFids;

  @override
  Future<ForumDetailState> refresh() async {
    refreshedFids.add(key.fid);
    state = ForumDetailState(
      page: 1,
      maxPage: 1,
      list: [
        Topic(
          tid: key.fid.abs() + 100,
          fid: key.fid,
          subject: '版块 ${key.fid} 主题',
        ),
      ],
    );
    return state;
  }
}

class _FakeReadTopicIdsNotifier extends ReadTopicIdsNotifier {
  @override
  Set<int> build() => const {};
}

class _FakeForumCategoryListNotifier extends ForumCategoryListNotifier {
  @override
  ForumCategoryListState build() => const ForumCategoryListState(
    categories: [
      ForumCategory('other', '网事杂谈', [
        ForumGroup('网事杂谈', [Forum(-7, '大漩涡')]),
      ]),
    ],
  );

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeTopicHistoryListNotifier extends TopicHistoryListNotifier {
  @override
  TopicHistoryListState build() => TopicHistoryListState.initial();

  @override
  Future<TopicHistoryListState> refresh() async => state;
}

class _FakeConversationListNotifier extends ConversationListNotifier {
  @override
  ConversationListState build() => ConversationListState.initial();

  @override
  Future<ConversationListState> refresh() async => state;
}

Future<void> _pumpHome(
  WidgetTester tester, {
  required Size size,
  UserInfo? user,
  AppDesignStyle style = AppDesignStyle.material,
  TargetPlatform? platform,
  TextScaler? textScaler,
  double macTitlebarInset = 0,
  List<Forum> favouriteForums = const [],
  List<Topic> favouriteTopics = const [],
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        homeDrawerHeaderProvider.overrideWith(
          () => FixedHomeDrawerHeaderNotifier(user),
        ),
        messageRepositoryProvider.overrideWithValue(_FakeMessageRepository()),
        blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
        interfaceSettingsProvider.overrideWith(
          _FakeInterfaceSettingsNotifier.new,
        ),
        favouriteForumListProvider.overrideWith(
          () => _FakeFavouriteForumListNotifier(favouriteForums),
        ),
        favouriteTopicListProvider.overrideWith2(
          (folderId) =>
              _FakeFavouriteTopicListNotifier(folderId, favouriteTopics),
        ),
        favouriteFolderListProvider.overrideWith(
          FixedFavouriteFolderListNotifier.new,
        ),
        forumCategoryListProvider.overrideWith(
          _FakeForumCategoryListNotifier.new,
        ),
        ...overrides,
      ],
      child: AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: macTitlebarInset,
        child: MaterialApp(
          theme: ThemeBuilder.applyDesignStyle(
            ThemeBuilder.buildLightTheme(Colors.brown),
            isAppleStyle: style == AppDesignStyle.apple,
          ).copyWith(platform: platform),
          builder: textScaler == null
              ? null
              : (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                  child: child!,
                ),
          home: const HomePage(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'compact layout uses NavigationBar with aggregated unread badge',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(400, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
      );

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byTooltip('搜索'), findsOneWidget);

      final badge = tester.widget<Badge>(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(Badge),
        ),
      );
      expect(badge.isLabelVisible, isTrue);
      expect((badge.label as Text?)?.data, '7');
    },
  );

  testWidgets(
    'medium screen uses collapsed NavigationRail with bottom-right FAB',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(700, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
      );

      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.extended, isFalse);
      expect(rail.groupAlignment, 0.0);
      expect(rail.labelType, NavigationRailLabelType.all);
      expect(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.byTooltip('添加自定义版块'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(Scaffold),
          matching: find.byTooltip('添加自定义版块'),
        ),
        findsOneWidget,
      );
      final fabRect = tester.getRect(find.byTooltip('添加自定义版块'));
      expect(fabRect.right, greaterThan(500));
      expect(fabRect.bottom, greaterThan(600));
    },
  );

  testWidgets(
    'expanded screen uses permanent NavigationDrawer wrapping icon and label with bottom-right FAB',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(1000, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
      );

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationDrawer), findsOneWidget);
      final drawer = tester.widget<NavigationDrawer>(
        find.byType(NavigationDrawer),
      );
      expect(drawer.selectedIndex, 0);

      // 选中胶囊同时包裹图标和文字（4 个顶级导航项：版块、收藏、消息、我的）
      final indicatorFinder = find.descendant(
        of: find.byType(NavigationDrawer),
        matching: find.byType(NavigationIndicator),
      );
      expect(indicatorFinder, findsNWidgets(4));
      final indicatorRect = tester.getRect(indicatorFinder.first);
      final iconRect = tester.getRect(
        find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byIcon(Icons.forum),
        ),
      );
      final labelRect = tester.getRect(
        find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.text('版块'),
        ),
      );
      expect(indicatorRect.left, lessThanOrEqualTo(iconRect.left));
      expect(indicatorRect.right, greaterThanOrEqualTo(labelRect.right));

      expect(
        find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byTooltip('添加自定义版块'),
        ),
        findsNothing,
      );
      final fabFinder = find.descendant(
        of: find.byType(Scaffold),
        matching: find.byTooltip('添加自定义版块'),
      );
      expect(fabFinder, findsOneWidget);
      final fabRect = tester.getRect(fabFinder);
      expect(fabRect.right, greaterThan(800));
      expect(fabRect.bottom, greaterThan(600));

      // 展开抽屉的未读角标位于「消息」标签旁（不再叠在图标上）
      final drawerBadge = tester.widget<Badge>(
        find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.byType(Badge),
        ),
      );
      expect(drawerBadge.isLabelVisible, isTrue);
      expect((drawerBadge.label as Text?)?.data, '7');
      expect(
        find.descendant(
          of: find.byType(Badge),
          matching: find.byIcon(Icons.mail_outline),
        ),
        findsNothing,
      );

      // 「版块」Tab 带二级栏，AppBar 禁止进入 scrolledUnder 态避免夹心色差
      final forumAppBar = tester.widget<AppBar>(find.byType(AppBar));
      final verticalScroll = ScrollUpdateNotification(
        metrics: FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 500,
          pixels: 120,
          viewportDimension: 400,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1,
        ),
        context: tester.element(find.byType(AppBar)),
        depth: 0,
      );
      expect(forumAppBar.scrolledUnderElevation, 0);
      expect(forumAppBar.notificationPredicate(verticalScroll), isFalse);

      // 点击「我的」切换到第四个目标，选中胶囊随之切换，且「我的」Tab 恢复默认 scrolledUnder 行为
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationDrawer),
          matching: find.text('我的'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NavigationDrawer>(find.byType(NavigationDrawer))
            .selectedIndex,
        3,
      );
      final mineAppBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(mineAppBar.scrolledUnderElevation, isNull);
      expect(mineAppBar.notificationPredicate(verticalScroll), isTrue);
    },
  );

  test('NavigationBar, NavigationRail, and NavigationDrawer themes use consistent M3E colors', () {
    final theme = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown),
      isAppleStyle: false,
    );
    expect(
      theme.navigationBarTheme.backgroundColor,
      theme.colorScheme.surfaceContainer,
    );
    expect(
      theme.navigationRailTheme.backgroundColor,
      theme.colorScheme.surfaceContainer,
    );
    expect(
      theme.navigationDrawerTheme.backgroundColor,
      theme.colorScheme.surfaceContainer,
    );
    expect(theme.navigationDrawerTheme.tileHeight, 56);
    expect(
      theme.navigationDrawerTheme.indicatorColor,
      theme.colorScheme.secondaryContainer,
    );
    expect(theme.navigationDrawerTheme.indicatorShape, const StadiumBorder());
  });

  testWidgets(
    'Apple compact layout uses floating LiquidGlass tab bar and no FAB',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(400, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
      );

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(LiquidGlassSurface), findsWidgets);
      expect(find.byTooltip('添加自定义版块'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(AppTopBar), matching: find.text('版块')),
        findsOneWidget,
      );
      expect(find.text('FNGA'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LiquidGlassSurface).last,
          matching: find.text('版块'),
        ),
        findsOneWidget,
      );
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('消息'), findsOneWidget);
      expect(find.text('我的'), findsOneWidget);
    },
  );

  testWidgets(
    'Apple compact tab bar uses filled selected icons, lazy IndexedStack, and single-tap scroll-to-top',
    (tester) async {
      final manyForums = [for (var i = 1; i <= 30; i++) Forum(i, '测试版块 $i')];
      await _pumpHome(
        tester,
        size: const Size(390, 844),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        platform: TargetPlatform.iOS,
        favouriteForums: manyForums,
        overrides: [
          topicHistoryListProvider.overrideWith(
            _FakeTopicHistoryListNotifier.new,
          ),
          conversationListProvider.overrideWith(
            _FakeConversationListNotifier.new,
          ),
        ],
      );

      // 首页第 0 个 Tab 在 Apple 端为内联「版块」标题，且内容区使用 IndexedStack 而非垂直滑入动画
      expect(find.byType(IndexedStack), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppScaffold),
          matching: find.byType(SlideTransition),
        ),
        findsNothing,
      );
      expect(
        find.byIcon(CupertinoIcons.bubble_left_bubble_right_fill),
        findsOneWidget,
      );

      // 向下滚动版块网格后，单击已选中的「版块」Tab 立即回顶
      final scrollable = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first;
      await tester.drag(scrollable, const Offset(0, -400));
      await tester.pumpAndSettle();
      final scrolledState = tester.state<ScrollableState>(scrollable);
      expect(scrolledState.position.pixels, greaterThan(0));

      final tabBarForumLabel = find.descendant(
        of: find.byType(LiquidGlassSurface).last,
        matching: find.text('版块'),
      );
      await tester.tap(tabBarForumLabel);
      await tester.pumpAndSettle();
      expect(scrolledState.position.pixels, 0);

      // 再次向下滚动后切去「收藏」与「消息」，确认选中态均为实心符号且切回后保留原滚动位置
      await tester.drag(scrollable, const Offset(0, -250));
      await tester.pumpAndSettle();
      final savedOffset = scrolledState.position.pixels;
      expect(savedOffset, greaterThan(0));

      await tester.tap(
        find.descendant(
          of: find.byType(LiquidGlassSurface).last,
          matching: find.text('收藏'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(CupertinoIcons.bookmark_fill), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(LiquidGlassSurface).last,
          matching: find.text('消息'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(CupertinoIcons.chat_bubble_2_fill), findsOneWidget);

      await tester.tap(tabBarForumLabel);
      await tester.pumpAndSettle();
      expect(scrolledState.position.pixels, closeTo(savedOffset, 1.0));
    },
  );

  testWidgets(
    'Apple large layout uses AppleWorkspaceShell source list without FAB',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(1100, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        macTitlebarInset: 52,
      );

      expect(find.byType(NavigationDrawer), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('帖子收藏'), findsOneWidget);
      expect(find.text('浏览历史'), findsOneWidget);
      expect(find.text('短消息'), findsOneWidget);
      expect(find.text('提醒信息'), findsOneWidget);
      expect(find.text('搜索…'), findsOneWidget);
      expect(find.byTooltip('添加自定义版块'), findsOneWidget);
      expect(find.byTooltip('收起侧边栏'), findsOneWidget);

      // 点击添加自定义版块按钮可打开新版弹窗
      await tester.tap(find.byTooltip('添加自定义版块'));
      await tester.pumpAndSettle();
      expect(find.text('添加自定义版块'), findsOneWidget);
      expect(find.text('版块 ID (fid)'), findsOneWidget);
      expect(find.text('版块名称'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('收起侧边栏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('展开侧边栏'), findsOneWidget);

      await tester.tap(find.byTooltip('展开侧边栏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('收起侧边栏'), findsOneWidget);

      // ⌃⌘S 快捷键切换侧边栏收起与展开
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byTooltip('展开侧边栏'), findsOneWidget);
    },
  );

  testWidgets(
    'switching favourite forums in AppleWorkspaceShell creates distinct ForumDetailPage keys and auto-refreshes each forum',
    (tester) async {
      final refreshedFids = <int>[];
      const forumA = Forum(-7, '大漩涡');
      const forumB = Forum(334, '硬件区');

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeDrawerHeaderProvider.overrideWith(
              () => FixedHomeDrawerHeaderNotifier(
                const UserInfo(uid: 1, username: '测试'),
              ),
            ),
            messageRepositoryProvider.overrideWithValue(
              _FakeMessageRepository(),
            ),
            blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
            interfaceSettingsProvider.overrideWith(
              _FakeInterfaceSettingsNotifier.new,
            ),
            favouriteForumListProvider.overrideWith(
              () => _FakeFavouriteForumListNotifier(const [forumA, forumB]),
            ),
            forumCategoryListProvider.overrideWith(
              _FakeForumCategoryListNotifier.new,
            ),
            forumDetailProvider.overrideWith2(
              (key) => _RecordingForumDetailNotifier(key, refreshedFids),
            ),
            readTopicIdsProvider.overrideWith(_FakeReadTopicIdsNotifier.new),
          ],
          child: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 52,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: true,
                isMacDesktop: true,
              ),
              home: const HomePage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(refreshedFids, contains(-7));
      expect(find.text('版块 -7 主题'), findsOneWidget);
      final firstKey = tester
          .widget<ForumDetailPage>(find.byType(ForumDetailPage))
          .key;

      await tester.tap(find.text('硬件区'));
      await tester.pumpAndSettle();

      final secondKey = tester
          .widget<ForumDetailPage>(find.byType(ForumDetailPage))
          .key;
      expect(secondKey, isNot(equals(firstKey)));
      expect(refreshedFids, contains(334));
      expect(find.text('版块 334 主题'), findsOneWidget);
      expect(find.text('暂无帖子'), findsNothing);

      // 让 EasyRefresh 完成态的默认 1s 计时器走完，避免 teardown 残留 pending timer
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'iPhone landscape keeps Apple 4-tab layout instead of switching to AppleWorkspaceShell',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await _pumpHome(
        tester,
        size: const Size(932, 430),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
      );

      expect(find.byType(AppleWorkspaceShell), findsNothing);
      expect(find.byType(NavigationDrawer), findsNothing);
      expect(find.byType(LiquidGlassSurface), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(LiquidGlassSurface).last,
          matching: find.text('版块'),
        ),
        findsOneWidget,
      );
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('消息'), findsOneWidget);
      expect(find.text('我的'), findsOneWidget);
    },
  );

  testWidgets(
    'AppleWorkspaceShell respects left safe area padding in sidebar',
    (tester) async {
      tester.view.padding = const FakeViewPadding(left: 44);
      await _pumpHome(
        tester,
        size: const Size(1100, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
      );

      expect(find.byType(AppleWorkspaceShell), findsOneWidget);
      final favTopicsRect = tester.getRect(find.text('帖子收藏'));
      expect(favTopicsRect.left, greaterThanOrEqualTo(44));
    },
  );

  testWidgets(
    'dispatchNativeMenuNavigate deduplicates imperative pushes, delegates workspace items, and ignores while modal is open',
    (tester) async {
      final observer = TopRouteObserver();
      final workspaceMenu = WorkspaceMenuController();
      late BuildContext homeContext;

      final router = GoRouter(
        initialLocation: Routes.HOME,
        observers: [observer],
        routes: [
          GoRoute(
            path: Routes.HOME,
            builder: (context, _) {
              homeContext = context;
              return const Scaffold(body: Text('HOME_PAGE'));
            },
          ),
          GoRoute(
            path: Routes.SEARCH,
            builder: (_, _) => const Scaffold(body: Text('SEARCH_PAGE')),
          ),
          GoRoute(
            path: Routes.SETTINGS,
            builder: (_, _) => const Scaffold(body: Text('SETTINGS_PAGE')),
          ),
          GoRoute(
            path: Routes.TOPIC_PUBLISH,
            builder: (_, _) => const Scaffold(body: Text('PUBLISH_PAGE')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      // 1. 连续触发两次 /search 不会重复压栈，pop 一次即回到首页
      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SEARCH,
      );
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_PAGE'), findsOneWidget);

      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SEARCH,
      );
      await tester.pumpAndSettle();

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME_PAGE'), findsOneWidget);
      expect(router.canPop(), isFalse);

      // 2. 工作区活跃时，⌘1~⌘4 与 ⌘, 交由工作区处理而不压栈；在二级页触发时先回首页
      final handledPaths = <String>[];
      bool handler(String path) {
        handledPaths.add(path);
        return true;
      }

      workspaceMenu.register(handler);
      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.FAVOURITE_TOPICS,
      );
      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.TOPIC_HISTORY,
      );
      await tester.pumpAndSettle();
      expect(handledPaths, [Routes.FAVOURITE_TOPICS, Routes.TOPIC_HISTORY]);
      expect(router.canPop(), isFalse);

      // 从 /search 触发工作区目标会先 pop 回 /home
      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SEARCH,
      );
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_PAGE'), findsOneWidget);

      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SETTINGS,
      );
      await tester.pumpAndSettle();
      expect(find.text('HOME_PAGE'), findsOneWidget);
      expect(handledPaths.last, Routes.SETTINGS);

      // 3. 模态弹窗打开时忽略菜单快捷键
      showDialog<void>(
        context: homeContext,
        builder: (_) => const AlertDialog(content: Text('MODAL_OPEN')),
      );
      await tester.pumpAndSettle();
      expect(find.text('MODAL_OPEN'), findsOneWidget);

      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SEARCH,
      );
      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.SETTINGS,
      );
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_PAGE'), findsNothing);
      expect(handledPaths.length, 3);

      // 4. 在设置 Sheet 上再压入子路由后触发 ⌘1/⌘,，退回露出设置 Sheet 后停止分发
      router.push(Routes.SEARCH);
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_PAGE'), findsOneWidget);

      dispatchNativeMenuNavigate(
        router: router,
        routeObserver: observer,
        workspaceMenu: workspaceMenu,
        path: Routes.FAVOURITE_TOPICS,
      );
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_PAGE'), findsNothing);
      expect(find.text('MODAL_OPEN'), findsOneWidget);
      expect(handledPaths.length, 3);

      Navigator.of(homeContext).pop();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'AppleWorkspaceShell resets selected favourite forum on account switch and selects new account favourite once loaded',
    (tester) async {
      final refreshedFids = <int>[];
      const forumA = Forum(-7, '大漩涡');
      const forumB = Forum(334, '硬件区');
      late _FakeFavouriteForumListNotifier favNotifier;

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeDrawerHeaderProvider.overrideWith(
              () => FixedHomeDrawerHeaderNotifier(
                const UserInfo(uid: 1, username: '账号A'),
              ),
            ),
            messageRepositoryProvider.overrideWithValue(
              _FakeMessageRepository(),
            ),
            blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
            interfaceSettingsProvider.overrideWith(
              _FakeInterfaceSettingsNotifier.new,
            ),
            favouriteForumListProvider.overrideWith(() {
              favNotifier = _FakeFavouriteForumListNotifier(const [forumA]);
              return favNotifier;
            }),
            forumCategoryListProvider.overrideWith(
              _FakeForumCategoryListNotifier.new,
            ),
            forumDetailProvider.overrideWith2(
              (key) => _RecordingForumDetailNotifier(key, refreshedFids),
            ),
            readTopicIdsProvider.overrideWith(_FakeReadTopicIdsNotifier.new),
          ],
          child: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 52,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: true,
                isMacDesktop: true,
              ),
              home: const HomePage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('版块 -7 主题'), findsOneWidget);

      // 模拟切换账号：会话版本递增且收藏列表被清空重置为未初始化态
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomePage)),
      );
      container.read(accountSessionVersionProvider.notifier).bump();
      favNotifier.setStateForTest(const FavouriteForumListState());
      await tester.pumpAndSettle();

      // 旧账号收藏版块不再滞留
      expect(find.text('版块 -7 主题'), findsNothing);
      expect(find.byType(ForumDetailPage), findsNothing);

      // 新账号收藏加载完成后自动选中其首个收藏版块
      favNotifier.setStateForTest(
        const FavouriteForumListState(forums: [forumB], isInitialized: true),
      );
      await tester.pumpAndSettle();

      expect(find.text('版块 334 主题'), findsOneWidget);
      expect(refreshedFids, contains(334));

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'switching from Mine tab back to Forum tab resets AppBar scrolledUnder background on mobile and desktop',
    (tester) async {
      for (final size in const [Size(400, 420), Size(1000, 420)]) {
        await _pumpHome(
          tester,
          size: size,
          user: const UserInfo(uid: 1, username: '测试用户'),
        );

        final isDesktop = size.width >= 840;
        final navFinder = isDesktop
            ? find.byType(NavigationDrawer)
            : find.byType(NavigationBar);

        // 切到「我的」Tab（允许 AppBar 触发 scrolledUnder 变色）
        await tester.tap(
          find.descendant(of: navFinder, matching: find.text('我的')),
        );
        await tester.pumpAndSettle();

        final colorScheme = Theme.of(tester.element(find.byType(AppBar)))
            .colorScheme;
        Color? appBarRenderedColor() {
          final appBarMaterial = tester.widget<Material>(
            find
                .descendant(
                  of: find.byType(AppBar),
                  matching: find.byType(Material),
                )
                .first,
          );
          return appBarMaterial.color;
        }

        // 在「我的」Tab 下滑触发 AppBar 进入 scrolledUnder（surfaceContainer）
        final mineScrollable = find.descendant(
          of: find.byType(MinePage),
          matching: find.byType(Scrollable),
        );
        await tester.drag(mineScrollable.first, const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(appBarRenderedColor(), colorScheme.surfaceContainer);

        // 切回「版块」Tab 后 AppBar 滚动态应立即重置回 surface，不残留 surfaceContainer
        await tester.tap(
          find.descendant(of: navFinder, matching: find.text('版块')),
        );
        await tester.pumpAndSettle();
        expect(appBarRenderedColor(), colorScheme.surface);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
  );

  testWidgets(
    'switching from scrolled Favourite tab to un-scrolled Mine tab does not stick AppBar in scrolledUnder state',
    (tester) async {
      final manyTopics = List.generate(
        25,
        (i) => Topic(
          tid: 1000 + i,
          fid: -7,
          subject: '收藏主题 $i',
          author: '作者',
          replies: i,
        ),
      );
      await _pumpHome(
        tester,
        size: const Size(400, 720),
        user: const UserInfo(uid: 1, username: '测试用户'),
        favouriteTopics: manyTopics,
      );

      final navFinder = find.byType(NavigationBar);
      final colorScheme = Theme.of(tester.element(find.byType(AppBar)))
          .colorScheme;
      Color? appBarRenderedColor() => tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(AppBar),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color;

      // 切到「收藏」Tab（IndexedStack 内 depth == 0 的 ListView）并向下滚动
      await tester.tap(
        find.descendant(of: navFinder, matching: find.text('收藏')),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(appBarRenderedColor(), colorScheme.surface);

      // 切到未滚动的「我的」Tab，退场中的「收藏」列表不应把「我的」顶栏染成 scrolledUnder
      await tester.tap(
        find.descendant(of: navFinder, matching: find.text('我的')),
      );
      await tester.pumpAndSettle();
      expect(appBarRenderedColor(), colorScheme.surface);
    },
  );

  testWidgets('自动签到在启动、切换账号和回到前台时触发', (tester) async {
    setUpTestPreferences(current: {PrefsKeys.autoCheckInEnabled: true});
    final users = FakeLoginUserRepository(fakeLoginUser('1'));
    final checkIns = FakeCheckInRepository()..alreadyCheckedIn = true;
    var now = DateTime.utc(2026, 12, 26, 4);
    await _pumpHome(
      tester,
      size: const Size(400, 800),
      user: const UserInfo(uid: 1, username: '测试用户'),
      overrides: checkInOverrides(
        users: users,
        checkIns: checkIns,
        now: () => now,
      ),
    );
    expect(checkIns.requestedUids, ['1']);

    users.user = fakeLoginUser('2');
    ProviderScope.containerOf(tester.element(find.byType(HomePage)))
        .read(accountSessionVersionProvider.notifier)
        .bump();
    await tester.pumpAndSettle();
    expect(checkIns.requestedUids, ['1', '2']);

    Future<void> resume() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    await resume();
    expect(checkIns.requestedUids, ['1', '2']);

    now = now.add(const Duration(days: 1));
    await resume();
    expect(checkIns.requestedUids, ['1', '2', '2']);
  });

  testWidgets('三栏工作区侧边栏上方显示账号与签到按钮且不被窗口底边裁切', (tester) async {
    final checkIns = FakeCheckInRepository()..alreadyCheckedIn = true;
    await _pumpHome(
      tester,
      size: const Size(1280, 800),
      user: const UserInfo(uid: 1, username: '测试用户'),
      style: AppDesignStyle.apple,
      overrides: checkInOverrides(
        users: FakeLoginUserRepository(fakeLoginUser('1')),
        checkIns: checkIns,
      ),
    );

    final button = find.byTooltip('签到');
    expect(button, findsOneWidget);
    expect(tester.getCenter(button).dy, lessThan(220));
    expect(
      tester.getCenter(button).dx,
      lessThan(tester.getCenter(find.byTooltip('偏好设置 (⌘,)')).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'P2-2: AppleWorkspaceShell auto-collapses sidebar below 920pt and hides duplicate search button when expanded',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(1100, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        platform: TargetPlatform.macOS,
      );

      // 宽屏展开侧边栏时隐藏全部版块顶栏重复的「高级搜索」
      expect(find.byTooltip('收起侧边栏'), findsOneWidget);
      expect(find.byTooltip('高级搜索'), findsNothing);

      // 缩小窗口到 860pt（< 920pt）时自动收起侧边栏，并恢复「高级搜索」与「展开侧边栏」
      tester.view.physicalSize = const Size(860, 760);
      await tester.pumpAndSettle();
      expect(find.byTooltip('展开侧边栏'), findsOneWidget);
      expect(find.byTooltip('高级搜索'), findsOneWidget);

      // 窄窗口下用户手动展开侧边栏后保持展开状态
      await tester.tap(find.byTooltip('展开侧边栏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('收起侧边栏'), findsOneWidget);
      expect(find.byTooltip('高级搜索'), findsNothing);
    },
  );

  testWidgets(
    'AppleWorkspaceShell distinguishes iPadOS touch density from macOS desktop density',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(1100, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        platform: TargetPlatform.iOS,
      );

      final ipadRow = find.ancestor(
        of: find.text('帖子收藏'),
        matching: find.byType(InkWell),
      );
      final ipadSearch = find.byTooltip('搜索主题、版块、用户');
      final ipadRowText = tester.widget<Text>(find.text('帖子收藏'));
      expect(tester.getSize(ipadRow.first).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(ipadSearch).height, greaterThanOrEqualTo(44));
      expect(ipadRowText.style?.fontSize, greaterThanOrEqualTo(15));

      await _pumpHome(
        tester,
        size: const Size(1100, 800),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        platform: TargetPlatform.macOS,
      );

      final macSearch = find.byTooltip('搜索主题、版块、用户');
      final macRowText = tester.widget<Text>(find.text('帖子收藏'));
      expect(tester.getSize(macSearch).height, lessThan(36));
      expect(macRowText.style?.fontSize, 13);
    },
  );

  testWidgets(
    'Apple floating tab bar clamps AX5 Dynamic Type scaling and prevents overflow',
    (tester) async {
      await _pumpHome(
        tester,
        size: const Size(375, 812),
        user: const UserInfo(uid: 1, username: '测试用户'),
        style: AppDesignStyle.apple,
        platform: TargetPlatform.iOS,
        textScaler: const TextScaler.linear(3.0),
      );

      expect(tester.takeException(), isNull);
      final tabLabelFinder = find.descendant(
        of: find.byType(LiquidGlassSurface),
        matching: find.text('收藏'),
      );
      expect(tabLabelFinder, findsOneWidget);
      final tabLabel = tester.widget<Text>(tabLabelFinder);
      expect(tabLabel.maxLines, 1);
      expect(tabLabel.overflow, TextOverflow.ellipsis);
      final tabContext = tester.element(tabLabelFinder);
      expect(
        MediaQuery.textScalerOf(tabContext).scale(11),
        lessThanOrEqualTo(15),
      );
    },
  );

  testWidgets(
    'MacMenuCommandController prioritizes topic detail over list pane, syncs enabled state, and ignores commands under modal',
    (tester) async {
      final syncedStates = <AppleMenuState>[];
      final events = <String>[];
      final menuCommands = MacMenuCommandController(
        onStateChanged: syncedStates.add,
      );
      final listToken = Object();
      final topicToken = Object();
      var collapsed = false;

      menuCommands.setSidebar(
        MacSidebarMenuSlot(
          collapsed: collapsed,
          onToggle: () {
            collapsed = !collapsed;
            events.add('toggle_sidebar');
          },
        ),
      );
      menuCommands.setListPane(
        listToken,
        MacListPaneMenuSlot(
          onRefresh: () => events.add('list_refresh'),
          onNewPost: () => events.add('forum_new_post'),
          newPostLabel: '新建主题',
        ),
      );
      expect(menuCommands.currentState.canNewPost, isTrue);
      expect(menuCommands.currentState.newPostLabel, '新建主题');
      expect(menuCommands.currentState.canPrevPage, isFalse);
      expect(menuCommands.dispatch(AppleMenuCommand.newPost), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.refresh), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.prevPage), isFalse);

      menuCommands.setTopicDetail(
        topicToken,
        MacTopicDetailMenuSlot(
          onReply: () => events.add('topic_reply'),
          onClose: () => events.add('topic_close'),
          onRefresh: () => events.add('topic_refresh'),
          onPrevPage: () => events.add('topic_prev'),
          onNextPage: () => events.add('topic_next'),
          onJumpPage: () => events.add('topic_jump'),
        ),
      );
      expect(menuCommands.currentState.newPostLabel, '回复主题');
      expect(menuCommands.currentState.canCloseDetail, isTrue);
      expect(menuCommands.currentState.canPrevPage, isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.newPost), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.refresh), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.prevPage), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.nextPage), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.jumpPage), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.closeDetail), isTrue);
      expect(menuCommands.dispatch(AppleMenuCommand.toggleSidebar), isTrue);

      expect(events, [
        'forum_new_post',
        'list_refresh',
        'topic_reply',
        'topic_refresh',
        'topic_prev',
        'topic_next',
        'topic_jump',
        'topic_close',
        'toggle_sidebar',
      ]);

      // 关闭详情栏后回落到列表栏上下文，翻页项置灰
      menuCommands.clearTopicDetail(topicToken);
      expect(menuCommands.currentState.newPostLabel, '新建主题');
      expect(menuCommands.currentState.canPrevPage, isFalse);
      expect(syncedStates, isNotEmpty);

      // 模态弹窗打开时 dispatchNativeMenuCommand 忽略命令
      final observer = TopRouteObserver();
      late BuildContext homeContext;
      final router = GoRouter(
        initialLocation: Routes.HOME,
        observers: [observer],
        routes: [
          GoRoute(
            path: Routes.HOME,
            builder: (context, _) {
              homeContext = context;
              return const Scaffold(body: Text('HOME'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      showDialog<void>(
        context: homeContext,
        builder: (_) => const AlertDialog(content: Text('MODAL')),
      );
      await tester.pumpAndSettle();
      expect(
        dispatchNativeMenuCommand(
          router: router,
          routeObserver: observer,
          menuCommands: menuCommands,
          commandId: AppleMenuCommand.refresh,
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'macOS Settings modal clears 52pt traffic light titlebar on short windows',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await _pumpHome(
          tester,
          size: const Size(1024, 620),
          user: const UserInfo(uid: 1, username: '测试用户'),
          style: AppDesignStyle.apple,
          macTitlebarInset: 52,
        );

        await tester.tap(find.byTooltip('偏好设置 (⌘,)'));
        await tester.pumpAndSettle();

        final dialog = tester.widget<Dialog>(find.byType(Dialog));
        expect(dialog.insetPadding?.top, greaterThanOrEqualTo(56));
        final settingsRect = tester.getRect(find.byType(SettingsPage));
        expect(settingsRect.top, greaterThanOrEqualTo(56));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test('MacMenuCommandController ignores slots from inactive background routes so Cmd+W pops top secondary route first', () {
    var homeRouteActive = true;
    var secondaryRouteActive = false;
    final events = <String>[];
    final menuCommands = MacMenuCommandController(onStateChanged: (_) {});

    final homeListToken = Object();
    final homeTopicToken = Object();
    final secondaryTopicToken = Object();

    menuCommands.setSidebar(
      MacSidebarMenuSlot(
        collapsed: false,
        onToggle: () => events.add('home_sidebar'),
        isActive: () => homeRouteActive,
      ),
    );
    menuCommands.setListPane(
      homeListToken,
      MacListPaneMenuSlot(
        onNewPost: () => events.add('home_new_post'),
        onRefresh: () => events.add('home_list_refresh'),
        isActive: () => homeRouteActive,
      ),
    );
    menuCommands.setTopicDetail(
      homeTopicToken,
      MacTopicDetailMenuSlot(
        onReply: () => events.add('home_topic_reply'),
        onClose: () => events.add('home_topic_close'),
        onRefresh: () => events.add('home_topic_refresh'),
        onPrevPage: () => events.add('home_topic_prev'),
        isActive: () => homeRouteActive,
      ),
    );

    expect(menuCommands.currentState.newPostLabel, '回复主题');
    expect(menuCommands.currentState.canToggleSidebar, isTrue);

    // 压入二级路由（如搜索结果页）：底层主页槽位失活，⌘W 优先 pop 当前二级页
    homeRouteActive = false;
    secondaryRouteActive = true;
    menuCommands.setRouteCloseFallback(
      canPop: true,
      onClose: () => events.add('pop_secondary_route'),
    );
    expect(menuCommands.currentState.canNewPost, isFalse);
    expect(menuCommands.currentState.canToggleSidebar, isFalse);
    expect(menuCommands.currentState.canPrevPage, isFalse);
    expect(menuCommands.currentState.canCloseDetail, isTrue);
    expect(menuCommands.dispatch(AppleMenuCommand.closeDetail), isTrue);
    expect(events, ['pop_secondary_route']);

    // 二级路由自身打开了右侧详情栏时，先关闭二级页详情栏，再 pop 二级页
    menuCommands.setTopicDetail(
      secondaryTopicToken,
      MacTopicDetailMenuSlot(
        onReply: () => events.add('secondary_topic_reply'),
        onClose: () => events.add('secondary_topic_close'),
        isActive: () => secondaryRouteActive,
      ),
    );
    expect(menuCommands.currentState.newPostLabel, '回复主题');
    expect(menuCommands.dispatch(AppleMenuCommand.closeDetail), isTrue);
    expect(events.last, 'secondary_topic_close');

    // 回到主页后底层槽位恢复活跃
    menuCommands.clearTopicDetail(secondaryTopicToken);
    secondaryRouteActive = false;
    homeRouteActive = true;
    menuCommands.setRouteCloseFallback(canPop: false);
    expect(menuCommands.currentState.newPostLabel, '回复主题');
    expect(menuCommands.currentState.canToggleSidebar, isTrue);
    expect(menuCommands.dispatch(AppleMenuCommand.closeDetail), isTrue);
    expect(events.last, 'home_topic_close');
  });
}
