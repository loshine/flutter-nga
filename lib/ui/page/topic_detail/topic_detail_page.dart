import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_page_select_dialog.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_single_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/material_tab_controller_hook.dart';
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';

/// 帖子详情 AppBar 溢出菜单
enum TopicDetailMenuAction {
  toggleTheme('切换外观'),
  copyLink('复制帖子链接'),
  openInBrowser('在浏览器中打开');

  const TopicDetailMenuAction(this.label);

  final String label;
}

class TopicDetailPage extends HookConsumerWidget {
  const TopicDetailPage(
    this.tid,
    this.fid, {
    super.key,
    this.subject,
    this.authorid,
    this.initialPage,
    this.initialPid,
    this.onlyPost = false,
    this.embedded = false,
    this.onClose,
    this.initiallyFavourited = false,
  });

  final int? tid;
  final int? fid;
  final String? subject;
  final int? authorid;

  /// 通过链接等入口指定的初始页码（从 1 开始）；缺省或 <=1 时从第 1 页打开。
  final int? initialPage;

  /// 通过「发布的回复」或 `read.php?pid=...&to=1` 等入口指定的目标回复 pid；
  /// 未显式传入 [initialPage] 时，会先通过服务端 `to=1` 重定向解析真实页码再打开并滚动高亮。
  final int? initialPid;

  /// 是否仅展示 [initialPid] 对应的单条回复（对齐网页端 `read.php?tid=...&pid=...`
  /// 与 MNGA `onlyPost` 模式），页面内提供「进入主题」按钮切入完整帖子定位该楼层。
  final bool onlyPost;

  /// 是否作为大屏双栏布局的右侧内嵌面板展示
  final bool embedded;

  /// 内嵌模式下关闭详情面板的回调
  final VoidCallback? onClose;

  /// 从收藏列表等已知已收藏入口进入时设为 true，使收藏按钮初始即呈现「取消收藏」。
  final bool initiallyFavourited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalizedPid =
        (initialPid != null && initialPid! > 0 && authorid == null)
        ? initialPid
        : null;
    final showingOnlyPost = useState(onlyPost && normalizedPid != null);
    useEffect(() {
      showingOnlyPost.value = onlyPost && normalizedPid != null;
      return null;
    }, [onlyPost, tid, normalizedPid]);

    final isOnlyPostActive = showingOnlyPost.value && normalizedPid != null;
    final hasExplicitPage = initialPage != null && initialPage! > 0;
    final needsLocate =
        !isOnlyPostActive && normalizedPid != null && !hasExplicitPage;

    final retryTick = useState(0);
    final located = useState<({int pid, int tid, int page, int? targetPid})?>(
      null,
    );
    final locating = useState(needsLocate);
    final locateError = useState<String?>(null);
    final locateSeq = useState(0);

    useEffect(
      () {
        if (!needsLocate) {
          locating.value = false;
          locateError.value = null;
          return null;
        }
        var cancelled = false;
        locating.value = true;
        locateError.value = null;

        () async {
          try {
            final result = await ref
                .read(topicRepositoryProvider)
                .locateReplyPage(normalizedPid);
            if (cancelled) return;
            if (result != null) {
              located.value = (
                pid: normalizedPid,
                tid: tid ?? result.tid,
                page: result.page,
                targetPid: normalizedPid,
              );
              locateSeq.value++;
              locating.value = false;
              return;
            }
            if (tid != null) {
              AppToast.info('未找到该回复，已打开主题首页');
              located.value = (
                pid: normalizedPid,
                tid: tid!,
                page: 1,
                targetPid: null,
              );
              locateSeq.value++;
              locating.value = false;
            } else {
              located.value = null;
              locateError.value = '未找到该回复所在的主题';
              locating.value = false;
            }
          } catch (_) {
            if (cancelled) return;
            if (tid != null) {
              AppToast.info('定位回复失败，已打开主题首页');
              located.value = (
                pid: normalizedPid,
                tid: tid!,
                page: 1,
                targetPid: null,
              );
              locateSeq.value++;
              locating.value = false;
            } else {
              located.value = null;
              locateError.value = '定位回复失败，请稍后重试';
              locating.value = false;
            }
          }
        }();

        return () {
          cancelled = true;
        };
      },
      [tid, normalizedPid, hasExplicitPage, isOnlyPostActive, retryTick.value],
    );

