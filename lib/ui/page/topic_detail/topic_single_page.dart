import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/hot_replies_section.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_metadata_resolver.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

/// 目标楼层尚未挂载时，根据当前视口位置、已挂载楼层下标范围与总楼层数，
/// 计算下一步 `jumpTo` 的估算滚动偏移量；返回 `null` 表示已到边界无需继续跳动。
@visibleForTesting
double? computeLocateApproachOffset({
  required int targetIndex,
  required int itemCount,
  required double currentPixels,
  required double maxScrollExtent,
  required double viewportDimension,
  int? minMountedIndex,
  int? maxMountedIndex,
}) {
  if (itemCount <= 1 || maxScrollExtent <= 0) return null;
  final ratio = (targetIndex / (itemCount - 1)).clamp(0.0, 1.0);
  final estimated = (maxScrollExtent * ratio).clamp(0.0, maxScrollExtent);
  final step = viewportDimension > 0 ? viewportDimension * 0.85 : 400.0;

  var next = estimated;
  if (maxMountedIndex != null && targetIndex > maxMountedIndex) {
    if (currentPixels >= maxScrollExtent - 1.0) return null;
    final minForward = (currentPixels + step).clamp(0.0, maxScrollExtent);
    if (next < minForward) next = minForward;
  } else if (minMountedIndex != null && targetIndex < minMountedIndex) {
    if (currentPixels <= 1.0) return null;
    final maxBackward = (currentPixels - step).clamp(0.0, maxScrollExtent);
    if (next > maxBackward) next = maxBackward;
  } else if ((next - currentPixels).abs() < 1.0) {
    // 尚无已挂载下标范围作方向参考且比例估算恰好落在当前位置附近时，主动迈出一步触发目标区布局。
    final fallback = currentPixels < maxScrollExtent - 1.0
        ? (currentPixels + step).clamp(0.0, maxScrollExtent)
        : (currentPixels - step).clamp(0.0, maxScrollExtent);
    next = fallback;
  }

  if ((next - currentPixels).abs() < 1.0) return null;
  return next;
}

class TopicSinglePage extends HookConsumerWidget {
  const TopicSinglePage({
    super.key,
    required this.tid,
    required this.page,
    this.authorid,
    this.targetPid,
    this.onTargetPidHandled,
    this.onJumpToFloor,
    this.onJumpToPage,
  });

  final int tid;
  final int page;
  final int? authorid;

  /// 页面加载完成后需要滚动并高亮定位的楼层 pid。
  final int? targetPid;

  /// 目标楼层定位触发完成后的回调，用于清除一次性定位状态。
  final VoidCallback? onTargetPidHandled;

  /// 跳转原楼层回调，参数为楼层号（lou）
  final ValueChanged<int>? onJumpToFloor;

  /// 跳转指定页码回调，参数为 1-based 页码（非末页上拉翻页、末页上拉刷新跨入下一页时触发；
  /// 为 `null` 时禁用上拉自动翻页，底部上拉仅刷新当前页）。
  final ValueChanged<int>? onJumpToPage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final scrollController = useScrollController();
    final loadStatus = useListLoadStatus();
    final replyWidgetCache = useRef(<String, Widget>{});
    final cachedReplyList = useRef<List<Reply>?>(null);
    final activeLocatePid = useRef<int?>(null);
    final locateSeq = useRef(0);
    final highlightedPid = useValueNotifier<int?>(null);
    final floorContexts = useRef(<int, BuildContext>{});
    final handledTargetPid = useRef<int?>(null);
    final highlightTimer = useRef<Timer?>(null);
    final recheckTimers = useRef<List<Timer>>([]);
    final detailProviderKey = (tid: tid, authorid: authorid);
    final providerKey = (tid: tid, page: page, authorid: authorid);
    final state = ref.watch(topicSinglePageProvider(providerKey));
    final jumpToPage = onJumpToPage;
    final turnNextOnPullUp =
        jumpToPage != null &&
        ref.watch(
          topicDetailProvider(detailProviderKey)
              .select((s) => page < s.maxPage),
        );
    final blockFilter = ref.watch(blockFilterProvider);
    final currentEditVersion = ref.read(topicReplyEditedTickProvider(tid));
    final canPullUp = state.replyList.isNotEmpty;
    final isApple = context.isAppleStyle;
    final needsInitialLoad =
        state.replyList.isEmpty || state.syncedEditVersion < currentEditVersion;
    // 带 targetPid 的首屏不走 EasyRefresh 下拉头回弹，避免回弹动画打断楼层滚动定位。
    final needsSilentInitialLoad = targetPid != null && needsInitialLoad;
    final silentInitialLoadStarted = useRef(false);
    final quoteBodyByPid = useMemoized(() => _quoteBodyCacheFor(state), [
      state.replyList,
      state.hotReplyList,
    ]);
    final metadataResolver = useMemoized(
      () => ReplyMetadataResolver(
        topic: state.topic,
        users: state.userList,
        groups: state.groupSet,
        medals: state.medalSet,
      ),
      [state.topic, state.userList, state.groupSet, state.medalSet],
    );

