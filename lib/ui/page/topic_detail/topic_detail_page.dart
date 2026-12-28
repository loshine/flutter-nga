import 'dart:async';
import 'dart:math' as math;

import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:collection/collection.dart' show IterableExtension;
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_reading_progress.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_metadata_resolver.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_page_select_dialog.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_single_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/favourite_folder_picker.dart';
import 'package:flutter_nga/ui/widget/inline_audio_dock.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_pill.dart';
import 'package:flutter_nga/ui/widget/nga_audio_card.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/material_tab_controller_hook.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';

/// `TabBarView` 中最多同时保持挂载的 `TopicSinglePage` 页数（当前页 + 最近邻近页）。
/// 超出窗口的历史页退回轻量占位；若仍在 [TopicDetailNotifier.maxRetainedPages] 内，
/// 切回时可复用内存数据，无需重新请求网络。
@visibleForTesting
const int maxMountedTopicPages = 3;

/// 将新访问的 [pageIndex] 记录到保序挂载集合末尾；当 [prune] 为 true 时按 LRU
/// 裁剪到 [maxMounted] 页（始终保留 [pageIndex] 与 [keepIndex]，并丢弃超出 [length] 的越界页）。
@visibleForTesting
Set<int> updateMountedTopicPages(
  Set<int> current, {
  required int pageIndex,
  required int length,
  int? keepIndex,
  bool prune = true,
  int maxMounted = maxMountedTopicPages,
}) {
  final next = <int>{};
  for (final index in current) {
    if (index >= 0 && index < length && index != pageIndex) {
      next.add(index);
    }
  }
  if (pageIndex >= 0 && pageIndex < length) {
    next.add(pageIndex);
  }
  if (keepIndex != null && keepIndex >= 0 && keepIndex < length) {
    next.add(keepIndex);
  }
  if (!prune) return next;
  while (next.length > maxMounted) {
    final victim = next.firstWhereOrNull(
      (candidate) => candidate != pageIndex && candidate != keepIndex,
    );
    if (victim == null) break;
    next.remove(victim);
  }
  return next;
}

/// 维护 `TabBarView` 已挂载页的 LRU 顺序，仅当实际挂载集合成员变化时通知重建，
/// 避免在已挂载窗口内来回切页时因纯顺序更新触发整页重建。
class _MountedPagesWindow extends ChangeNotifier {
  _MountedPagesWindow(int initialIndex) : _pages = {initialIndex};

  Set<int> _pages;

  bool contains(int index) => _pages.contains(index);

  void update({
    required int pageIndex,
    required int length,
    int? keepIndex,
    bool prune = true,
  }) {
    final next = updateMountedTopicPages(
      _pages,
      pageIndex: pageIndex,
      length: length,
      keepIndex: keepIndex,
      prune: prune,
    );
    final membershipChanged =
        next.length != _pages.length || !_pages.containsAll(next);
    _pages = next;
    if (membershipChanged) {
      notifyListeners();
    }
  }
}

/// 帖子详情 AppBar 溢出菜单
enum TopicDetailMenuAction {
  pickFavouriteFolder('收藏到'),
  toggleTheme('切换外观'),
  copyTitle('复制标题'),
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
    this.favouriteFolderId,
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

  /// 从收藏列表进入时传入帖子所在的收藏夹 id，使收藏按钮初始即呈现「取消收藏」。
  final int? favouriteFolderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalizedPid =
        (initialPid != null && initialPid! > 0 && authorid == null)
        ? initialPid
        : null;
    final audioNotifier = ref.read(inlineAudioPlayerProvider.notifier);
    final videoNotifier = ref.read(inlineVideoPlaybackProvider.notifier);
    useEffect(() {
      return () {
        audioNotifier.scheduleStop();
        videoNotifier.schedulePauseAll();
      };
    }, [tid ?? normalizedPid]);
    final showingOnlyPost = useState(onlyPost && normalizedPid != null);
    useEffect(() {
      showingOnlyPost.value = onlyPost && normalizedPid != null;
      return null;
    }, [onlyPost, tid, normalizedPid]);

    final isOnlyPostActive = showingOnlyPost.value && normalizedPid != null;
    final hasExplicitPage = initialPage != null && initialPage! > 0;
    final needsLocate =
        !isOnlyPostActive && normalizedPid != null && !hasExplicitPage;

    final readingResumeMode = ref.watch(
      interfaceSettingsProvider.select((s) => s.readingResumeMode),
    );
    final canResumeReading =
        !isOnlyPostActive &&
        authorid == null &&
        !hasExplicitPage &&
        normalizedPid == null &&
        tid != null &&
        tid! > 0;
    final needsResumeSnapshot =
        canResumeReading && readingResumeMode != ReadingResumeMode.off;

    // 每个 tid 仅冻结一次初始续读快照，后续阅读过程中实时保存的新进度不会反向触发重新定位。
    final resumeSnapshot =
        useState<({int tid, bool loaded, TopicReadingProgress? progress})?>(
          null,
        );
    final syncSnapshotRef =
        useRef<({int tid, TopicReadingProgress? progress})?>(null);
    if (needsResumeSnapshot &&
        resumeSnapshot.value?.tid != tid &&
        syncSnapshotRef.value?.tid != tid) {
      final cached = ref.read(readingProgressProvider)[tid!];
      if (cached != null) {
        syncSnapshotRef.value = (tid: tid!, progress: cached);
      }
    } else if (!needsResumeSnapshot) {
      syncSnapshotRef.value = null;
    }

    final hasSyncSnapshot =
        needsResumeSnapshot && syncSnapshotRef.value?.tid == tid;
    final hasAsyncSnapshot =
        needsResumeSnapshot &&
        resumeSnapshot.value?.tid == tid &&
        resumeSnapshot.value!.loaded;