    if (isOnlyPostActive) {
      return _TopicOnlyPostBody(
        pid: normalizedPid,
        tid: tid,
        fid: fid,
        subject: subject,
        embedded: embedded,
        onClose: onClose,
        onEnterTopicInPlace: embedded
            ? () => showingOnlyPost.value = false
            : null,
      );
    }

    // 显式传了 tid（且无需定位，或已经完成至少一次定位）即可渲染正文详情。
    if (!needsLocate) {
      if (tid == null) {
        return _buildLocateFallbackScaffold(
          context,
          message: '缺少有效的主题参数',
          onRetry: null,
        );
      }
      return _TopicDetailBody(
        tid: tid!,
        fid: fid,
        subject: subject,
        authorid: authorid,
        initialPage: initialPage,
        targetPid: normalizedPid,
        locateSeq: 0,
        embedded: embedded,
        onClose: onClose,
        initiallyFavourited: initiallyFavourited,
      );
    }

    final resolved = located.value;
    // 首次带 pid 进入且尚未定位出目标页：先展示定位中占位，避免提前请求第 1 页。
    final waitingFirstLocate =
        resolved == null || (tid != null && resolved.tid != tid);
    if (waitingFirstLocate) {
      if (locating.value) {
        return _buildLocatingScaffold(context);
      }
      return _buildLocateFallbackScaffold(
        context,
        message: locateError.value ?? '未找到该回复所在的主题',
        onRetry: () => retryTick.value++,
      );
    }

