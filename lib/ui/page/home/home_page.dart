import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/message/conversation_list_provider.dart';
import 'package:flutter_nga/providers/notification/background_notification_provider.dart';
import 'package:flutter_nga/providers/notification/notification_list_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_list_provider.dart';
import 'package:flutter_nga/providers/user/check_in_provider.dart';
import 'package:flutter_nga/ui/page/bookmark/reply_bookmark_list_page.dart';
import 'package:flutter_nga/ui/page/forum_group/forum_group_tabs.dart';
import 'package:flutter_nga/ui/page/home/apple_workspace_shell.dart';
import 'package:flutter_nga/ui/page/home/inbox_hub_page.dart';
import 'package:flutter_nga/ui/page/home/library_hub_page.dart';
import 'package:flutter_nga/ui/page/mine/mine_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/check_in_button.dart';
import 'package:flutter_nga/ui/widget/custom_forum_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/scroll_to_top.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/route.dart';

class HomePage extends HookConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    usePostFrameEffect(() {
      ref.read(blocklistSettingsProvider.notifier).init();
      ref.read(blocklistSettingsProvider.notifier).loopSyncBlockList();
      ref.read(interfaceSettingsProvider.notifier).init();
      ref.read(backgroundNotificationProvider.notifier).sync();
      // 首页启动时预刷新用户信息与未读计数，确保在社区页即可看到「我的」角标
      Future.microtask(() async {
        try {
          await ref.read(homeDrawerHeaderProvider.notifier).refresh();
        } catch (_) {
          // 离线或未初始化时忽略，进入「我的」页仍会再次尝试
        }
        if (!context.mounted) return;
        if (ref.read(homeDrawerHeaderProvider) != null) {
          ref.read(unreadCountProvider.notifier).refresh();
        }
      });
    });
    // 启动和切换账号时，等读到当前账号后再自动签到
    ref.listen(checkInProvider.select((state) => state.user?.uid), (_, uid) {
      if (uid != null) runAutoCheckIn(ref);
    });
    useOnAppLifecycleStateChange((_, current) {
      if (current != AppLifecycleState.resumed) return;
      runAutoCheckIn(ref);
      ref.read(unreadCountProvider.notifier).refresh();
    });
    return const _HomePageContent();
  }
}

class _HomePageContent extends HookConsumerWidget {
  const _HomePageContent();

  List<NavigationDestination> _buildDestinations(
    BuildContext context,
    int unreadTotal,
  ) {
    Widget withBadge(Widget icon) {
      return Badge.count(
        count: unreadTotal,
        isLabelVisible: unreadTotal > 0,
        child: icon,
      );
    }

    return [
      NavigationDestination(
        icon: Icon(AppIcons.forum(context)),
        selectedIcon: Icon(AppIcons.forum(context, filled: true)),
        label: '版块',
      ),
      NavigationDestination(
        icon: Icon(AppIcons.bookmark(context)),
        selectedIcon: Icon(AppIcons.bookmark(context, filled: true)),
        label: '收藏',
      ),
      NavigationDestination(
        icon: withBadge(Icon(AppIcons.mail(context))),
        selectedIcon: withBadge(Icon(AppIcons.mail(context, filled: true))),
        label: '消息',
      ),
      NavigationDestination(
        icon: Icon(AppIcons.person(context)),
        selectedIcon: Icon(AppIcons.person(context, filled: true)),
        label: '我的',
      ),
    ];
  }

  List<Widget> _buildPageList(
    ScrollToTopSignal communityScrollToTop, {
    required bool embedHubSegmentInTopBar,
  }) {
    return [
      ForumGroupTabsPage(scrollToTop: communityScrollToTop),
      LibraryHubPage(showSegmentedBar: !embedHubSegmentInTopBar),
      InboxHubPage(showSegmentedBar: !embedHubSegmentInTopBar),
      const MinePage(),
    ];
  }