    useEffect(() {
      if (!needsResumeSnapshot || hasSyncSnapshot) return null;
      var cancelled = false;
      final targetTid = tid!;
      ref.read(readingProgressProvider.notifier).loadProgress(targetTid).then((
        progress,
      ) {
        if (!cancelled) {
          resumeSnapshot.value = (
            tid: targetTid,
            loaded: true,
            progress: progress,
          );
        }
      });
      return () {
        cancelled = true;
      };
    }, [tid, needsResumeSnapshot, hasSyncSnapshot]);

    final resolvedResumeProgress = hasSyncSnapshot
        ? syncSnapshotRef.value!.progress
        : (hasAsyncSnapshot ? resumeSnapshot.value!.progress : null);

    final retryTick = useState(0);
    final located = useState<({int tid, int page, int? targetPid})?>(null);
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

        void applyLocateFailure({
          required String fallbackToast,
          required String errorMessage,
        }) {
          if (tid != null) {
            AppToast.info(fallbackToast);
            located.value = (tid: tid!, page: 1, targetPid: null);
            locateSeq.value++;
          } else {
            located.value = null;
            locateError.value = errorMessage;
          }
          locating.value = false;
        }

        () async {
          try {
            final result = await ref
                .read(topicRepositoryProvider)
                .locateReplyPage(normalizedPid);
            if (cancelled) return;
            if (result != null) {
              located.value = (
                tid: tid ?? result.tid,
                page: result.page,
                targetPid: normalizedPid,
              );
              locateSeq.value++;
              locating.value = false;
              return;
            }
            applyLocateFailure(
              fallbackToast: '未找到该回复，已打开主题首页',
              errorMessage: '未找到该回复所在的主题',
            );
          } catch (_) {
            if (cancelled) return;
            applyLocateFailure(
              fallbackToast: '定位回复失败，已打开主题首页',
              errorMessage: '定位回复失败，请稍后重试',
            );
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
            ? () {
                locating.value = true;
                locateError.value = null;
                showingOnlyPost.value = false;
              }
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
      int? effectiveInitialPage = initialPage;
      TopicFloorTarget? effectiveInitialTarget = normalizedPid != null
          ? (pid: normalizedPid, lou: null)
          : null;
      var effectiveLocateSeq = 0;
      var isResumeTarget = false;

      if (canResumeReading && readingResumeMode == ReadingResumeMode.auto) {
        if (!hasSyncSnapshot && !hasAsyncSnapshot) {
          return _buildLocateStatusScaffold(
            context,
            body: const Center(child: AppActivityIndicator()),
          );
        }
        final resolvedResume = resolvedResumeProgress;
        if (resolvedResume != null && resolvedResume.hasResumablePosition) {
          effectiveInitialPage = resolvedResume.page;
          effectiveInitialTarget = (
            pid: resolvedResume.pid,
            lou: resolvedResume.lou,
          );
          effectiveLocateSeq = 1;
          isResumeTarget = true;
        }
      }

      return _TopicDetailBody(
        tid: tid!,
        fid: fid,
        subject: subject,
        authorid: authorid,
        initialPage: effectiveInitialPage,
        initialTarget: effectiveInitialTarget,
        reportInitialTarget: isResumeTarget,
        locateSeq: effectiveLocateSeq,
        enableResumePrompt:
            canResumeReading && readingResumeMode == ReadingResumeMode.prompt,
        initialResumeProgress:
            canResumeReading && readingResumeMode == ReadingResumeMode.prompt
            ? resolvedResumeProgress
            : null,
        embedded: embedded,
        onClose: onClose,
        favouriteFolderId: favouriteFolderId,
      );
    }

    final resolved = located.value;
    // 首次带 pid 进入且尚未定位出目标页：先展示定位中占位，避免提前请求第 1 页。
    final waitingFirstLocate =
        resolved == null || (tid != null && resolved.tid != tid);
    if (waitingFirstLocate) {
      if (locating.value || locateError.value == null) {
        return _buildLocatingScaffold(context);
      }
      return _buildLocateFallbackScaffold(
        context,
        message: locateError.value ?? '未找到该回复所在的主题',
        onRetry: () {
          locating.value = true;
          locateError.value = null;
          retryTick.value++;
        },
      );
    }

    return _TopicDetailBody(
      tid: resolved.tid,
      fid: fid,
      subject: subject,
      authorid: authorid,
      initialPage: resolved.page,
      initialTarget: resolved.targetPid != null
          ? (pid: resolved.targetPid, lou: null)
          : null,
      locateSeq: locateSeq.value,
      enableResumePrompt: false,
      initialResumeProgress: null,
      embedded: embedded,
      onClose: onClose,
      favouriteFolderId: favouriteFolderId,
    );
  }