    void cancelRecheckTimers() {
      for (final timer in recheckTimers.value) {
        timer.cancel();
      }
      recheckTimers.value.clear();
    }

    void cancelActiveLocate() {
      locateSeq.value++;
      activeLocatePid.value = null;
      cancelRecheckTimers();
    }

    void startHighlight(int pid) {
      highlightedPid.value = pid;
      highlightTimer.value?.cancel();
      highlightTimer.value = Timer(const Duration(milliseconds: 2200), () {
        if (context.mounted) highlightedPid.value = null;
      });
    }

    useEffect(() {
      return () {
        cancelActiveLocate();
        highlightTimer.value?.cancel();
        highlightTimer.value = null;
        floorContexts.value.clear();
      };
    }, const []);

    useEffect(() {
      if (targetPid == null) {
        handledTargetPid.value = null;
      }
      return null;
    }, [targetPid]);

    usePostFrameEffect(() {
      final pid = targetPid;
      if (pid == null ||
          state.replyList.isEmpty ||
          handledTargetPid.value == pid) {
        return;
      }
      final targetIndex = state.replyList.indexWhere((r) => r.pid == pid);
      if (targetIndex < 0) {
        handledTargetPid.value = pid;
        activeLocatePid.value = null;
        onTargetPidHandled?.call();
        return;
      }
      if (activeLocatePid.value == pid) {
        return;
      }

      activeLocatePid.value = pid;
      final currentSeq = ++locateSeq.value;

      void finishLocate() {
        if (!context.mounted) return;
        if (activeLocatePid.value == pid && locateSeq.value == currentSeq) {
          activeLocatePid.value = null;
        }
      }

      bool isLocateStillActive() {
        return context.mounted &&
            locateSeq.value == currentSeq &&
            activeLocatePid.value == pid &&
            ref.read(topicDetailProvider(detailProviderKey)).currentPage ==
                page;
      }

      void runLocateAttempt(int attempt) {
        if (!isLocateStillActive()) {
          finishLocate();
          return;
        }
        final targetContext = floorContexts.value[pid];
        if (targetContext != null && targetContext.mounted) {
          handledTargetPid.value = pid;
          startHighlight(pid);
          cancelRecheckTimers();
          onTargetPidHandled?.call();

          unawaited(
            Scrollable.ensureVisible(
              targetContext,
              duration: Motion.resolveDuration(context, Motion.durationMedium2),
              curve: Motion.emphasized,
              alignment: 0.1,
            ).whenComplete(() {
              if (!isLocateStillActive()) {
                finishLocate();
                return;
              }
              // 上方楼层的网络图片异步解码完成后可能撑高列表并把目标楼层顶出视口，
              // 在短窗口内做两次轻量二次校准；一旦用户手动滚动或切离本页则立刻取消。
              const delays = [
                Duration(milliseconds: 450),
                Duration(milliseconds: 1100),
              ];
              for (var i = 0; i < delays.length; i++) {
                final isLast = i == delays.length - 1;
                recheckTimers.value.add(
                  Timer(delays[i], () {
                    if (!isLocateStillActive()) {
                      cancelRecheckTimers();
                      finishLocate();
                      return;
                    }
                    final ctx = floorContexts.value[pid];
                    if (ctx == null || !ctx.mounted) {
                      if (isLast) finishLocate();
                      return;
                    }
                    final future = Scrollable.ensureVisible(
                      ctx,
                      duration: Motion.resolveDuration(
                        context,
                        Motion.durationShort4,
                      ),
                      curve: Motion.emphasizedDecelerate,
                      alignment: 0.1,
                    );
                    if (isLast) {
                      unawaited(future.whenComplete(finishLocate));
                    } else {
                      unawaited(future);
                    }
                  }),
                );
              }
            }),
          );
          return;
        }

        // 目标尚未挂载时保持常规 cacheExtent，按估算位置多步 jumpTo 逼近，挂载后再 ensureVisible 精调。
        const maxApproaches = 8;
        if (attempt < maxApproaches) {
          if (!scrollController.hasClients ||
              floorContexts.value.isEmpty ||
              scrollController.position.maxScrollExtent <= 0) {
            // 列表尚未完成首次布局/计算出有效滚动范围时，在有界次数内顺延一帧重试。
            WidgetsBinding.instance.addPostFrameCallback((_) {
              runLocateAttempt(attempt + 1);
            });
            return;
          }
          final position = scrollController.position;
          int? minMountedIndex;
          int? maxMountedIndex;
          for (var i = 0; i < state.replyList.length; i++) {
            final itemPid = state.replyList[i].pid;
            if (itemPid == null) continue;
            final ctx = floorContexts.value[itemPid];
            if (ctx == null || !ctx.mounted) continue;
            minMountedIndex ??= i;
            maxMountedIndex = i;
          }
          final nextOffset = computeLocateApproachOffset(
            targetIndex: targetIndex,
            itemCount: state.replyList.length,
            currentPixels: position.pixels,
            maxScrollExtent: position.maxScrollExtent,
            viewportDimension: position.viewportDimension,
            minMountedIndex: minMountedIndex,
            maxMountedIndex: maxMountedIndex,
          );
          if (nextOffset != null) {
            scrollController.jumpTo(nextOffset);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              runLocateAttempt(attempt + 1);
            });
            return;
          }
        }

        handledTargetPid.value = pid;
        finishLocate();
        startHighlight(pid);
        onTargetPidHandled?.call();
      }

