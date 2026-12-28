import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/forum_detail/forum_favourite_button_widet.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_cupertino_refresh.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/keep_alive_tab_view.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/hooks/material_tab_controller_hook.dart';
import 'package:flutter_nga/utils/hooks/scroll_hooks.dart';
import 'package:flutter_nga/utils/hooks/scroll_to_top.dart';
import 'package:flutter_nga/utils/route.dart';

import 'child_forum_list_page.dart';
import 'forum_recommend_topic_list_page.dart';

class ForumDetailPage extends HookConsumerWidget {
  const ForumDetailPage({
    required this.fid,
    this.name,
    this.type,
    this.embedded = false,
    this.leading,
    super.key,
  });

  final int fid;
  final String? name;
  final int? type;

  /// 是否内嵌在 macOS / iPadOS 三栏工作区中（不显示路由返回箭头、不重复避让红绿灯）
  final bool embedded;

  /// 内嵌模式下可选自定义左侧操作（如展开侧边栏或返回全部版块）
  final Widget? leading;

  static const _tabsWithoutSub = [Tab(text: '最新'), Tab(text: '精华')];
  static const _tabsWithSub = [..._tabsWithoutSub, Tab(text: '子版')];
  static const _segmentsWithoutSub = [
    AppSegment(value: 0, label: '最新'),
    AppSegment(value: 1, label: '精华'),
  ];
  static const _segmentsWithSub = [
    ..._segmentsWithoutSub,
    AppSegment(value: 2, label: '子版'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final loadStatus = useListLoadStatus();
    final fabScroll = useScrollFabVisibility();
    final tabSignals = useScrollToTopSignals(_tabsWithSub.length);
    final latestScrollController = useScrollToTopController(tabSignals[0]);
    final recommendScrollController = useScrollToTopController(tabSignals[1]);
    final subForumScrollController = useScrollToTopController(tabSignals[2]);
    final bodyContextRef = useRef<BuildContext?>(null);
    final selectedTopic = useState<SelectedTopic?>(null);
    final lastTabIndex = useRef<int>(0);

    final forumKey = (fid: fid, type: type ?? 0, recommend: false);
    final state = ref.watch(forumDetailProvider(forumKey));
    final notifier = ref.read(forumDetailProvider(forumKey).notifier);
    final blockFilter = ref.watch(blockFilterProvider);
    final topics = useMemoized(() => blockFilter.visibleTopics(state.list), [
      blockFilter,
      state.list,
    ]);

    final hasSubForums = state.info?.subForums?.isNotEmpty == true;
    final tabs = hasSubForums ? _tabsWithSub : _tabsWithoutSub;
    final segments = hasSubForums ? _segmentsWithSub : _segmentsWithoutSub;
    final safeInitialIndex = lastTabIndex.value < tabs.length
        ? lastTabIndex.value
        : 0;
    final tabController = useMaterialTabController(
      initialLength: tabs.length,
      initialIndex: safeInitialIndex,
      keys: [tabs.length],
    );

    useListenable(tabController);
    lastTabIndex.value = tabController.index;
    final mainPage = tabController.index == 0;

    Future<void> onRefresh() async {
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
        refreshController.resetFooter();
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishRefresh(IndicatorResult.fail);
        final hasData = ref.read(forumDetailProvider(forumKey)).list.isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
      }
    }

    Future<void> onLoading() async {
      try {
        final next = await notifier.loadMore();
        if (!context.mounted) return;
        if (next.enablePullUp) {
          refreshController.finishLoad();
        } else {
          refreshController.finishLoad(IndicatorResult.noMore);
        }
      } catch (_) {
        if (!context.mounted) return;
        refreshController.finishLoad(IndicatorResult.fail);
      }
    }

    useInitialRefresh(refreshController);
    useAutoLoadWhenAllFiltered(
      refreshController,
      rawItems: state.list,
      visibleCount: topics.length,
      canLoadMore: state.enablePullUp,
    );

    final rawTopTopicId = state.info?.topForumId;
    final topTopicId = rawTopTopicId != null && rawTopTopicId > 0
        ? rawTopTopicId
        : null;

    void selectTopic(Topic topic) {
      final tid = topic.tid;
      if (tid == null) return;
      selectedTopic.value = (
        tid: tid,
        fid: topic.fid ?? fid,
        subject: topic.subject,
        authorid: null,
      );
    }

    void openTopTopic(int tid, {required bool isTwoPane}) {
      final targetFid = state.info?.fid ?? (type == 1 ? null : fid);
      if (isTwoPane) {
        selectedTopic.value = (
          tid: tid,
          fid: targetFid,
          subject: null,
          authorid: null,
        );
        return;
      }
      Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
        'tid': '$tid',
        if (targetFid != null) 'fid': '$targetFid',
      });
    }

    final isApple = context.isAppleStyle;
    final isCompact = WindowSizeClass.of(context).isCompact;
    final hasLoadedData = state.info != null;

    // 切换 Tab 时根据目标列表当前滚动位置向 AppBar 派发垂直 ScrollMetricsNotification，
    // 防止 KeepAliveTabView 恢复原滚动位置后顶栏仍残留上一个 Tab 的 scrolledUnder 底色。
    useEffect(() {
      if (isApple) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final bodyContext = bodyContextRef.value;
        if (bodyContext == null || !bodyContext.mounted) return;
        final controllers = [
          latestScrollController,
          recommendScrollController,
          subForumScrollController,
        ];
        final index = tabController.index;
        final activeController = index >= 0 && index < controllers.length
            ? controllers[index]
            : null;
        final ScrollMetrics metrics;
        if (activeController != null &&
            activeController.positions.length == 1) {
          metrics = activeController.position;
        } else {
          metrics = FixedScrollMetrics(
            minScrollExtent: 0,
            maxScrollExtent: 0,
            pixels: 0,
            viewportDimension: 0,
            axisDirection: AxisDirection.down,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(bodyContext),
          );
        }
        ScrollMetricsNotification(
          metrics: metrics,
          context: bodyContext,
        ).dispatch(bodyContext);
      });
      return null;
    }, [tabController.index, tabController.indexIsChanging, isApple]);

    void openSearch() {
      Routes.navigateTo(context, "${Routes.SEARCH}?fid=$fid");
    }

    Future<void> openPublish() async {
      final published = await Routes.navigateTo(
        context,
        "${Routes.TOPIC_PUBLISH}?fid=$fid",
      );
      if (published == true && context.mounted) {
        refreshController.callRefreshImmediately();
      }
    }

    final isMacDesktop = context.isMacDesktopAppleStyle;
    final currentRoute = ModalRoute.of(context);
    final menuToken = useMemoized(Object.new);
    final refreshRef = useRef<VoidCallback?>(null);
    final publishRef = useRef<VoidCallback?>(null);
    refreshRef.value = () => refreshController.callRefreshImmediately();
    publishRef.value = hasLoadedData ? openPublish : null;
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      if (!isMacDesktop) {
        menuCommands.clearListPane(menuToken);
        return null;
      }
      menuCommands.setListPane(
        menuToken,
        MacListPaneMenuSlot(
          onRefresh: () => refreshRef.value?.call(),
          onNewPost: hasLoadedData ? () => publishRef.value?.call() : null,
          newPostLabel: '新建主题',
          isActive: () => currentRoute?.isCurrent ?? true,
        ),
      );
      return null;
    }, [isMacDesktop, hasLoadedData, currentRoute]);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      return () => menuCommands.clearListPane(menuToken);
    }, const []);

    Widget buildApplePublishButton() => IconButton(
      key: const ValueKey('forum_publish_fab'),
      tooltip: '发帖',
      color: Theme.of(context).colorScheme.primary,
      icon: Icon(AppIcons.edit(context)),
      onPressed: openPublish,
    );

    List<Widget> buildActionWidgets(bool isTwoPane) {
      if (isCompact) {
        // 手机状态下右上角最多保留 2 个图标：
        // - Apple 风格：发帖占 1 位，其余收入「更多」菜单；
        // - Material 风格：无版头时为「收藏 + 搜索」，有版头时为「搜索 + 更多」。
        if (isApple) {
          return [
            _ForumOverflowMenuButton(
              fid: fid,
              name: name,
              type: type,
              topTopicId: topTopicId,
              includeSearch: true,
              onSearch: openSearch,
              onOpenTopTopic: topTopicId != null
                  ? () => openTopTopic(topTopicId, isTwoPane: isTwoPane)
                  : null,
            ),
            buildApplePublishButton(),
          ];
        }
        if (topTopicId != null) {
          return [
            IconButton(
              tooltip: '搜索本版',
              icon: Icon(AppIcons.search(context)),
              onPressed: openSearch,
            ),
            _ForumOverflowMenuButton(
              fid: fid,
              name: name,
              type: type,
              topTopicId: topTopicId,
              includeSearch: false,
              onSearch: openSearch,
              onOpenTopTopic: () =>
                  openTopTopic(topTopicId, isTwoPane: isTwoPane),
            ),
          ];
        }
      }
      return [
        if (topTopicId != null)
          IconButton(
            tooltip: '查看版头',
            icon: Icon(AppIcons.pin(context)),
            onPressed: () => openTopTopic(topTopicId, isTwoPane: isTwoPane),
          ),
        ForumFavouriteButtonWidget(fid: fid, name: name, type: type),
        IconButton(
          tooltip: '搜索本版',
          icon: Icon(AppIcons.search(context)),
          onPressed: openSearch,
        ),
        if (isApple) buildApplePublishButton(),
      ];
    }

    return MasterDetailLayout(
      masterBuilder: (context, isTwoPane) => AppScaffold(
        embedded: embedded,
        leading: leading,
        extendBodyBehindAppBar: true,
        // 各 Tab 列表嵌套在 TabBarView 内部（depth == 1），放行垂直滚动通知让 AppBar 正常触发 scrolledUnder 变色。
        notificationPredicate: AppScaffold.nestedVerticalScrollPredicate,
        scrollEdgeKey: tabController.index,
        // 点击标题让当前 Tab 回到顶部
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => tabSignals[tabController.index].fire(),
          child: Text(name ?? ''),
        ),
        bottom: isApple
            ? PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: AppSegmentedControl<int>(
                    key: ValueKey(tabs.length),
                    segments: segments,
                    selected: tabController.index,
                    onChanged: (i) {
                      if (i >= 0 && i < tabController.length) {
                        tabController.animateTo(i);
                      }
                    },
                  ),
                ),
              )
            : TabBar.secondary(
                controller: tabController,
                tabs: tabs,
                // 「子版」需等接口返回后动态追加，左对齐可避免等宽平分在加载前后跳动。
                isScrollable: true,
                tabAlignment: TabAlignment.start,
              ),
        actions: [
          AnimatedOpacity(
            key: const ValueKey('forum_actions_opacity'),
            opacity: hasLoadedData ? 1.0 : 0.0,
            duration: Motion.resolveDuration(
              context,
              Motion.expressiveDefaultEffectsDuration,
            ),
            curve: Motion.expressiveDefaultEffectsCurve,
            child: hasLoadedData
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: context.isMacDesktopAppleStyle ? 2 : 0,
                    children: buildActionWidgets(isTwoPane),
                  )
                : const SizedBox.shrink(),
          ),
        ],
        body: Builder(
          builder: (bodyContext) {
            bodyContextRef.value = bodyContext;
            return TabBarView(
              controller: tabController,
              children: [
                AppBarScrollGate(
                  isActive: () => tabController.index == 0,
                  child: KeepAliveTabView(
                    key: const ValueKey('forum_latest_tab'),
                    child: NotificationListener<UserScrollNotification>(
                      onNotification: fabScroll.onNotification,
                      child: EasyRefresh(
                        controller: refreshController,
                        header: isApple
                            ? const AppCupertinoRefreshHeader()
                            : null,
                        onRefresh: onRefresh,
                        onLoad: state.enablePullUp ? onLoading : null,
                        child: ListStatusSwitcher(
                          status: loadStatus,
                          isEmpty: topics.isEmpty,
                          emptyMessage: '暂无帖子',
                          emptyIcon: Icons.article_outlined,
                          onRetry: refreshController.callRefreshImmediately,
                          child: ReadableListPadding(
                            builder: (context, padding) => ListView.builder(
                              padding: AppScaffold.applyMaterialFabClearance(
                                context,
                                padding,
                              ),
                              controller: latestScrollController,
                              itemCount: topics.length,
                              itemBuilder: (context, index) {
                                final topic = topics[index];
                                return TopicListItemWidget(
                                  topic: topic,
                                  blockMode: blockFilter.mode == BlockMode.GONE
                                      ? null
                                      : blockFilter.topicMode(topic),
                                  selected:
                                      isTwoPane &&
                                      selectedTopic.value?.tid == topic.tid,
                                  onTap: isTwoPane
                                      ? () => selectTopic(topic)
                                      : null,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                AppBarScrollGate(
                  isActive: () => tabController.index == 1,
                  child: KeepAliveTabView(
                    key: const ValueKey('forum_recommend_tab'),
                    child: ForumRecommendTopicListPage(
                      fid,
                      type: type,
                      scrollToTop: tabSignals[1],
                      scrollController: recommendScrollController,
                      selectedTid: isTwoPane ? selectedTopic.value?.tid : null,
                      onTopicSelected: isTwoPane ? selectTopic : null,
                    ),
                  ),
                ),
                if (hasSubForums)
                  AppBarScrollGate(
                    isActive: () => tabController.index == 2,
                    child: KeepAliveTabView(
                      key: const ValueKey('forum_sub_tab'),
                      child: ChildForumListPage(
                        state.info,
                        scrollController: subForumScrollController,
                        onToggleSubscription:
                            (ChildForum childForum, bool subscribed) async {
                              try {
                                await notifier.setChildForumSubscribed(
                                  childForum,
                                  subscribed,
                                );
                                if (!context.mounted) return;
                                AppToast.success(
                                  subscribed ? '已在父版显示主题' : '已在父版隐藏主题',
                                );
                              } catch (err) {
                                if (context.mounted) AppToast.error(err);
                              }
                            },
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        primaryAction: isApple
            ? null
            : AppPrimaryAction(
                key: const ValueKey('forum_publish_fab'),
                tooltip: '发帖',
                visible: fabScroll.visible && mainPage,
                icon: const Icon(Icons.edit),
                onPressed: openPublish,
              ),
      ),
      detailBuilder: (context) => TopicDetailPane(
        selected: selectedTopic.value,
        emptySubtitle: name?.isNotEmpty == true ? '当前版块：$name' : null,
        onClose: () => selectedTopic.value = null,
      ),
    );
  }
}

enum _ForumMenuAction { search, topTopic, toggleFavourite }

/// 手机状态下收拢版块顶栏溢出动作的「更多」菜单，独立订阅收藏状态避免整页重建。
class _ForumOverflowMenuButton extends HookConsumerWidget {
  const _ForumOverflowMenuButton({
    required this.fid,
    required this.name,
    required this.type,
    required this.topTopicId,
    required this.includeSearch,
    required this.onSearch,
    this.onOpenTopTopic,
  });

  final int fid;
  final String? name;
  final int? type;
  final int? topTopicId;
  final bool includeSearch;
  final VoidCallback onSearch;
  final VoidCallback? onOpenTopTopic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final forum = Forum(fid, name ?? '', type: type ?? 0);
    usePostFrameEffect(() {
      ref.read(favouriteForumListProvider.notifier).ensureLoaded();
    }, [fid, name, type]);

    final isFavourite = ref.watch(favouriteForumProvider(forum.identity));
    final isBusy = ref.watch(favouriteForumBusyProvider(forum.identity));
    final notifier = ref.read(favouriteForumListProvider.notifier);

    return AppMoreMenuButton<_ForumMenuAction>(
      tooltip: '更多',
      actions: [
        if (includeSearch)
          AppMenuAction(
            value: _ForumMenuAction.search,
            label: '搜索本版',
            icon: AppIcons.search(context),
          ),
        if (topTopicId != null)
          AppMenuAction(
            value: _ForumMenuAction.topTopic,
            label: '查看版头',
            icon: AppIcons.pin(context),
          ),
        AppMenuAction(
          value: _ForumMenuAction.toggleFavourite,
          label: isFavourite ? '取消收藏版块' : '收藏版块',
          icon: AppIcons.star(context, filled: isFavourite),
        ),
      ],
      onSelected: (action) async {
        switch (action) {
          case _ForumMenuAction.search:
            onSearch();
          case _ForumMenuAction.topTopic:
            onOpenTopTopic?.call();
          case _ForumMenuAction.toggleFavourite:
            if (isBusy) return;
            try {
              await notifier.toggle(forum);
              AppHaptics.selectionChanged();
            } catch (error) {
              AppToast.error(error);
            }
        }
      },
    );
  }
}