  Widget _buildLocateStatusScaffold(
    BuildContext context, {
    required Widget body,
  }) {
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
      body: body,
    );
  }

  Widget _buildLocatingScaffold(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return _buildLocateStatusScaffold(
      context,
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
    return _buildLocateStatusScaffold(
      context,
      body: _buildTopicMessageState(
        context,
        message: message,
        onRetry: onRetry,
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
    this.initialTarget,
    this.reportInitialTarget = false,
    this.locateSeq = 0,
    this.enableResumePrompt = false,
    this.initialResumeProgress,
    this.embedded = false,
    this.onClose,
    this.favouriteFolderId,
  });

  final int tid;
  final int? fid;
  final String? subject;
  final int? authorid;
  final int? initialPage;
  final TopicFloorTarget? initialTarget;

  /// 定位到 [initialTarget] 后是否立即写入阅读进度：仅自动续读为 `true`；
  /// 书签、回复链接等外部入口需等用户滚动或翻页后再记录，避免覆盖原进度。
  final bool reportInitialTarget;
  final int locateSeq;
  final bool enableResumePrompt;
  final TopicReadingProgress? initialResumeProgress;
  final bool embedded;
  final VoidCallback? onClose;
  final int? favouriteFolderId;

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

    final target = initialTarget;
    final ({int page, TopicFloorTarget target, bool report})?
    initialPendingTarget = target != null && target.isValid
        ? (
            page: requestedInitialPage ?? 1,
            target: target,
            report: reportInitialTarget,
          )
        : null;
    final pendingTarget = useState(initialPendingTarget);

    useEffect(() {
      pendingTarget.value = initialPendingTarget;
      return null;
    }, [tid, initialTarget, requestedInitialPage, locateSeq]);

    // 本次进帖后已续读或翻页离开过第 1 页的 tid；在此之前，第 1 页的滚动不覆盖已有深页进度。
    final leftFirstPageTid = useRef<int?>(null);

    final resumePromptDismissed = useState(false);
    final resumeAutoHideTimer = useRef<Timer?>(null);

    void dismissResumePrompt() {
      resumeAutoHideTimer.value?.cancel();
      resumeAutoHideTimer.value = null;
      if (!resumePromptDismissed.value) {
        resumePromptDismissed.value = true;
      }
    }

    useEffect(() {
      resumeAutoHideTimer.value?.cancel();
      resumeAutoHideTimer.value = null;
      resumePromptDismissed.value = false;
      return () {
        resumeAutoHideTimer.value?.cancel();
        resumeAutoHideTimer.value = null;
      };
    }, [tid, enableResumePrompt, authorid]);

    final visibleResumeProgress =
        enableResumePrompt &&
            authorid == null &&
            !resumePromptDismissed.value &&
            state.currentPage == 1 &&
            initialResumeProgress != null &&
            initialResumeProgress!.hasResumablePosition
        ? initialResumeProgress
        : null;

    final firstPageHasData =
        visibleResumeProgress != null &&
        ref.watch(
          topicSinglePageProvider((tid: tid, page: 1, authorid: authorid))
              .select((s) => s.replyList.isNotEmpty),
        );

    // 仅在首屏正文可阅读后开始自动收起倒计时，避免弱网加载期间提示条已提前消失。
    useEffect(() {
      resumeAutoHideTimer.value?.cancel();
      resumeAutoHideTimer.value = null;
      if (visibleResumeProgress == null || !firstPageHasData) return null;
      resumeAutoHideTimer.value = Timer(const Duration(seconds: 8), () {
        if (context.mounted) {
          resumePromptDismissed.value = true;
        }
      });
      return () {
        resumeAutoHideTimer.value?.cancel();
        resumeAutoHideTimer.value = null;
      };
    }, [visibleResumeProgress, firstPageHasData]);

    usePostFrameEffect(() {
      final folderId = favouriteFolderId;
      if (folderId != null) {
        ref
            .read(topicFavouriteProvider(tid).notifier)
            .markKnownFavourited(folderId);
      }
    }, [tid, favouriteFolderId]);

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

    // 仅挂载最近访问的窗口页（滑动窗口上限 maxMountedTopicPages），长楼翻页时回收远端旧页视图。
    final mountedPages = useMemoized(() => _MountedPagesWindow(initialIndex), [
      providerKey,
    ]);
    useEffect(() => mountedPages.dispose, [mountedPages]);
    useListenable(mountedPages);

    void mountPage(
      int pageIndex, {
      int? pageLength,
      int? keepIndex,
      bool prune = true,
    }) {
      mountedPages.update(
        pageIndex: pageIndex,
        length: pageLength ?? length,
        keepIndex: keepIndex,
        prune: prune,
      );
    }

    useEffect(() {
      notifier.retainPage(initialIndex + 1);
      return null;
    }, [providerKey]);

    usePostFrameEffect(() {
      if (pendingInitialPage == null) return;
      appliedInitialRequest.value = currentInitialRequest;
      notifier.openInitialPage(pendingInitialPage);
      final targetIndex = pendingInitialPage - 1;
      mountPage(targetIndex);
      if (targetIndex < tabController.length &&
          tabController.index != targetIndex) {
        tabController.index = targetIndex;
      }
    }, [providerKey, requestedInitialPage, locateSeq]);

    useEffect(() {
      // Drop indices that no longer exist after maxPage shrinks/grows rebuild.
      mountPage(tabController.index);
      return null;
    }, [providerKey, length]);

    useEffect(() {
      void listener() {
        if (tabController.indexIsChanging) return;
        final index = tabController.index;
        final nextPage = index + 1;
        mountPage(index, pageLength: tabController.length);
        notifier.setCurrentPage(nextPage);
        if (nextPage > 1) {
          dismissResumePrompt();
        }
      }

      tabController.addListener(listener);
      return () => tabController.removeListener(listener);
    }, [tabController]);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final audioDock = useInlineAudioDock(ref, keys: [providerKey]);
    final swipeEnabled =
        !isMacDesktop &&
        ref.watch(
          interfaceSettingsProvider.select((s) => s.swipePageTurnEnabled),
        );
    final pullUpAutoNextPage = ref.watch(
      interfaceSettingsProvider.select((s) => s.pullUpAutoNextPage),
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
        if (target != null && !mountedPages.contains(target)) {
          mountPage(
            target,
            pageLength: tabController.length,
            keepIndex: current,
            prune: false,
          );
          notifier.retainPage(target + 1);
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
    final resolvedTitle = code_utils.unescapeHtml(displaySubject ?? '');

    void goToPage(int target) {
      final latestMax = ref.read(topicDetailProvider(providerKey)).maxPage;
      final safeMax = latestMax < 1 ? 1 : latestMax;
      if (target < 0 || target >= safeMax) return;
      if (target > 0) {
        dismissResumePrompt();
      }
      final isTransitioning =
          target < tabController.length && tabController.index != target;
      mountPage(
        target,
        pageLength: math.max(length, safeMax),
        keepIndex: isTransitioning ? tabController.index : null,
        prune: !isTransitioning,
      );
      // 立即同步目标页码，避免 300ms 动画期间或同帧 maxPage 扩页重建 TabController 时弹回旧页。
      notifier.setCurrentPage(target + 1);
      if (target < tabController.length) {
        tabController.animateTo(target);
      }
    }

    void jumpToPageAndFloor(int targetPage, {int? pid, int? lou}) {
      if (targetPage < 1) return;
      dismissResumePrompt();
      final latestMax = ref.read(topicDetailProvider(providerKey)).maxPage;
      final TopicFloorTarget floorTarget = (pid: pid, lou: lou);
      if (floorTarget.isValid) {
        pendingTarget.value = (
          page: targetPage,
          target: floorTarget,
          report: true,
        );
      }
      if (targetPage > latestMax) {
        notifier.openInitialPage(targetPage);
        mountPage(targetPage - 1, pageLength: targetPage);
        return;
      }
      goToPage(targetPage - 1);
    }

    void jumpToFloor(int lou) {
      if (lou < 0) return;
      final detail = ref.read(topicDetailProvider(providerKey));
      final safeMax = detail.maxPage < 1 ? 1 : detail.maxPage;
      final pageRows = detail.replyPageRows > 0 ? detail.replyPageRows : 20;
      final targetPage = ((lou ~/ pageRows) + 1).clamp(1, safeMax);
      jumpToPageAndFloor(targetPage, lou: lou);
    }

    void locateAudio() => audioDock.locate(
      jumpToFloor: (floor) {
        final page = floor.page;
        final lou = floor.lou;
        if (page != null) {
          jumpToPageAndFloor(page, pid: floor.pid, lou: lou);
        } else if (lou != null) {
          jumpToFloor(lou);
        }
      },
    );

    final handleVisibleFloorChanged = authorid == null
        ? (int reportedPage, int? lou, int? pid) {
            if (reportedPage > 1) leftFirstPageTid.value = tid;
            ref
                .read(readingProgressProvider.notifier)
                .saveProgress(
                  tid: tid,
                  page: reportedPage,
                  lou: lou,
                  pid: pid,
                  keepDeeperPage: leftFirstPageTid.value != tid,
                );
          }
        : null;

    final widgets = <Widget>[
      for (var i = 0; i < length; i++)
        if (mountedPages.contains(i))
          TopicSinglePage(
            key: ValueKey(
              'topic-$tid-author-${authorid ?? 'all'}-page-${i + 1}',
            ),
            tid: tid,
            page: i + 1,
            authorid: authorid,
            targetFloor: pendingTarget.value?.page == i + 1
                ? pendingTarget.value!.target
                : null,
            reportTargetFloor: pendingTarget.value?.report ?? true,
            onTargetFloorHandled: () {
              if (pendingTarget.value?.page == i + 1) {
                pendingTarget.value = null;
              }
            },
            onJumpToFloor: jumpToFloor,
            onJumpToPage: pullUpAutoNextPage
                ? (targetPage) => goToPage(targetPage - 1)
                : null,
            onVisibleFloorChanged: handleVisibleFloorChanged,
            onUserScrollStart:
                enableResumePrompt && !resumePromptDismissed.value
                ? dismissResumePrompt
                : null,
          )
        else
          const SizedBox.shrink(),
    ];

    Widget wrapWithResumeBanner(Widget content, {required double bottomInset}) {
      final progress = visibleResumeProgress;
      return Stack(
        children: [
          content,
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomInset,
            child: IgnorePointer(
              ignoring: progress == null,
              child: AnimatedSwitcher(
                duration: Motion.resolveDuration(
                  context,
                  Motion.expressiveFastEffectsDuration,
                ),
                switchInCurve: Motion.expressiveFastEffectsCurve,
                switchOutCurve: Motion.expressiveFastEffectsCurve,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.25),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: progress == null
                    ? const SizedBox.shrink(key: ValueKey('resume_empty'))
                    : _ReadingResumeBanner(
                        key: ValueKey(
                          'resume_${progress.tid}_${progress.page}',
                        ),
                        progress: progress,
                        onResume: () => jumpToPageAndFloor(
                          progress.page,
                          pid: progress.pid,
                          lou: progress.lou,
                        ),
                        onDismiss: dismissResumePrompt,
                      ),
              ),
            ),
          ),
        ],
      );
    }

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

    // 首次加载完成前总页数未知，弹窗参数又是打开时的快照，此时禁用跳转。
    final onOpenPageSelector = state.topic == null ? null : openPageSelector;
    final pageLabelColor = onOpenPageSelector == null
        ? Theme.of(context).disabledColor
        : Theme.of(context).colorScheme.onSurface;

    Future<void> openReply() async {
      if (fid == null && state.topic == null) return;
      await Routes.navigateTo(
        context,
        "${Routes.TOPIC_PUBLISH}?tid=$tid&fid=${fid ?? state.topic!.fid}",
      );
    }

    final menuToken = useMemoized(Object.new);
    final canReply = fid != null || state.topic != null;
    final canCloseEmbedded = embedded && onClose != null;
    final canJump = onOpenPageSelector != null;
    final menuReplyRef = useRef<VoidCallback?>(null);
    final menuCloseRef = useRef<VoidCallback?>(null);
    final menuRefreshRef = useRef<VoidCallback?>(null);
    final menuPrevRef = useRef<VoidCallback?>(null);
    final menuNextRef = useRef<VoidCallback?>(null);
    final menuJumpRef = useRef<VoidCallback?>(null);
    menuReplyRef.value = canReply ? openReply : null;
    menuCloseRef.value = canCloseEmbedded ? onClose : null;
    menuRefreshRef.value = () {
      unawaited(
        ref
            .read(
              topicSinglePageProvider((
                tid: tid,
                page: effectiveCurrentPage,
                authorid: authorid,
              )).notifier,
            )
            .refresh()
            .catchError((err) {
              if (context.mounted) AppToast.error(err);
              return TopicSinglePageState.initial();
            }),
      );
    };
    menuPrevRef.value = hasPrevious
        ? () => goToPage(tabController.index - 1)
        : null;
    menuNextRef.value = hasNext
        ? () => goToPage(tabController.index + 1)
        : null;
    menuJumpRef.value = onOpenPageSelector;

    final currentRoute = ModalRoute.of(context);
    useEffect(
      () {
        final menuCommands = ref.read(macMenuCommandControllerProvider);
        if (!isMacDesktop) {
          menuCommands.clearTopicDetail(menuToken);
          return null;
        }
        menuCommands.setTopicDetail(
          menuToken,
          MacTopicDetailMenuSlot(
            onReply: canReply ? () => menuReplyRef.value?.call() : null,
            onClose: canCloseEmbedded ? () => menuCloseRef.value?.call() : null,
            onRefresh: () => menuRefreshRef.value?.call(),
            onPrevPage: hasPrevious ? () => menuPrevRef.value?.call() : null,
            onNextPage: hasNext ? () => menuNextRef.value?.call() : null,
            onJumpPage: canJump ? () => menuJumpRef.value?.call() : null,
            isActive: () => currentRoute?.isCurrent ?? true,
          ),
        );
        return null;
      },
      [
        isMacDesktop,
        canReply,
        canCloseEmbedded,
        hasPrevious,
        hasNext,
        canJump,
        currentRoute,
      ],
    );
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      return () => menuCommands.clearTopicDetail(menuToken);
    }, const []);

    final moreActionWidget = _buildTopicMoreMenuButton(
      context,
      ref,
      favouriteTid: tid,
      isDark: isDark,
      isApple: isApple,
      title: resolvedTitle,
      copyLabel: '复制帖子链接',
      resolveUrl: () => topicWebUrl(tid),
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
          ): ?onOpenPageSelector,
          if (embedded && onClose != null)
            const SingleActivator(LogicalKeyboardKey.escape): onClose!,
        },
        child: Focus(
          autofocus: true,
          child: AppScaffold(
            embedded: embedded,
            extendBodyBehindAppBar: true,
            notificationPredicate: AppScaffold.nestedVerticalScrollPredicate,
            scrollEdgeKey: tabController.index,
            title: Text(resolvedTitle),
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
                        onTap: onOpenPageSelector,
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
                              color: pageLabelColor,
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
            body: wrapWithResumeBanner(
              InlineAudioDockScope(
                dock: audioDock,
                child: TabBarView(
                  physics: const NeverScrollableScrollPhysics(),
                  controller: tabController,
                  children: widgets,
                ),
              ),
              bottomInset: 16,
            ),
            bottomNavigationBar: _MacAudioDock(
              dock: audioDock,
              onLocate: locateAudio,
            ),
          ),
        ),
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pageJumpButton = Tooltip(
      message: '跳转页码',
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size.square(44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          // Expressive 主题的禁用态自带灰底，去掉以与两侧翻页箭头一致。
          disabledBackgroundColor: Colors.transparent,
        ),
        onPressed: onOpenPageSelector,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            "$effectiveCurrentPage/$effectiveMaxPage",
            style:
                (isApple
                        ? textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          )
                        : textTheme.labelLargeEmphasizedOrBold)
                    ?.copyWith(
                      color: pageLabelColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
          ),
        ),
      ),
    );
    final prevPageButton = IconButton(
      tooltip: '上一页',
      icon: Icon(AppIcons.chevronLeft(context)),
      onPressed: hasPrevious ? () => goToPage(tabController.index - 1) : null,
    );
    final nextPageButton = IconButton(
      tooltip: '下一页',
      icon: Icon(AppIcons.chevronRight(context)),
      onPressed: hasNext ? () => goToPage(tabController.index + 1) : null,
    );

    Widget buildToolbarRow(Widget? audioToggle) => Row(
      mainAxisSize: isApple ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: isApple
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      children: [
        if (isApple)
          // Apple 底栏不能横向滚动，窄屏或大字体放不下时缩小页码。
          Expanded(
            child: Row(
              children: [
                prevPageButton,
                Flexible(child: pageJumpButton),
                nextPageButton,
              ],
            ),
          )
        else ...[
          prevPageButton,
          pageJumpButton,
          nextPageButton,
          SizedBox(
            height: 22,
            child: VerticalDivider(
              width: 12,
              thickness: 1,
              color: colorScheme.outlineVariant,
            ),
          ),
        ],
        _TopicFavouriteButton(tid: tid, isMacDesktop: false),
        // 靠近控制条右端的收起按钮，来回切换时手指移动最少。
        ?audioToggle,
        const SizedBox(width: 4),
        if (isApple)
          IconButton(
            tooltip: '回复',
            color: colorScheme.primary,
            icon: Icon(AppIcons.reply(context)),
            onPressed: openReply,
          )
        else
          IconButton.filled(
            tooltip: '回复',
            style: IconButton.styleFrom(
              fixedSize: const Size.square(42),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.chat_bubble_outline, size: 20),
            onPressed: openReply,
          ),
      ],
    );

    return AppScaffold(
      embedded: embedded,
      extendBody: !isApple,
      extendBodyBehindAppBar: true,
      // 多楼列表嵌套在 TabBarView 内部（depth == 1），放行垂直滚动通知让 AppBar 正常触发 scrolledUnder 变色。
      notificationPredicate: AppScaffold.nestedVerticalScrollPredicate,
      scrollEdgeKey: tabController.index,
      title: isApple
          ? Text(resolvedTitle)
          : _buildMaterialTopicTitle(resolvedTitle),
      actions: [
        moreActionWidget,
        if (embedded && onClose != null)
          IconButton(
            tooltip: '关闭',
            icon: Icon(AppIcons.close(context)),
            onPressed: onClose,
          ),
      ],
      body: Builder(
        builder: (bodyContext) {
          final bottomInset = isApple
              ? 12.0
              : MediaQuery.paddingOf(bodyContext).bottom + 12.0;
          return wrapWithResumeBanner(
            InlineAudioDockScope(
              dock: audioDock,
              child: TabBarView(
                physics: swipeEnabled
                    ? const PageScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                controller: tabController,
                children: widgets,
              ),
            ),
            bottomInset: bottomInset,
          );
        },
      ),
      bottomNavigationBar: _AudioAwareBottomBar(
        dock: audioDock,
        onLocate: locateAudio,
        builder: (audioToggle) {
          final row = buildToolbarRow(audioToggle);
          if (isApple) return row;
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: row,
            ),
          );
        },
      ),
    );
  }
}