      runLocateAttempt(0);
    }, [targetPid, state.replyList]);

    // 绑定缓存到当前 replyList 实例，避免刷新在途发生重建（如键盘收起）回填旧楼层 Widget。
    if (!identical(cachedReplyList.value, state.replyList)) {
      replyWidgetCache.value.clear();
      cachedReplyList.value = state.replyList;
    }

    Future<TopicSinglePageState?> refreshPage() async {
      final notifier = ref.read(topicSinglePageProvider(providerKey).notifier);
      try {
        final next = await notifier.refresh();
        if (!context.mounted) return null;
        ref
            .read(topicDetailProvider(detailProviderKey).notifier)
            .syncFromPage(page, next);
        loadStatus.succeed();
        return next;
      } catch (err) {
        if (!context.mounted) return null;
        final hasData = ref
            .read(topicSinglePageProvider(providerKey))
            .replyList
            .isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
        return null;
      }
    }

    Future<void> handlePullDown() async {
      final next = await refreshPage();
      if (!context.mounted) return;
      refreshController.finishRefresh(
        next != null ? IndicatorResult.success : IndicatorResult.fail,
      );
    }

    Future<void> handlePullUp() async {
      // 非末页且开启自动翻页时直接翻到下一页，无需重拉当前页。
      if (turnNextOnPullUp) {
        refreshController.finishLoad();
        jumpToPage(page + 1);
        return;
      }
      final previousState = jumpToPage == null
          ? null
          : ref.read(topicSinglePageProvider(providerKey));
      final previousMaxPage = jumpToPage == null
          ? 0
          : ref.read(topicDetailProvider(detailProviderKey)).maxPage;
      final next = await refreshPage();
      if (!context.mounted) return;
      refreshController.finishLoad(
        next != null ? IndicatorResult.success : IndicatorResult.fail,
      );
      if (next == null || jumpToPage == null) return;
      if (next.maxPage > page && next.maxPage > previousMaxPage) {
        final previousCount = previousState!.replyList.length;
        final previousLastPid = previousState.replyList.isEmpty
            ? null
            : previousState.replyList.last.pid;
        final hasNewOnCurrentPage =
            next.replyList.length > previousCount ||
            (next.replyList.isNotEmpty &&
                next.replyList.last.pid != previousLastPid);
        if (hasNewOnCurrentPage) {
          AppToast.info('当前页已更新，第 ${page + 1} 页有更多新回复');
        } else {
          jumpToPage(page + 1);
        }
      }
    }

    usePostFrameEffect(() {
      if (!needsSilentInitialLoad || silentInitialLoadStarted.value) return;
      silentInitialLoadStarted.value = true;
      unawaited(refreshPage());
    }, [providerKey, needsSilentInitialLoad]);

    ref.listen<int>(
      topicDetailProvider(detailProviderKey).select((s) => s.currentPage),
      (_, nextPage) {
        if (nextPage != page) {
          cancelActiveLocate();
        }
      },
    );

    ref.listen<int>(topicReplyPublishedTickProvider(tid), (previous, next) {
      if (previous != null && next != previous) {
        final detail = ref.read(topicDetailProvider(detailProviderKey));
        if (page == detail.currentPage &&
            detail.currentPage >= detail.maxPage) {
          refreshController.callRefreshImmediately();
        }
      }
    });

    ref.listen<int>(topicReplyEditedTickProvider(tid), (previous, next) {
      if (previous != null && next != previous) {
        final detail = ref.read(topicDetailProvider(detailProviderKey));
        if (page == detail.currentPage) {
          // 编辑后静默原地刷新，保留当前阅读滚动位置，避免 EasyRefresh 跳回顶部。
          unawaited(refreshPage());
        }
      }
    });

    if (needsSilentInitialLoad &&
        state.replyList.isEmpty &&
        !loadStatus.loaded &&
        loadStatus.error == null) {
      return const Center(child: AppActivityIndicator());
    }

    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (notification.direction != ScrollDirection.idle) {
          cancelActiveLocate();
        }
        return false;
      },
      child: EasyRefresh(
        controller: refreshController,
        triggerAxis: Axis.vertical,
        refreshOnStart: targetPid == null && needsInitialLoad,
        // 关闭 infiniteOffset，避免滑到底部时自动翻页或循环刷新；仅在主动上拉松手时触发。
        footer: isApple
            ? const CupertinoFooter(infiniteOffset: null)
            : M3ExpressiveLoadFooter(
                infiniteOffset: null,
                avoidFloatingBottomBar: true,
                dragText: turnNextOnPullUp ? '上拉加载下一页' : '上拉刷新当前页',
                armedText: turnNextOnPullUp ? '松开加载下一页' : '松开刷新',
                readyText: turnNextOnPullUp ? '正在加载下一页...' : '正在刷新...',
                processingText: turnNextOnPullUp ? '正在加载下一页...' : '正在刷新...',
                processedText: turnNextOnPullUp ? '已跳转下一页' : '刷新完成',
                failedText: '刷新失败',
                noMoreText: '暂无新回复',
              ),
        onRefresh: handlePullDown,
        onLoad: canPullUp ? handlePullUp : null,
        child: ListStatusSwitcher(
          status: loadStatus,
          isEmpty: state.replyList.isEmpty,
          emptyMessage: '暂无回复',
          emptyIcon: Icons.article_outlined,
          onRetry: refreshController.callRefreshImmediately,
          child: ReadableListPadding(
            builder: (context, padding) => ListView.builder(
              controller: scrollController,
              padding: padding,
              itemCount: state.replyList.length,
              itemBuilder: (context, position) => _buildListItem(
                context,
                position,
                state,
                blockFilter,
                quoteBodyByPid,
                metadataResolver,
                replyWidgetCache.value,
                highlightedPid: highlightedPid,
                floorContexts: floorContexts.value,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildListItem(
    BuildContext context,
    int position,
    TopicSinglePageState state,
    BlockFilter blockFilter,
    Map<int, String> quoteBodyByPid,
    ReplyMetadataResolver resolver,
    Map<String, Widget> replyWidgetCache, {
    required ValueListenable<int?> highlightedPid,
    required Map<int, BuildContext> floorContexts,
  }) {
    final reply = state.replyList[position];
    // 热点回复是精选区块，被屏蔽的直接移除而不是按屏蔽模式展示
    final hotReplies = position == 0 && page == 1
        ? state.hotReplyList
              .where(
                (hot) =>
                    blockFilter.replyMode(
                      hot,
                      username: resolver.findUser(hot.authorId)?.username,
                    ) ==
                    null,
              )
              .toList()
        : const <Reply>[];
    final replyWidget = _TopicFloorSlot(
      pid: reply.pid,
      highlightedPid: highlightedPid,
      floorContexts: floorContexts,
      child: _buildReplyWidget(
        position,
        reply,
        state,
        blockFilter,
        quoteBodyByPid,
        resolver,
        replyWidgetCache,
      ),
    );
    if (position != 0 || page != 1) {
      return replyWidget;
    }
    // 第 1 页 0 楼始终保持稳定的 Column 结构，避免热评异步到达时外层节点切换导致 0 楼整体重建，
    // 并通过 _AnimatedHotRepliesSlot 让热评区块平滑展开与淡入。
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        replyWidget,
        _AnimatedHotRepliesSlot(
          replies: hotReplies,
          usersByUid: resolver.usersByUid,
          onJumpToFloor: onJumpToFloor,
          quoteBodyByPid: quoteBodyByPid,
        ),
      ],
    );
  }

  /// 同页（含热评）楼层正文缓存，Reply to 补原文
  Map<int, String> _quoteBodyCacheFor(TopicSinglePageState state) {
    return NgaContentParser.buildQuoteBodyCache([
      ...state.replyList.map((r) => (pid: r.pid, content: r.content)),
      ...state.hotReplyList.map((r) => (pid: r.pid, content: r.content)),
    ]);
  }

  Widget _buildReplyWidget(
    int position,
    Reply reply,
    TopicSinglePageState state,
    BlockFilter blockFilter,
    Map<int, String> quoteBodyByPid,
    ReplyMetadataResolver resolver,
    Map<String, Widget> replyWidgetCache,
  ) {
    final user = resolver.findUser(reply.authorId) ?? User();
    // 评论占位楼层（无正文、标题为系统文案）按 pid 找回真实评论
    Reply? commentSource;
    if (reply.isCommentPlaceholder) {
      commentSource = _findCommentByPid(state, reply.pid);
    }
    final blockMode =
        blockFilter.replyMode(reply, username: user.username) ??
        (commentSource == null
            ? null
            : blockFilter.replyMode(commentSource, username: user.username));

    final commentBlockModes = [
      for (final comment in reply.commentList)
        blockFilter.replyMode(
          comment,
          username: resolver.findUser(comment.authorId)?.username,
        ),
    ];

    // 楼层与评论的屏蔽模式参与缓存 key，屏蔽设置变化后重新构建楼层
    final blockKey = [
      blockMode,
      ...commentBlockModes,
    ].map((mode) => mode?.index ?? '-').join();
    final floorIdentity = reply.pid != null && reply.pid! > 0
        ? '${reply.pid}'
        : 'pos_${position}_lou_${reply.lou}';
    final uniqueId = "${floorIdentity}_${reply.tid}_${reply.fid}_$blockKey";
    var cached = replyWidgetCache[uniqueId];
    if (cached != null) {
      return cached;
    }
    cached = TopicReplyItemWidget(
      reply: reply,
      topicTid: tid,
      topicFid: state.topic?.fid,
      user: user,
      group: resolver.findGroup(user),
      medalList: resolver.findMedals(user),
      usersByUid: resolver.usersByUid,
      quoteBodyByPid: quoteBodyByPid,
      commentSource: commentSource,
      blockMode: blockMode,
      commentBlockModes: commentBlockModes,
      isTopicAuthor: resolver.isTopicAuthor(reply),
      filterAuthorId: authorid,
    );
    replyWidgetCache[uniqueId] = cached;
    return cached;
  }

  /// 在本页所有楼层的评论列表中按 pid 查找真实评论
  Reply? _findCommentByPid(TopicSinglePageState state, int? pid) {
    if (pid == null) return null;
    for (final reply in state.replyList) {
      for (final comment in reply.commentList) {
        if (comment.pid == pid) return comment;
      }
    }
    return null;
  }
}

/// 保持楼层树形稳定的定位/高亮壳层：
/// - 通过 [floorContexts] 注册已挂载楼层的 `BuildContext`，无需动态增删 `KeyedSubtree`；
/// - 仅在内部订阅 [highlightedPid]，高亮淡入淡出不触发整页和兄弟楼层重建。
class _TopicFloorSlot extends StatefulWidget {
  const _TopicFloorSlot({
    required this.pid,
    required this.highlightedPid,
    required this.floorContexts,
    required this.child,
  });

  final int? pid;
  final ValueListenable<int?> highlightedPid;
  final Map<int, BuildContext> floorContexts;
  final Widget child;

  @override
  State<_TopicFloorSlot> createState() => _TopicFloorSlotState();
}

class _TopicFloorSlotState extends State<_TopicFloorSlot> {
  @override
  void initState() {
    super.initState();
    _register(widget.pid);
  }

  @override
  void didUpdateWidget(covariant _TopicFloorSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pid != widget.pid ||
        !identical(oldWidget.floorContexts, widget.floorContexts)) {
      _unregister(oldWidget.pid, oldWidget.floorContexts);
      _register(widget.pid);
    }
  }

  @override
  void dispose() {
    _unregister(widget.pid, widget.floorContexts);
    super.dispose();
  }

  void _register(int? pid) {
    if (pid != null) {
      widget.floorContexts[pid] = context;
    }
  }

  void _unregister(int? pid, Map<int, BuildContext> map) {
    if (pid != null && identical(map[pid], context)) {
      map.remove(pid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pid = widget.pid;
    if (pid == null) return widget.child;
    return ValueListenableBuilder<int?>(
      valueListenable: widget.highlightedPid,
      child: widget.child,
      builder: (context, activePid, child) {
        final isHighlighted = activePid == pid;
        return AnimatedContainer(
          duration: Motion.resolveDuration(context, Motion.durationMedium2),
          curve: Motion.expressiveDefaultEffectsCurve,
          color: isHighlighted
              ? Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: 0.45)
              : Colors.transparent,
          child: child,
        );
      },
    );
  }
}

/// 热点回复异步到达时的平滑展开/淡入容器。
class _AnimatedHotRepliesSlot extends StatelessWidget {
  const _AnimatedHotRepliesSlot({
    required this.replies,
    required this.usersByUid,
    this.onJumpToFloor,
    this.quoteBodyByPid,
  });

  final List<Reply> replies;
  final Map<int, User> usersByUid;
  final ValueChanged<int>? onJumpToFloor;
  final Map<int, String>? quoteBodyByPid;

  @override
  Widget build(BuildContext context) {
    final sizeDuration = Motion.resolveDuration(
      context,
      Motion.durationMedium2,
    );
    final fadeDuration = Motion.resolveDuration(
      context,
      Motion.durationMedium1,
    );
    return SizedBox(
      width: double.infinity,
      child: ClipRect(
        child: AnimatedSize(
          duration: sizeDuration,
          curve: Motion.emphasized,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: fadeDuration,
            switchInCurve: Motion.emphasizedDecelerate,
            switchOutCurve: Motion.emphasizedAccelerate,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.topCenter,
              children: [...previousChildren, ?currentChild],
            ),
            child: replies.isEmpty
                ? const SizedBox(
                    key: ValueKey('hot_replies_empty'),
                    width: double.infinity,
                    height: 0,
                  )
                : HotRepliesSection(
                    key: const ValueKey('hot_replies_content'),
                    replies: replies,
                    usersByUid: usersByUid,
                    onJumpToFloor: onJumpToFloor,
                    quoteBodyByPid: quoteBodyByPid,
                  ),
          ),
        ),
      ),
    );
  }
}