    return _TopicDetailBody(
      tid: resolved.tid,
      fid: fid,
      subject: subject,
      authorid: authorid,
      initialPage: resolved.page,
      targetPid: resolved.targetPid,
      locateSeq: locateSeq.value,
      embedded: embedded,
      onClose: onClose,
      initiallyFavourited: initiallyFavourited,
    );
  }

  Widget _buildLocatingScaffold(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppScaffold(
      embedded: embedded,
      title: Text(code_utils.unescapeHtml(subject ?? '')),
      actions: [
        if (embedded && onClose != null)
          IconButton(
            tooltip: '关闭',
            icon: Icon(AppIcons.close(context)),
            onPressed: onClose,
          ),
      ],
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppActivityIndicator(),
            const SizedBox(height: 12),
            Text(
              '正在定位回复...',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocateFallbackScaffold(
    BuildContext context, {
    required String message,
    required VoidCallback? onRetry,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppScaffold(
      embedded: embedded,
      title: Text(code_utils.unescapeHtml(subject ?? '')),
      actions: [
        if (embedded && onClose != null)
          IconButton(
            tooltip: '关闭',
            icon: Icon(AppIcons.close(context)),
            onPressed: onClose,
          ),
      ],
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.resolve(context, Icons.cloud_off_outlined),
                size: 36,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text(
                message,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                TextButton(onPressed: onRetry, child: const Text('重试')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TopicDetailBody extends HookConsumerWidget {
  const _TopicDetailBody({
    required this.tid,
    this.fid,
    this.subject,
    this.authorid,
    this.initialPage,
    this.targetPid,
    this.locateSeq = 0,
    this.embedded = false,
    this.onClose,
    this.initiallyFavourited = false,
  });

  final int tid;
  final int? fid;
  final String? subject;
  final int? authorid;
  final int? initialPage;
  final int? targetPid;
  final int locateSeq;
  final bool embedded;
  final VoidCallback? onClose;
  final bool initiallyFavourited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providerKey = (tid: tid, authorid: authorid);
    final state = ref.watch(topicDetailProvider(providerKey));
    final notifier = ref.read(topicDetailProvider(providerKey).notifier);

    final requestedInitialPage = initialPage != null && initialPage! > 0
        ? initialPage!
        : null;
    final appliedInitialRequest = useRef<({int? page, int seq})?>(null);
    final currentInitialRequest = requestedInitialPage == null
        ? null
        : (page: requestedInitialPage, seq: locateSeq);
    final hasUnappliedInitialPage =
        currentInitialRequest != null &&
        (requestedInitialPage! > 1 ||
            locateSeq > 0 ||
            state.currentPage != requestedInitialPage) &&
        appliedInitialRequest.value != currentInitialRequest;
    final pendingInitialPage = hasUnappliedInitialPage
        ? requestedInitialPage
        : null;

    final pendingTarget = useState<({int page, int pid})?>(
      targetPid != null && targetPid! > 0
          ? (page: requestedInitialPage ?? 1, pid: targetPid!)
          : null,
    );

    useEffect(() {
      if (targetPid != null && targetPid! > 0) {
        pendingTarget.value = (
          page: requestedInitialPage ?? 1,
          pid: targetPid!,
        );
      } else {
        pendingTarget.value = null;
      }
      return null;
    }, [tid, targetPid, requestedInitialPage, locateSeq]);

    usePostFrameEffect(() {
      if (initiallyFavourited) {
        ref.read(topicFavouriteProvider(tid).notifier).markKnownFavourited();
      }
    }, [tid, initiallyFavourited]);

    usePostFrameEffect(() {
      notifier.setFallbackSubject(subject);
    }, [providerKey, subject]);

    usePostFrameEffect(() {
      if (pendingInitialPage != null) return;
      notifier.restoreFromCachedPage();
    }, [providerKey, state.currentPage, pendingInitialPage]);

    final effectiveMaxPage =
        pendingInitialPage != null && state.maxPage < pendingInitialPage
        ? pendingInitialPage
        : state.maxPage;
    final effectiveCurrentPage = pendingInitialPage ?? state.currentPage;
    final length = effectiveMaxPage < 1 ? 1 : effectiveMaxPage;
    final initialIndex = (effectiveCurrentPage - 1).clamp(0, length - 1);
    final tabController = useMaterialTabController(
      initialLength: length,
      initialIndex: initialIndex,
      keys: [providerKey, length],
    );

    // Only mount TopicSinglePage for pages the user has actually opened.
    final visitedPages = useState(<int>{initialIndex});

    usePostFrameEffect(() {
      if (pendingInitialPage == null) return;
      appliedInitialRequest.value = currentInitialRequest;
      if (pendingInitialPage > 1) {
        notifier.openInitialPage(pendingInitialPage);
      } else {
        notifier.setCurrentPage(1);
      }
      final targetIndex = pendingInitialPage - 1;
      if (!visitedPages.value.contains(targetIndex)) {
        visitedPages.value = {...visitedPages.value, targetIndex};
      }
      if (targetIndex < tabController.length &&
          tabController.index != targetIndex) {
        tabController.index = targetIndex;
      }
    }, [providerKey, requestedInitialPage, locateSeq]);

    useEffect(() {
      // Drop indices that no longer exist after maxPage shrinks/grows rebuild.
      final valid = visitedPages.value.where((i) => i < length).toSet();
      if (!valid.contains(tabController.index)) {
        valid.add(tabController.index);
      }
      if (valid.length != visitedPages.value.length ||
          !valid.containsAll(visitedPages.value)) {
        visitedPages.value = valid;
      }
      return null;
    }, [providerKey, length]);

    useEffect(() {
      void listener() {
        if (tabController.indexIsChanging) return;
        final index = tabController.index;
        if (!visitedPages.value.contains(index)) {
          visitedPages.value = {...visitedPages.value, index};
        }
        notifier.setCurrentPage(index + 1);
      }

      tabController.addListener(listener);
      return () => tabController.removeListener(listener);
    }, [tabController]);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final swipeEnabled =
        !isMacDesktop &&
        ref.watch(
          interfaceSettingsProvider.select((s) => s.swipePageTurnEnabled),
        );

    // 启用横滑翻页时，手指刚拖动出偏移即挂载目标相邻页，避免拖动过程中出现空白页。
    useEffect(() {
      if (!swipeEnabled) return null;
      final animation = tabController.animation;
      if (animation == null) return null;

      void onScrollOffset() {
        // 忽略代码触发的 animateTo 跳转动画，避免跨多页跳转时误挂载并请求未访问的邻页。
        if (tabController.indexIsChanging) return;
        final value = animation.value;
        final current = tabController.index;
        int? target;
        if (value > current + 0.01 && current + 1 < tabController.length) {
          target = current + 1;
        } else if (value < current - 0.01 && current - 1 >= 0) {
          target = current - 1;
        }
        if (target != null && !visitedPages.value.contains(target)) {
          visitedPages.value = {...visitedPages.value, target};
        }
      }

      animation.addListener(onScrollOffset);
      return () => animation.removeListener(onScrollOffset);
    }, [tabController, swipeEnabled]);

    final displaySubject = TopicDetailState.resolveDisplaySubject(
      preferFallback: authorid != null,
      routeSubject: state.fallbackSubject ?? subject,
      stateSubject: state.subject,
    );

    void goToPage(int target) {
      final latestMax = ref.read(topicDetailProvider(providerKey)).maxPage;
      final safeMax = latestMax < 1 ? 1 : latestMax;
      if (target < 0 || target >= safeMax) return;
      if (!visitedPages.value.contains(target)) {
        visitedPages.value = {...visitedPages.value, target};
      }
      // 立即同步目标页码，避免 300ms 动画期间或同帧 maxPage 扩页重建 TabController 时弹回旧页。
      notifier.setCurrentPage(target + 1);
      if (target < tabController.length) {
        tabController.animateTo(target);
      }
    }

    void jumpToFloor(int lou) {
      if (lou <= 0) return;
      final target = (lou / 20 - 1)
          .ceil()
          .clamp(0, tabController.length - 1)
          .toInt();
      goToPage(target);
    }

    final widgets = <Widget>[
      for (var i = 0; i < length; i++)
        if (visitedPages.value.contains(i))
          TopicSinglePage(
            key: ValueKey(
              'topic-$tid-author-${authorid ?? 'all'}-page-${i + 1}',
            ),
            tid: tid,
            page: i + 1,
            authorid: authorid,
            targetPid: pendingTarget.value?.page == i + 1
                ? pendingTarget.value!.pid
                : null,
            onTargetPidHandled: () {
              if (pendingTarget.value?.page == i + 1) {
                pendingTarget.value = null;
              }
            },
            onJumpToFloor: jumpToFloor,
            onJumpToPage: (targetPage) => goToPage(targetPage - 1),
          )
        else
          const SizedBox.shrink(),
    ];

    final hasPrevious = effectiveCurrentPage > 1;
    final hasNext = effectiveCurrentPage < effectiveMaxPage;

    void openPageSelector() {
      TopicPageSelectDialog.show(
        context,
        currentPage: effectiveCurrentPage,
        maxPage: effectiveMaxPage,
        maxFloor: authorid == null ? state.maxFloor : null,
        pageSelectedCallback: (isPage, target) {
          if (isPage) {
            goToPage((target - 1).clamp(0, tabController.length - 1).toInt());
          } else {
            jumpToFloor(target);
          }
        },
      );
    }

    Future<void> openReply() async {
      if (fid == null && state.topic == null) return;
      await Routes.navigateTo(
        context,
        "${Routes.TOPIC_PUBLISH}?tid=$tid&fid=${fid ?? state.topic!.fid}",
      );
    }

    void handleMenuSelected(TopicDetailMenuAction action) {
      switch (action) {
        case TopicDetailMenuAction.toggleTheme:
          ref
              .read(themeProvider.notifier)
              .update(
                context,
                isDark ? AdaptiveThemeMode.light : AdaptiveThemeMode.dark,
              );
        case TopicDetailMenuAction.copyLink:
        case TopicDetailMenuAction.openInBrowser:
          _onMenuSelected(action);
      }
    }

    final moreActionWidget = _buildTopicMoreMenuButton(
      context,
      ref,
      isDark: isDark,
      isApple: isApple,
      copyLabel: '复制帖子链接',
      onSelected: handleMenuSelected,
    );

    // macOS 桌面阅读器：把翻页、收藏、回复整合进顶部 52pt Toolbar，取消手机底栏
    if (isMacDesktop) {
      final colorScheme = Theme.of(context).colorScheme;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(
            LogicalKeyboardKey.bracketLeft,
            meta: true,
          ): () =>
              goToPage(tabController.index - 1),
          const SingleActivator(
            LogicalKeyboardKey.bracketRight,
            meta: true,
          ): () =>
              goToPage(tabController.index + 1),
          const SingleActivator(
            LogicalKeyboardKey.keyG,
            meta: true,
            shift: true,
          ): openPageSelector,
          if (embedded && onClose != null)
            const SingleActivator(LogicalKeyboardKey.escape): onClose!,
        },
        child: Focus(
          autofocus: true,
          child: AppScaffold(
            embedded: embedded,
            title: Text(code_utils.unescapeHtml(displaySubject ?? "")),
            actions: [
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    width: 0.5,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '上一页',
                      icon: Icon(AppIcons.chevronLeft(context), size: 15),
                      onPressed: hasPrevious
                          ? () => goToPage(tabController.index - 1)
                          : null,
                    ),
                    Tooltip(
                      message: '跳转页码',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(5),
                        onTap: openPageSelector,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Text(
                            "$effectiveCurrentPage/$effectiveMaxPage",
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '下一页',
                      icon: Icon(AppIcons.chevronRight(context), size: 15),
                      onPressed: hasNext
                          ? () => goToPage(tabController.index + 1)
                          : null,
                    ),
                  ],
                ),
              ),
              _TopicFavouriteButton(tid: tid, isMacDesktop: true),
              IconButton(
                tooltip: '回复',
                color: colorScheme.primary,
                icon: Icon(AppIcons.reply(context)),
                onPressed: openReply,
              ),
              moreActionWidget,
              if (embedded && onClose != null)
                IconButton(
                  tooltip: '关闭',
                  icon: Icon(AppIcons.close(context)),
                  onPressed: onClose,
                ),
            ],
            body: TabBarView(
              physics: const NeverScrollableScrollPhysics(),
              controller: tabController,
              children: widgets,
            ),
          ),
        ),
      );
    }

    final toolbarRow = ReadableWidth(
      alignment: Alignment.center,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: '上一页',
            icon: Icon(AppIcons.chevronLeft(context)),
            onPressed: hasPrevious
                ? () => goToPage(tabController.index - 1)
                : null,
          ),
          Tooltip(
            message: '跳转页码',
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: Size(48, isApple ? 44 : 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: openPageSelector,
              child: Text(
                "$effectiveCurrentPage/$effectiveMaxPage",
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '下一页',
            icon: Icon(AppIcons.chevronRight(context)),
            onPressed: hasNext ? () => goToPage(tabController.index + 1) : null,
          ),
          const Spacer(flex: 1),
          _TopicFavouriteButton(tid: tid, isMacDesktop: false),
          const SizedBox(width: 4),
          isApple
              ? IconButton(
                  tooltip: '回复',
                  color: Theme.of(context).colorScheme.primary,
                  icon: Icon(AppIcons.reply(context)),
                  onPressed: openReply,
                )
              : IconButton.filledTonal(
                  tooltip: '回复',
                  icon: const Icon(Icons.chat_bubble_outline),
                  onPressed: openReply,
                ),
        ],
      ),
    );

    return AppScaffold(
      embedded: embedded,
      title: Text(code_utils.unescapeHtml(displaySubject ?? "")),
      actions: [
        moreActionWidget,
        if (embedded && onClose != null)
          IconButton(
            tooltip: '关闭',
            icon: Icon(AppIcons.close(context)),
            onPressed: onClose,
          ),
      ],
      body: TabBarView(
        physics: swipeEnabled
            ? const PageScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        controller: tabController,
        children: widgets,
      ),
      bottomNavigationBar: _buildTopicBottomBar(
        context,
        isApple: isApple,
        child: toolbarRow,
      ),
    );
  }

  void _onMenuSelected(TopicDetailMenuAction action) {
    final url = topicWebUrl(tid);
    switch (action) {
      case TopicDetailMenuAction.toggleTheme:
        return;
      case TopicDetailMenuAction.copyLink:
        Clipboard.setData(ClipboardData(text: url))
            .then((_) => AppToast.success('已复制帖子链接'));
      case TopicDetailMenuAction.openInBrowser:
        openInExternalBrowser(Uri.parse(url)).then((opened) {
          if (!opened) AppToast.error('无法打开浏览器');
        }, onError: (Object e) => AppToast.error('无法打开浏览器'));
    }
  }
}

Widget _buildTopicMoreMenuButton(
  BuildContext context,
  WidgetRef ref, {
  required bool isDark,
  required bool isApple,
  required String copyLabel,
  required ValueChanged<TopicDetailMenuAction> onSelected,
}) {
  return AppMoreMenuButton<TopicDetailMenuAction>(
    tooltip: '更多',
    actions: [
      AppMenuAction(
        value: TopicDetailMenuAction.toggleTheme,
        label: isDark ? '切换到日间模式' : '切换到夜间模式',
        icon: isDark ? AppIcons.lightMode(context) : AppIcons.darkMode(context),
      ),
      AppMenuAction(
        value: TopicDetailMenuAction.copyLink,
        label: copyLabel,
        icon: isApple ? CupertinoIcons.link : Icons.link,
      ),
      AppMenuAction(
        value: TopicDetailMenuAction.openInBrowser,
        label: '在浏览器中打开',
        icon: isApple ? CupertinoIcons.compass : Icons.open_in_browser,
      ),
    ],
    onSelected: onSelected,
  );
}

Widget _buildTopicBottomBar(
  BuildContext context, {
  required bool isApple,
  required Widget child,
  double appleHorizontalPadding = 12,
}) {
  if (!isApple) {
    return BottomAppBar(child: child);
  }
  return LiquidGlassSurface(
    variant: LiquidGlassVariant.bar,
    borderRadius: BorderRadius.zero,
    showShadow: false,
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant
                .withValues(alpha: 0.65),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: appleHorizontalPadding),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// 帖子详情页的 `onlyPost` 单条回复视图（复用 [TopicDetailPage] 壳层、菜单与底栏样式）。
class _TopicOnlyPostBody extends HookConsumerWidget {
  const _TopicOnlyPostBody({
    required this.pid,
    this.tid,
    this.fid,
    this.subject,
    this.embedded = false,
    this.onClose,
    this.onEnterTopicInPlace,
  });

  final int pid;
  final int? tid;
  final int? fid;
  final String? subject;
  final bool embedded;
  final VoidCallback? onClose;

  /// 双栏内嵌模式下原地切入完整主题定位流程的回调；为空时通过路由压栈进入完整主题。
  final VoidCallback? onEnterTopicInPlace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void loadReply() {
      ref
          .read(topicReplyProvider(pid).notifier)
          .load()
          .catchError((_) => const TopicReplyState());
    }

    usePostFrameEffect(loadReply, [pid]);

    final state = ref.watch(topicReplyProvider(pid));
    final reply = _resolveReply(state);
    final resolvedTopic = state.topic;
    final resolvedTid = (tid != null && tid! > 0)
        ? tid
        : ((resolvedTopic?.tid ?? 0) > 0
              ? resolvedTopic!.tid
              : ((reply?.tid ?? 0) > 0 ? reply!.tid : null));
    final resolvedFid = fid ?? resolvedTopic?.fid ?? reply?.fid;
    final rawSubject = (subject != null && subject!.trim().isNotEmpty)
        ? subject
        : resolvedTopic?.subject;
    final displaySubject = code_utils.unescapeHtml(rawSubject ?? '').trim();
    final appBarTitle = displaySubject.isNotEmpty ? displaySubject : '单条回复';

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    void enterTopic() {
      if (resolvedTid == null) return;
      if (onEnterTopicInPlace != null) {
        onEnterTopicInPlace!();
        return;
      }
      Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
        'tid': '$resolvedTid',
        if (resolvedFid != null) 'fid': '$resolvedFid',
        if (rawSubject != null && rawSubject.isNotEmpty) 'subject': rawSubject,
        'pid': '$pid',
      });
    }

    String buildShareUrl() {
      if (resolvedTid != null && resolvedTid > 0) {
        return replyWebUrl(tid: resolvedTid, pid: pid);
      }
      return 'https://${Data().domain}/read.php?pid=$pid';
    }

    void handleMenuSelected(TopicDetailMenuAction action) {
      switch (action) {
        case TopicDetailMenuAction.toggleTheme:
          ref
              .read(themeProvider.notifier)
              .update(
                context,
                isDark ? AdaptiveThemeMode.light : AdaptiveThemeMode.dark,
              );
        case TopicDetailMenuAction.copyLink:
          Clipboard.setData(ClipboardData(text: buildShareUrl()))
              .then((_) => AppToast.success('已复制回复链接'));
        case TopicDetailMenuAction.openInBrowser:
          openInExternalBrowser(Uri.parse(buildShareUrl())).then((opened) {
            if (!opened) AppToast.error('无法打开浏览器');
          }, onError: (Object e) => AppToast.error('无法打开浏览器'));
      }
    }

    final moreActionWidget = _buildTopicMoreMenuButton(
      context,
      ref,
      isDark: isDark,
      isApple: isApple,
      copyLabel: '复制回复链接',
      onSelected: handleMenuSelected,
    );

    final body = _buildBody(
      context,
      state: state,
      reply: reply,
      resolvedTid: resolvedTid,
      resolvedFid: resolvedFid,
      displaySubject: displaySubject,
      onRetry: loadReply,
    );

    if (isMacDesktop) {
      return CallbackShortcuts(
        bindings: {
          if (embedded && onClose != null)
            const SingleActivator(LogicalKeyboardKey.escape): onClose!,
        },
        child: Focus(
          autofocus: true,
          child: AppScaffold(
            embedded: embedded,
            title: Text(appBarTitle),
            actions: [
              if (resolvedTid != null)
                TextButton.icon(
                  key: const ValueKey('topic_only_post_enter_topic'),
                  onPressed: enterTopic,
                  icon: Icon(
                    isApple ? CupertinoIcons.doc_text : Icons.article_outlined,
                    size: 16,
                  ),
                  label: const Text('进入主题'),
                ),
              moreActionWidget,
              if (embedded && onClose != null)
                IconButton(
                  tooltip: '关闭',
                  icon: Icon(AppIcons.close(context)),
                  onPressed: onClose,
                ),
            ],
            body: body,
          ),
        ),
      );
    }

    Widget? bottomBar;
    if (resolvedTid != null) {
      final barRow = ReadableWidth(
        alignment: Alignment.center,
        child: Row(
          children: [
            Icon(
              isApple ? CupertinoIcons.bubble_left : Icons.chat_bubble_outline,
              size: 16,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              '单条回复',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            if (isApple)
              TextButton.icon(
                key: const ValueKey('topic_only_post_enter_topic'),
                onPressed: enterTopic,
                icon: const Icon(CupertinoIcons.doc_text, size: 17),
                label: const Text('进入主题'),
              )
            else
              FilledButton.tonalIcon(
                key: const ValueKey('topic_only_post_enter_topic'),
                onPressed: enterTopic,
                icon: const Icon(Icons.article_outlined, size: 18),
                label: const Text('进入主题'),
              ),
          ],
        ),
      );
      bottomBar = _buildTopicBottomBar(
        context,
        isApple: isApple,
        appleHorizontalPadding: 16,
        child: barRow,
      );
    }

    return AppScaffold(
      embedded: embedded,
      title: Text(appBarTitle),
      actions: [
        moreActionWidget,
        if (embedded && onClose != null)
          IconButton(
            tooltip: '关闭',
            icon: Icon(AppIcons.close(context)),
            onPressed: onClose,
          ),
      ],
      body: body,
      bottomNavigationBar: bottomBar,
    );
  }

  Reply? _resolveReply(TopicReplyState state) {
    if (state.replyList.isEmpty) return null;
    for (final item in state.replyList) {
      if (item.pid == pid) return item;
    }
    return state.replyList.first;
  }

  Widget _buildBody(
    BuildContext context, {
    required TopicReplyState state,
    required Reply? reply,
    required int? resolvedTid,
    required int? resolvedFid,
    required String displaySubject,
    required VoidCallback onRetry,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (reply != null) {
      final user = _findUser(state, reply.authorId) ?? User();
      final group = _findGroup(state, user);
      final medalList = _findMedals(state, user);
      final commentUserList = _findCommentUsers(state, reply);
      final isTopicAuthor = _isTopicAuthor(state, reply);

      return SingleChildScrollView(
        child: ReadableWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (displaySubject.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Dimen.spacingL,
                    Dimen.spacingM,
                    Dimen.spacingL,
                    Dimen.spacingS,
                  ),
                  child: Text(
                    displaySubject,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 0.5,
                  color: colorScheme.outlineVariant,
                ),
              ],
              TopicReplyItemWidget(
                reply: reply,
                topicTid: resolvedTid,
                topicFid: resolvedFid,
                user: user,
                group: group,
                medalList: medalList,
                userList: commentUserList,
                isTopicAuthor: isTopicAuthor,
                hideFloorNumber: true,
              ),
            ],
          ),
        ),
      );
    }

    if (state.error != null) {
      return _buildMessageState(context, message: '加载回复失败', onRetry: onRetry);
    }

    if (state.isLoading || !state.hasLoaded) {
      return const Center(child: AppActivityIndicator());
    }

    return _buildMessageState(context, message: '未找到该楼层内容', onRetry: onRetry);
  }

  Widget _buildMessageState(
    BuildContext context, {
    required String message,
    required VoidCallback? onRetry,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.resolve(context, Icons.cloud_off_outlined),
              size: 36,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              TextButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ],
        ),
      ),
    );
  }

  bool _isTopicAuthor(TopicReplyState state, Reply reply) {
    final topicAuthor = state.topic?.authorId?.toString() ?? '';
    if (topicAuthor.isEmpty || topicAuthor == '0') return false;
    return topicAuthor == reply.authorId?.toString();
  }

  User? _findUser(TopicReplyState state, int? uid) {
    for (final user in state.userList) {
      if (user.uid == uid) return user;
    }
    return null;
  }

  Group? _findGroup(TopicReplyState state, User user) {
    if (user.memberId == null) return null;
    for (final g in state.groupSet) {
      if (g.id == user.memberId) return g;
    }
    return null;
  }

  List<Medal> _findMedals(TopicReplyState state, User user) {
    final medalIds = user.medal;
    if (medalIds == null || medalIds.isEmpty) return const [];
    final result = <Medal>[];
    for (final id in medalIds.split(',')) {
      for (final m in state.medalSet) {
        if (id == m.id.toString()) {
          result.add(m);
          break;
        }
      }
    }
    return result;
  }

  List<User> _findCommentUsers(TopicReplyState state, Reply reply) {
    if (reply.commentList.isEmpty) return const [];
    final result = <User>[];
    for (final comment in reply.commentList) {
      final found = _findUser(state, comment.authorId);
      if (found != null) result.add(found);
    }
    return result;
  }
}