Widget _buildMaterialTopicTitle(String title) {
  final text = Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
  if (title.isEmpty) return text;
  return Tooltip(
    message: title,
    triggerMode: TooltipTriggerMode.tap,
    child: text,
  );
}

Widget _buildTopicMessageState(
  BuildContext context, {
  required String message,
  required VoidCallback? onRetry,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final bottomPadding = MediaQuery.paddingOf(context).bottom;
  return LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: constraints.hasBoundedHeight
              ? math.max(0, constraints.maxHeight - bottomPadding)
              : 0,
        ),
        child: Center(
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
      ),
    ),
  );
}

/// [favouriteTid] 为 null 时不提供收藏入口，[title] 为空时不提供「复制标题」。
Widget _buildTopicMoreMenuButton(
  BuildContext context,
  WidgetRef ref, {
  int? favouriteTid,
  required bool isDark,
  required bool isApple,
  required String title,
  required String copyLabel,
  required String Function() resolveUrl,
}) {
  return AppMoreMenuButton<TopicDetailMenuAction>(
    tooltip: '更多',
    actions: [
      if (favouriteTid != null)
        AppMenuAction(
          value: TopicDetailMenuAction.pickFavouriteFolder,
          label: TopicDetailMenuAction.pickFavouriteFolder.label,
          icon: AppIcons.moveToFolder(context),
        ),
      AppMenuAction(
        value: TopicDetailMenuAction.toggleTheme,
        label: isDark ? '切换到日间模式' : '切换到夜间模式',
        icon: isDark ? AppIcons.lightMode(context) : AppIcons.darkMode(context),
      ),
      if (title.isNotEmpty)
        AppMenuAction(
          value: TopicDetailMenuAction.copyTitle,
          label: TopicDetailMenuAction.copyTitle.label,
          icon: AppIcons.copy(context),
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
    onSelected: (action) {
      switch (action) {
        case TopicDetailMenuAction.pickFavouriteFolder:
          if (favouriteTid != null) {
            _pickFavouriteFolder(context, ref, favouriteTid);
          }
        case TopicDetailMenuAction.toggleTheme:
          ref
              .read(themeProvider.notifier)
              .update(
                context,
                isDark ? AdaptiveThemeMode.light : AdaptiveThemeMode.dark,
              );
        case TopicDetailMenuAction.copyTitle:
          Clipboard.setData(ClipboardData(text: title))
              .then((_) => AppToast.success('已复制标题'));
        case TopicDetailMenuAction.copyLink:
          Clipboard.setData(ClipboardData(text: resolveUrl()))
              .then((_) => AppToast.success('已$copyLabel'));
        case TopicDetailMenuAction.openInBrowser:
          openInExternalBrowser(Uri.parse(resolveUrl())).then((opened) {
            if (!opened) AppToast.error('无法打开浏览器');
          }, onError: (Object e) => AppToast.error('无法打开浏览器'));
      }
    },
  );
}

/// 帖子页底栏：平时为操作栏，播放中的音频移出屏幕后换成音频控制条。
///
/// Material 风格是同一个悬浮胶囊在两种内容间变形，Apple 风格是通栏内淡入淡出。
class _AudioAwareBottomBar extends StatelessWidget {
  const _AudioAwareBottomBar({
    required this.dock,
    required this.onLocate,
    required this.builder,
    this.appleHorizontalPadding = 12,
    this.materialColor,
    this.materialSide,
  });

  final InlineAudioDockController dock;
  final VoidCallback onLocate;
  final double appleHorizontalPadding;

  /// 操作栏状态下胶囊的底色与描边，为空时与音频控制条相同。
  final Color? materialColor;
  final BorderSide? materialSide;

  /// 构建操作栏内容（不含外壳）；有不可见的音频时传入音频按钮，否则为空。
  final Widget Function(Widget? audioToggle) builder;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    return ListenableBuilder(
      listenable: dock,
      builder: (context, _) {
        final expanded = dock.expanded;
        final content = KeyedSubtree(
          key: ValueKey(expanded ? 'topic_audio_dock' : 'topic_actions'),
          child: expanded
              ? _buildAudioBar(isApple)
              : builder(
                  dock.hasHiddenAudio
                      ? NgaAudioDockToggle(onPressed: dock.expand)
                      : null,
                ),
        );
        if (isApple) {
          return _buildAppleBottomBar(
            context,
            horizontalPadding: appleHorizontalPadding,
            child: AnimatedSwitcher(
              duration: Motion.resolveDuration(context, Motion.durationShort4),
              // 不沿用内容的 key：连续来回切换时，会有多份相同内容同时退场。
              transitionBuilder: (child, animation) =>
                  FadeTransition(opacity: animation, child: child),
              child: content,
            ),
          );
        }
        return _buildMaterialPill(context, expanded: expanded, child: content);
      },
    );
  }

  Widget _buildAudioBar(bool isApple) {
    final bar = NgaAudioDockBar(
      onLocate: dock.canLocate ? onLocate : null,
      onCollapse: dock.collapse,
    );
    if (isApple) return bar;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64, maxWidth: 420),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: bar,
      ),
    );
  }

  Widget _buildMaterialPill(
    BuildContext context, {
    required bool expanded,
    required Widget child,
  }) {
    const horizontalMargin = 16.0;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final isHighContrast = MediaQuery.highContrastOf(context);
    final defaultSide = BorderSide(
      color: isHighContrast
          ? colorScheme.outline
          : colorScheme.outlineVariant.withValues(alpha: isDark ? 0.45 : 0.6),
      width: isHighContrast ? 1.0 : 0.5,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 12),
        child: Center(
          heightFactor: 1,
          // 左右边距只限制内容宽度，变宽时的回弹可以短暂伸进边距。
          child: LayoutBuilder(
            builder: (context, constraints) => MaterialExpressiveMorphPill(
              surfaceKey: const ValueKey('topic_material_floating_toolbar'),
              color:
                  (expanded ? null : materialColor) ??
                  colorScheme.surfaceContainerHigh,
              side: (expanded ? null : materialSide) ?? defaultSide,
              elevation: isDark ? 3 : 2,
              shadowColor: colorScheme.shadow.withValues(
                alpha: isDark ? 0.5 : 0.22,
              ),
              maxContentWidth: math.max(
                0,
                constraints.maxWidth - horizontalMargin * 2,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// macOS 的操作都在顶部工具栏，只在需要时从底部展开音频控制条。
class _MacAudioDock extends StatelessWidget {
  const _MacAudioDock({required this.dock, required this.onLocate});

  final InlineAudioDockController dock;
  final VoidCallback onLocate;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: dock,
    builder: (context, _) => AnimatedSize(
      duration: Motion.resolveDuration(context, Motion.durationShort4),
      curve: Motion.standard,
      alignment: Alignment.topCenter,
      child: dock.expanded
          ? _buildAppleBottomBar(
              context,
              child: NgaAudioDockBar(
                onLocate: dock.canLocate ? onLocate : null,
              ),
            )
          : const SizedBox(width: double.infinity),
    ),
  );
}

Widget _buildAppleBottomBar(
  BuildContext context, {
  required Widget child,
  double horizontalPadding = 12,
}) {
  return MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.35,
    child: LiquidGlassSurface(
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
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: ReadableWidth(alignment: Alignment.center, child: child),
            ),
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

    if (resolvedTid != null) {
      ref.listen<int>(topicReplyEditedTickProvider(resolvedTid), (prev, next) {
        if (prev != null && next != prev) {
          loadReply();
        }
      });
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final audioDock = useInlineAudioDock(ref, keys: [pid]);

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

    final moreActionWidget = _buildTopicMoreMenuButton(
      context,
      ref,
      isDark: isDark,
      isApple: isApple,
      title: displaySubject,
      copyLabel: '复制回复链接',
      resolveUrl: () => replyWebUrl(tid: resolvedTid, pid: pid),
    );

    final resolver = useMemoized(
      () => ReplyMetadataResolver(
        topic: state.topic,
        users: state.userList,
        groups: state.groupSet,
        medals: state.medalSet,
      ),
      [state.topic, state.userList, state.groupSet, state.medalSet],
    );

    Widget buildActions(Widget? audioToggle) {
      if (isApple) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (audioToggle != null) ...[audioToggle, const Spacer()],
            TextButton.icon(
              key: const ValueKey('topic_only_post_enter_topic'),
              onPressed: enterTopic,
              icon: const Icon(CupertinoIcons.doc_text, size: 17),
              label: const Text('进入主题'),
            ),
          ],
        );
      }
      // 单楼视图仅有一个上下文操作，整个胶囊就是按钮，避免胶囊套胶囊。
      final colorScheme = Theme.of(context).colorScheme;
      final textTheme = Theme.of(context).textTheme;
      final enterButton = Semantics(
        button: true,
        label: '进入主题',
        onTap: enterTopic,
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('topic_only_post_enter_topic'),
          onTap: enterTopic,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              audioToggle == null ? 24 : 12,
              16,
              24,
              16,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.article_outlined,
                  size: 20,
                  color: colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: 8),
                Text(
                  '进入主题',
                  style: textTheme.labelLargeEmphasizedOrDefault?.copyWith(
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (audioToggle != null) ...[const SizedBox(width: 8), audioToggle],
          Flexible(child: enterButton),
        ],
      );
    }

    // 单条回复不在列表中回收，卡片始终可以直接滚动到，无需按楼层跳转。
    final Widget? bottomBar;
    if (isMacDesktop) {
      bottomBar = _MacAudioDock(dock: audioDock, onLocate: audioDock.locate);
    } else if (resolvedTid != null) {
      bottomBar = _AudioAwareBottomBar(
        dock: audioDock,
        onLocate: audioDock.locate,
        appleHorizontalPadding: 16,
        materialColor: Theme.of(context).colorScheme.primaryContainer,
        materialSide: MediaQuery.highContrastOf(context)
            ? null
            : BorderSide.none,
        builder: buildActions,
      );
    } else {
      bottomBar = null;
    }

    // 胶囊变形会逐帧改变底部内边距；楼层在 Builder 外创建，避免跟着重建。
    final replyContent = reply == null
        ? null
        : _buildReplyContent(
            context,
            reply: reply,
            resolver: resolver,
            resolvedTid: resolvedTid,
            resolvedFid: resolvedFid,
            displaySubject: displaySubject,
          );

    final currentRoute = ModalRoute.of(context);
    final menuToken = useMemoized(Object.new);
    final canCloseEmbedded = embedded && onClose != null;
    final menuCloseRef = useRef<VoidCallback?>(null);
    final menuRefreshRef = useRef<VoidCallback?>(null);
    menuCloseRef.value = canCloseEmbedded ? onClose : null;
    menuRefreshRef.value = loadReply;
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      if (!isMacDesktop) {
        menuCommands.clearTopicDetail(menuToken);
        return null;
      }
      menuCommands.setTopicDetail(
        menuToken,
        MacTopicDetailMenuSlot(
          onClose: canCloseEmbedded ? () => menuCloseRef.value?.call() : null,
          onRefresh: () => menuRefreshRef.value?.call(),
          isActive: () => currentRoute?.isCurrent ?? true,
        ),
      );
      return null;
    }, [isMacDesktop, canCloseEmbedded, currentRoute]);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      return () => menuCommands.clearTopicDetail(menuToken);
    }, const []);

    final scaffold = AppScaffold(
      embedded: embedded,
      extendBody: !isApple && bottomBar != null,
      extendBodyBehindAppBar: true,
      title: isApple
          ? Text(appBarTitle)
          : _buildMaterialTopicTitle(appBarTitle),
      actions: [
        if (isMacDesktop && resolvedTid != null)
          TextButton.icon(
            key: const ValueKey('topic_only_post_enter_topic'),
            onPressed: enterTopic,
            icon: const Icon(CupertinoIcons.doc_text, size: 16),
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
      // 通过 Builder 读取 Scaffold(extendBody: true) 注入后的底部安全区（含 Floating Toolbar 高度）。
      body: Builder(
        builder: (bodyContext) => InlineAudioDockScope(
          dock: audioDock,
          child: _buildBody(
            bodyContext,
            state: state,
            replyContent: replyContent,
            onRetry: loadReply,
          ),
        ),
      ),
      bottomNavigationBar: bottomBar,
    );

    if (!isMacDesktop) return scaffold;

    return CallbackShortcuts(
      bindings: {
        if (embedded && onClose != null)
          const SingleActivator(LogicalKeyboardKey.escape): onClose!,
      },
      child: Focus(autofocus: true, child: scaffold),
    );
  }

  Reply? _resolveReply(TopicReplyState state) {
    if (state.replyList.isEmpty) return null;
    for (final item in state.replyList) {
      if (item.pid == pid) return item;
    }
    return state.replyList.first;
  }

  Widget _buildReplyContent(
    BuildContext context, {
    required Reply reply,
    required ReplyMetadataResolver resolver,
    required int? resolvedTid,
    required int? resolvedFid,
    required String displaySubject,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final user = resolver.findUser(reply.authorId) ?? User();
    return ReadableWidth(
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
              child: SelectionArea(
                child: Text(
                  displaySubject,
                  style:
                      (context.isAppleStyle
                              ? textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                )
                              : textTheme.titleMediumEmphasizedOrBold)
                          ?.copyWith(color: colorScheme.onSurface),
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
            topicSubject: displaySubject,
            user: user,
            group: resolver.findGroup(user),
            medalList: resolver.findMedals(user),
            usersByUid: resolver.usersByUid,
            isTopicAuthor: resolver.isTopicAuthor(reply),
            hideFloorNumber: true,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required TopicReplyState state,
    required Widget? replyContent,
    required VoidCallback onRetry,
  }) {
    if (replyContent != null) {
      final mediaPadding = MediaQuery.paddingOf(context);
      return SingleChildScrollView(
        padding: EdgeInsets.only(
          top: mediaPadding.top,
          bottom: mediaPadding.bottom + Dimen.spacingM,
        ),
        child: replyContent,
      );
    }

    if (state.error != null) {
      return _buildTopicMessageState(
        context,
        message: '加载回复失败',
        onRetry: onRetry,
      );
    }

    if (state.isLoading || !state.hasLoaded) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: const Center(child: AppActivityIndicator()),
      );
    }

    return _buildTopicMessageState(
      context,
      message: '未找到该楼层内容',
      onRetry: onRetry,
    );
  }
}