  String _getTitleText(int index, {required bool isApple}) {
    final titles = [isApple ? '版块' : 'FNGA', '收藏', '消息', '我的'];
    return titles.elementAtOrNull(index) ?? '';
  }

  List<Widget> _getActionsByPage(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) {
    switch (index) {
      case 0:
        return [
          IconButton(
            tooltip: '搜索',
            icon: Icon(AppIcons.search(context)),
            onPressed: () => Routes.navigateTo(context, Routes.SEARCH),
          ),
        ];
      case 1:
        final libraryTab = ref.watch(libraryHubTabProvider);
        if (libraryTab == 1) {
          final hasBookmarks = ref.watch(
            replyBookmarksProvider.select((s) => !s.isEmpty),
          );
          return [
            IconButton(
              tooltip: '清空书签',
              icon: Icon(AppIcons.delete(context)),
              onPressed: hasBookmarks
                  ? () => showClearBookmarksDialog(context, ref)
                  : null,
            ),
          ];
        }
        if (libraryTab == 2) {
          final hasHistory = ref.watch(
            topicHistoryListProvider.select((s) => s.list.isNotEmpty),
          );
          return [
            IconButton(
              tooltip: '清空浏览历史',
              icon: Icon(AppIcons.delete(context)),
              onPressed: hasHistory
                  ? () => _confirmClearHistory(context, ref)
                  : null,
            ),
          ];
        }
        return const [];
      case 2:
        final inboxTab = ref.watch(inboxHubTabProvider);
        if (inboxTab == 0) {
          return [
            if (context.isAppleStyle)
              IconButton(
                tooltip: '新建短消息',
                icon: Icon(AppIcons.edit(context)),
                onPressed: () async {
                  final sent = await Routes.navigateTo(
                    context,
                    '${Routes.SEND_MESSAGE}?mid=0',
                  );
                  if (sent == true && context.mounted) {
                    ref
                        .read(conversationListProvider.notifier)
                        .refresh()
                        .catchError((_) => ConversationListState.initial());
                  }
                },
              ),
            IconButton(
              tooltip: '屏蔽用户',
              icon: Icon(AppIcons.block(context)),
              onPressed: () =>
                  Routes.navigateTo(context, Routes.MESSAGE_BLOCKLIST),
            ),
          ];
        }
        final hasNotifications = ref.watch(
          notificationListProvider.select((s) => s.notifications.isNotEmpty),
        );
        return [
          IconButton(
            tooltip: '清空提醒',
            icon: Icon(AppIcons.delete(context)),
            onPressed: hasNotifications
                ? () => _confirmClearNotifications(context, ref)
                : null,
          ),
        ];
      default:
        return const [];
    }
  }