/// 独立订阅 [topicFavouriteProvider] 的收藏按钮，避免点击收藏触发整页重建。
class _TopicFavouriteButton extends ConsumerWidget {
  const _TopicFavouriteButton({required this.tid, required this.isMacDesktop});

  final int tid;
  final bool isMacDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favouriteState = ref.watch(topicFavouriteProvider(tid));
    final favourited = favouriteState.favourite == FavouriteStatus.favourited;
    final primaryColor = Theme.of(context).colorScheme.primary;

    void onPressed() {
      ref
          .read(topicFavouriteProvider(tid).notifier)
          .toggleFavourite()
          .then((message) {
            AppHaptics.selectionChanged();
            if (message != null) AppToast.success(message);
          })
          .catchError((e) {
            AppToast.error(e);
          });
    }

    if (isMacDesktop) {
      return IconButton(
        tooltip: favourited ? '取消收藏' : '收藏',
        icon: Icon(
          AppIcons.favorite(context, filled: favourited),
          color: favourited ? primaryColor : null,
        ),
        onPressed: favouriteState.favouriteBusy ? null : onPressed,
      );
    }

    return IconButton(
      tooltip: favourited ? '取消收藏' : '收藏',
      isSelected: favourited,
      icon: Icon(AppIcons.favorite(context)),
      selectedIcon: Icon(
        AppIcons.favorite(context, filled: true),
        color: primaryColor,
      ),
      onPressed: favouriteState.favouriteBusy ? null : onPressed,
    );
  }
}