/// 断点续读轻量底部提示条（展示上次阅读位置并提供一键跳转与关闭按钮）。
class _ReadingResumeBanner extends StatelessWidget {
  const _ReadingResumeBanner({
    super.key,
    required this.progress,
    required this.onResume,
    required this.onDismiss,
  });

  final TopicReadingProgress progress;
  final VoidCallback onResume;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;

    final inner = Padding(
      padding: isApple && !isMacDesktop
          ? const EdgeInsets.fromLTRB(14, 4, 4, 4)
          : const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isApple ? CupertinoIcons.book : Icons.menu_book_outlined,
            size: 16,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '上次读至 ${progress.summaryLabel}',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('reading_resume_action'),
            style: isMacDesktop
                ? TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 32),
                  )
                : isApple
                ? TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(44, 44),
                  )
                : TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
            onPressed: onResume,
            child: const Text('继续阅读'),
          ),
          IconButton(
            key: const ValueKey('reading_resume_dismiss'),
            tooltip: '关闭提示',
            visualDensity: isMacDesktop ? VisualDensity.compact : null,
            iconSize: isApple ? 16 : 20,
            constraints: isMacDesktop
                ? const BoxConstraints(minWidth: 32, minHeight: 32)
                : isApple
                ? const BoxConstraints(minWidth: 44, minHeight: 44)
                : null,
            icon: Icon(
              AppIcons.close(context),
              color: colorScheme.onSurfaceVariant,
            ),
            onPressed: onDismiss,
          ),
        ],
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: isApple
            ? LiquidGlassSurface(
                variant: LiquidGlassVariant.regular,
                borderRadius: BorderRadius.circular(20),
                child: inner,
              )
            : Material(
                color: colorScheme.surfaceContainerHighest,
                elevation: 3,
                shadowColor: colorScheme.shadow.withValues(alpha: 0.25),
                shape: StadiumBorder(
                  side: BorderSide(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                    width: 0.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: inner,
              ),
      ),
    );
  }
}