  void _confirmClearHistory(BuildContext context, WidgetRef ref) {
    showDialog<void>(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: '清空浏览历史',
        content: '确定删除全部本机浏览记录与阅读进度吗？（已保存的楼层书签不受影响）此操作无法撤销。',
        confirmText: '清空',
        destructive: true,
        onConfirm: () {
          ref.read(topicHistoryListProvider.notifier).clean().catchError((err) {
            AppToast.error(err);
            return 0;
          });
        },
      ),
    );
  }

  void _confirmClearNotifications(BuildContext context, WidgetRef ref) {
    showDialog<void>(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: '清空提醒',
        content: '确定清空所有提醒信息吗？此操作无法撤销。',
        confirmText: '清空',
        destructive: true,
        onConfirm: () async {
          try {
            await ref.read(notificationListProvider.notifier).clear();
            AppToast.success('已清空提醒');
          } catch (err) {
            AppToast.error(err);
          }
        },
      ),
    );
  }

  void _openCustomForumDialog(BuildContext context) {
    showDialog(context: context, builder: (_) => const CustomForumDialog());
  }

  AppPrimaryAction _buildPrimaryAction(
    BuildContext context,
    WidgetRef ref,
    int index,
  ) {
    final fabVisible = index == 0 && ref.watch(forumGroupFabVisibleProvider);
    return AppPrimaryAction(
      key: const ValueKey('home_fab'),
      tooltip: '添加自定义版块',
      visible: fabVisible,
      icon: const Icon(Icons.add),
      appleIcon: Icon(AppIcons.addForum(context)),
      onPressed: () => _openCustomForumDialog(context),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(homeIndexProvider);
    final userInfo = ref.watch(homeDrawerHeaderProvider);
    ref.watch(unreadCountProvider);
    final unreadTotal = ref
        .read(unreadCountProvider.notifier)
        .countsFor(userInfo?.uid)
        .total;
    final destinations = _buildDestinations(context, unreadTotal);

    final scrollToTop = useMemoized(ScrollToTopSignal.new);
    useEffect(() => scrollToTop.dispose, [scrollToTop]);
    final size = MediaQuery.sizeOf(context);
    final sizeClass = WindowSizeClass.fromWidth(size.width);
    final isLargeScreen = sizeClass.isMediumOrLarger;
    final isExpanded = sizeClass.isExpandedOrLarger;
    final isApple = context.isAppleStyle;
    final isDesktopPlatform =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
    final isTabletOrDesktop =
        isDesktopPlatform || size.shortestSide >= kCompactBreakpoint;
    final isAppleWorkspace = isApple && isLargeScreen && isTabletOrDesktop;
    final embedHubSegmentInTopBar = isApple && !isAppleWorkspace;
    final pageList = useMemoized(
      () => _buildPageList(
        scrollToTop,
        embedHubSegmentInTopBar: embedHubSegmentInTopBar,
      ),
      [scrollToTop, embedHubSegmentInTopBar],
    );
    final safeIndex = index.clamp(0, pageList.length - 1);
    final activeIndexRef = useRef(safeIndex);
    activeIndexRef.value = safeIndex;
    final visitedAppleTabs = useRef<Set<int>>({safeIndex});
    if (isApple) {
      visitedAppleTabs.value.add(safeIndex);
    }

    // Apple 风格大屏（macOS / 桌面端或 iPad 等平板设备）采用完整的三栏 Source List 工作区；
    // iPhone 横屏虽然宽度 >= 600，但 shortestSide < 600，继续保持 Apple 4-Tab 移动端布局。
    if (isAppleWorkspace) {
      return size.width < AppleWorkspaceShell.autoCollapseWidth
          ? const AppleWorkspaceShell(isNarrowWindow: true)
          : const AppleWorkspaceShell(isNarrowWindow: false);
    }

    // 单次重选当前激活 Tab 立即触发回顶（符合 iOS 原生 TabBar 与 Material 习惯）
    void onDestinationSelected(int i) {
      if (i != safeIndex) {
        ref.read(homeIndexProvider.notifier).setIndex(i);
      } else if (i == 0) {
        scrollToTop.fire();
      }
    }

    // 点击版块页标题回到顶部
    final onTitleTap = safeIndex == 0 ? scrollToTop.fire : null;

    return PopScope(
      canPop: safeIndex == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (safeIndex != 0) {
          ref.read(homeIndexProvider.notifier).setIndex(0);
        }
      },
      child: isApple
          ? _buildAppleMobileLayout(
              context,
              ref,
              safeIndex,
              activeIndexRef,
              visitedAppleTabs.value,
              destinations,
              pageList,
              onDestinationSelected,
              onTitleTap,
            )
          : (isLargeScreen
                ? _buildLargeScreenLayout(
                    context,
                    ref,
                    safeIndex,
                    activeIndexRef,
                    destinations,
                    unreadTotal,
                    pageList,
                    onDestinationSelected,
                    onTitleTap,
                    isExpanded: isExpanded,
                  )
                : _buildMobileLayout(
                    context,
                    ref,
                    safeIndex,
                    activeIndexRef,
                    destinations,
                    pageList,
                    onDestinationSelected,
                    onTitleTap,
                  )),
    );
  }

  /// 切换标签页时的过渡动画：M3 Fade Through，遵循系统减弱动画设置
  Widget _buildAnimatedBody(
    BuildContext context,
    int index,
    List<Widget> pageList, {
    ObjectRef<int>? activeIndexRef,
  }) {
    final page = activeIndexRef == null
        ? pageList[index]
        : AppBarScrollGate(
            isActive: () => activeIndexRef.value == index,
            child: pageList[index],
          );
    return AnimatedSwitcher(
      duration: Motion.resolveDuration(context, Motion.durationMedium1),
      switchInCurve: Motion.emphasizedDecelerate,
      switchOutCurve: Motion.emphasizedAccelerate,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.015),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(index), child: page),
    );
  }

  /// AppBar 标题随标签页切换淡入淡出，[onTap] 用于点击标题回到顶部
  Widget _buildAnimatedTitle(
    BuildContext context,
    int index,
    VoidCallback? onTap,
  ) {
    final title = _getTitleText(index, isApple: context.isAppleStyle);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedSwitcher(
        duration: Motion.resolveDuration(context, Motion.durationShort4),
        child: Text(title, key: ValueKey('$index-$title')),
      ),
    );
  }

  /// Material 移动端布局：AppBar + Content + NavigationBar
  Widget _buildMobileLayout(
    BuildContext context,
    WidgetRef ref,
    int index,
    ObjectRef<int> activeIndexRef,
    List<NavigationDestination> destinations,
    List<Widget> pageList,
    ValueChanged<int> onDestinationSelected,
    VoidCallback? onTitleTap,
  ) {
    return AppScaffold(
      title: _buildAnimatedTitle(context, index, onTitleTap),
      actions: _getActionsByPage(context, ref, index),
      automaticallyImplyLeading: false,
      // 版块 / 收藏 / 消息顶部自带 surface 色阶二级栏，禁止 AppBar 进入 scrolledUnder 变色避免夹心色差
      scrolledUnderElevation: index == 3 ? null : 0,
      notificationPredicate: index == 3
          ? null
          : AppScaffold.neverScrollPredicate,
      body: _buildAnimatedBody(
        context,
        index,
        pageList,
        activeIndexRef: activeIndexRef,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: onDestinationSelected,
        destinations: destinations,
      ),
      primaryAction: _buildPrimaryAction(context, ref, index),
    );
  }

  /// Apple iPhone 移动端布局：Liquid Glass 顶部导航栏 + 底部悬浮胶囊 Liquid Glass TabBar（无 FAB）。
  ///
  /// 首页 4 个一级页面中前 3 个顶部均自带水平二级标签/分段栏且内含 EasyRefresh，
  /// 因此统一采用 iOS 标准内联居中小标题以保持 4 Tab 视觉连贯并兼容下拉刷新；
  /// 内容区采用懒加载保活 [IndexedStack]，切换 Tab 时保留各自滚动位置并避免 Material 垂直滑入动画。
  Widget _buildAppleMobileLayout(
    BuildContext context,
    WidgetRef ref,
    int index,
    ObjectRef<int> activeIndexRef,
    Set<int> visitedTabs,
    List<NavigationDestination> destinations,
    List<Widget> pageList,
    ValueChanged<int> onDestinationSelected,
    VoidCallback? onTitleTap,
  ) {
    final PreferredSizeWidget? topBarBottom = switch (index) {
      1 => const LibraryHubBottomBar(),
      2 => const InboxHubBottomBar(),
      _ => null,
    };
    final tab0TopOffset =
        MediaQuery.paddingOf(context).top +
        AppTopBar.defaultToolbarHeight(
          isMacDesktop: context.isMacDesktopAppleStyle,
        );

    return AppScaffold(
      title: _buildAnimatedTitle(context, index, onTitleTap),
      actions: _getActionsByPage(context, ref, index),
      bottom: topBarBottom,
      automaticallyImplyLeading: false,
      extendBody: true,
      // 始终保持 extendBodyBehindAppBar 为 true，避免切换 Tab 时 IndexedStack
      // 整体高度跳变 48pt 导致后台保活的 Tab 0 滚动位置被 maxScrollExtent 钳回；
      // Tab 0（「版块」含 PinnedHeaderSliver）在子项内固定扣除顶栏高度。
      extendBodyBehindAppBar: true,
      notificationPredicate: AppScaffold.nestedVerticalScrollPredicate,
      scrollEdgeKey: index,
      primaryAction: _buildPrimaryAction(context, ref, index),
      // extendBody: true 会由 Scaffold 按底栏实测高度自动向 body 注入 padding.bottom，
      // 既能让滚动列表穿过液态玻璃底栏产生透出效果，又自动适配动态大字体与键盘弹出。
      body: IndexedStack(
        index: index,
        children: [
          for (var i = 0; i < pageList.length; i++)
            if (visitedTabs.contains(i))
              if (i == 0)
                Builder(
                  builder: (innerContext) => Padding(
                    padding: EdgeInsets.only(top: tab0TopOffset),
                    child: MediaQuery.removePadding(
                      context: innerContext,
                      removeTop: true,
                      child: AppBarScrollGate(
                        isActive: () => activeIndexRef.value == 0,
                        child: pageList[0],
                      ),
                    ),
                  ),
                )
              else
                AppBarScrollGate(
                  isActive: () => activeIndexRef.value == i,
                  child: pageList[i],
                )
            else
              const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: _AppleFloatingTabBar(
        selectedIndex: index,
        destinations: destinations,
        onSelected: onDestinationSelected,
      ),
    );
  }

  /// 大屏布局：
  /// - Expanded（>= 840dp）：使用永久展开的 [NavigationDrawer]，选中胶囊同时包裹图标和文字；
  /// - Medium（600~839dp）：使用折叠态 [NavigationRail]；
  /// 右侧内容区域独立持有 AppBar 与右下角 FAB。
  Widget _buildLargeScreenLayout(
    BuildContext context,
    WidgetRef ref,
    int index,
    ObjectRef<int> activeIndexRef,
    List<NavigationDestination> destinations,
    int unreadTotal,
    List<Widget> pageList,
    ValueChanged<int> onDestinationSelected,
    VoidCallback? onTitleTap, {
    required bool isExpanded,
  }) {
    final navigationPane = isExpanded
        ? _buildExpandedDrawer(
            context,
            index,
            unreadTotal,
            onDestinationSelected,
          )
        : NavigationRail(
            extended: false,
            groupAlignment: 0.0,
            selectedIndex: index,
            onDestinationSelected: onDestinationSelected,
            labelType: NavigationRailLabelType.all,
            destinations: destinations
                .map(
                  (d) => NavigationRailDestination(
                    icon: d.icon,
                    selectedIcon: d.selectedIcon,
                    label: Text(d.label),
                  ),
                )
                .toList(),
          );

    return Row(
      children: [
        // 侧边导航栏独立于 Scaffold，占据全屏高度
        navigationPane,
        const VerticalDivider(thickness: 1, width: 1),
        // 内容区域包含 AppBar 与右下角 FAB
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeLeft: true,
            child: AppScaffold(
              title: _buildAnimatedTitle(context, index, onTitleTap),
              actions: _getActionsByPage(context, ref, index),
              automaticallyImplyLeading: false,
              // 版块 / 收藏 / 消息顶部自带 surface 色阶二级栏，禁止 AppBar 进入 scrolledUnder 变色避免夹心色差
              scrolledUnderElevation: index == 3 ? null : 0,
              notificationPredicate: index == 3
                  ? null
                  : AppScaffold.neverScrollPredicate,
              body: _buildAnimatedBody(
                context,
                index,
                pageList,
                activeIndexRef: activeIndexRef,
              ),
              primaryAction: _buildPrimaryAction(context, ref, index),
            ),
          ),
        ),
      ],
    );
  }

  /// 大屏永久侧边导航栏（M3 NavigationDrawer）：选中胶囊整体包裹 icon 与文字，未读角标放 trailing。
  Widget _buildExpandedDrawer(
    BuildContext context,
    int index,
    int unreadTotal,
    ValueChanged<int> onDestinationSelected,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final drawerTheme = theme.navigationDrawerTheme;
    const tileHorizontalPadding = 12.0;

    return SizedBox(
      width: kExpandedNavDrawerWidth,
      child: DrawerTheme(
        data: theme.drawerTheme.copyWith(
          width: kExpandedNavDrawerWidth,
          elevation: 0,
          shape: const RoundedRectangleBorder(),
          backgroundColor:
              drawerTheme.backgroundColor ?? colorScheme.surfaceContainer,
        ),
        child: NavigationDrawerTheme(
          data: drawerTheme.copyWith(
            indicatorSize: Size(
              kExpandedNavDrawerWidth - tileHorizontalPadding * 2,
              drawerTheme.tileHeight ?? 56,
            ),
          ),
          child: NavigationDrawer(
            selectedIndex: index,
            onDestinationSelected: onDestinationSelected,
            tilePadding: const EdgeInsets.symmetric(
              horizontal: tileHorizontalPadding,
              vertical: 2,
            ),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(
                Dimen.spacingXL,
                Dimen.spacingL,
                Dimen.spacingL,
                Dimen.spacingM,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'FNGA',
                  style: theme.textTheme.titleMediumEmphasizedOrBold?.copyWith(
                    color: colorScheme.primary,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
            children: [
              NavigationDrawerDestination(
                icon: Icon(AppIcons.forum(context)),
                selectedIcon: Icon(AppIcons.forum(context, filled: true)),
                label: const Text('版块'),
              ),
              NavigationDrawerDestination(
                icon: Icon(AppIcons.bookmark(context)),
                selectedIcon: Icon(AppIcons.bookmark(context, filled: true)),
                label: const Text('收藏'),
              ),
              NavigationDrawerDestination(
                icon: Icon(AppIcons.mail(context)),
                selectedIcon: Icon(AppIcons.mail(context, filled: true)),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('消息'),
                    if (unreadTotal > 0) ...[
                      const SizedBox(width: Dimen.spacingS),
                      Badge.count(count: unreadTotal),
                    ],
                  ],
                ),
              ),
              NavigationDrawerDestination(
                icon: Icon(AppIcons.person(context)),
                selectedIcon: Icon(AppIcons.person(context, filled: true)),
                label: const Text('我的'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS 26 Liquid Glass 悬浮胶囊底部 TabBar。
class _AppleFloatingTabBar extends StatelessWidget {
  const _AppleFloatingTabBar({
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
  });

  final int selectedIndex;
  final List<NavigationDestination> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          bottomPadding > 0 ? bottomPadding : 12,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: LiquidGlassSurface(
              borderRadius: BorderRadius.circular(30),
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      child: _AppleTabBarButton(
                        destination: destinations[i],
                        selected: i == selectedIndex,
                        colorScheme: colorScheme,
                        onTap: () => onSelected(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppleTabBarButton extends StatelessWidget {
  const _AppleTabBarButton({
    required this.destination,
    required this.selected,
    required this.colorScheme,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? colorScheme.primary : colorScheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      label: destination.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: AnimatedContainer(
            duration: Motion.resolveDuration(context, Motion.durationShort3),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
            decoration: BoxDecoration(
              color: selected
                  ? colorScheme.primary.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconTheme(
                  data: IconThemeData(color: fg, size: 22),
                  child: selected
                      ? (destination.selectedIcon ?? destination.icon)
                      : destination.icon,
                ),
                const SizedBox(height: 2),
                Text(
                  destination.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