/// 选择收藏夹后收藏帖子，已收藏时移动过去。
Future<void> _pickFavouriteFolder(
  BuildContext context,
  WidgetRef ref,
  int tid,
) async {
  final provider = topicFavouriteProvider(tid);
  final currentId = ref.read(provider).folderId;
  final target = await showFavouriteFolderPicker(
    context,
    moving: currentId != null,
    currentId: currentId,
  );
  if (target == null || !context.mounted) return;
  try {
    final message = await ref.read(provider.notifier).favouriteTo(target);
    AppHaptics.selectionChanged();
    if (message != null) AppToast.success(message);
  } catch (err) {
    AppToast.error(err);
  }
}

/// 独立订阅 [topicFavouriteProvider] 的收藏按钮，避免点击收藏触发整页重建。
/// 点按收藏到默认收藏夹或取消收藏，长按选择收藏夹。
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

    void onLongPress() => _pickFavouriteFolder(context, ref, tid);

    if (isMacDesktop) {
      return IconButton(
        tooltip: favourited ? '取消收藏' : '收藏',
        icon: Icon(
          AppIcons.favorite(context, filled: favourited),
          color: favourited ? primaryColor : null,
        ),
        onPressed: favouriteState.favouriteBusy ? null : onPressed,
        onLongPress: onLongPress,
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
      onLongPress: onLongPress,
    );
  }
}
