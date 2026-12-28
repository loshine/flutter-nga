import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/rendering.dart' show RenderBox, ScrollDirection;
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
import 'package:flutter_nga/ui/widget/adaptive/app_cupertino_refresh.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/inline_audio_dock.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

/// 单页内楼层滚动定位目标：优先按 `pid` 精确匹配，未命中或缺失时回退按 `lou` 匹配。
typedef TopicFloorTarget = ({int? pid, int? lou});

extension TopicFloorTargetX on TopicFloorTarget {
  bool get isValid => (pid != null && pid! > 0) || (lou != null && lou! >= 0);
}

/// 在当前页 [replies] 中解析 [target] 对应的列表下标。
///
/// 优先按正整数 `pid` 精确匹配（抗删楼/吞楼）；若未命中且提供了 `lou`，
/// 先精确查找 `lou`，否则就近落到第一个 `>= lou` 的楼层（若全小于则落到页尾）。
@visibleForTesting
int? resolveTargetFloorIndex(List<Reply> replies, TopicFloorTarget target) {
  if (replies.isEmpty || !target.isValid) return null;
  final pid = target.pid;
  if (pid != null && pid > 0) {
    final byPid = replies.indexWhere((r) => r.pid == pid);
    if (byPid >= 0) return byPid;
  }
  final lou = target.lou;
  if (lou != null && lou >= 0) {
    final exact = replies.indexWhere((r) => r.lou == lou);
    if (exact >= 0) return exact;
    for (var i = 0; i < replies.length; i++) {
      final floor = replies[i].lou;
      if (floor != null && floor >= lou) return i;
    }
    return replies.length - 1;
  }
  return null;
}

/// 根据已挂载楼层相对视口顶部的 `[top, bottom]` 坐标，选出当前正在阅读的顶部楼层下标。
@visibleForTesting
int? pickTopVisibleFloorIndex(
  List<({int index, double top, double bottom})> items, {
  double anchor = 0,
}) {
  if (items.isEmpty) return null;
  // 优先选覆盖视口锚线（top <= anchor < bottom）的楼层
  ({int index, double top, double bottom})? spanning;
  for (final item in items) {
    if (item.top <= anchor && item.bottom > anchor) {
      if (spanning == null || item.top > spanning.top) {
        spanning = item;
      }
    }
  }
  if (spanning != null) return spanning.index;

  // 若顶部有内边距导致尚无元素跨越锚线，取锚线下方离顶边最近的楼层
  ({int index, double top, double bottom})? below;
  for (final item in items) {
    if (item.top >= anchor) {
      if (below == null || item.top < below.top) {
        below = item;
      }
    }
  }
  if (below != null) return below.index;

  // 兜底：全部都在锚线上方时取最靠近锚线的一层
  var nearest = items.first;
  for (final item in items.skip(1)) {
    if (item.bottom > nearest.bottom) {
      nearest = item;
    }
  }
  return nearest.index;
}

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
    this.targetFloor,
    this.reportTargetFloor = true,
    this.onTargetFloorHandled,
    this.onJumpToFloor,
    this.onJumpToPage,
    this.onVisibleFloorChanged,
    this.onUserScrollStart,
  });

  final int tid;
  final int page;
  final int? authorid;

  /// 页面加载完成后需要滚动（及可选高亮）定位的楼层目标（支持 pid 或 lou）。
  final TopicFloorTarget? targetFloor;

  /// 定位到 [targetFloor] 后是否立即上报阅读位置；为 `false` 时等用户滚动或翻页后再上报
  /// （例如从书签、回复链接进入时不应覆盖原有续读进度）。
  final bool reportTargetFloor;

  /// 目标楼层定位触发完成后的回调，用于清除一次性定位状态。
  final VoidCallback? onTargetFloorHandled;

  /// 跳转原楼层回调，参数为楼层号（lou）
  final ValueChanged<int>? onJumpToFloor;

  /// 跳转指定页码回调，参数为 1-based 页码（非末页上拉翻页、末页上拉刷新跨入下一页时触发；
  /// 为 `null` 时禁用上拉自动翻页，底部上拉仅刷新当前页）。
  final ValueChanged<int>? onJumpToPage;

  /// 滚动停稳或翻页后上报当前视口顶部正在阅读的楼层 `(page, lou, pid)`。
  /// 为 `null` 时不采集阅读进度（例如「只看某人」模式）。
  final void Function(int page, int? lou, int? pid)? onVisibleFloorChanged;

  /// 用户开始主动垂直滚动时通知外层（可用于自动收起续读提示条）。
  final VoidCallback? onUserScrollStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final scrollController = useScrollController();
    final viewportKey = useMemoized(GlobalKey.new);
    final loadStatus = useListLoadStatus();
    final replyWidgetCache = useRef(<String, Widget>{});
    final cachedReplyList = useRef<List<Reply>?>(null);
    final activeLocateTarget = useRef<TopicFloorTarget?>(null);
    final locateSeq = useRef(0);
    final highlightedPosition = useValueNotifier<int?>(null);
    final floorContexts = useRef(<int, BuildContext>{});
    final handledTarget = useRef<TopicFloorTarget?>(null);
    final highlightTimer = useRef<Timer?>(null);
    final recheckTimers = useRef<List<Timer>>([]);
    final hasUserScrolled = useRef(false);
    // 本次页激活是否由目标定位接管（防止目标定位清空 targetFloor 后回退覆盖为页首）。
    final hadTargetOnActivation = useRef(false);
    // 本次页激活是否已上报过位置（切离本页后重置，支持预加载/缓存页再次滑入时更新进度）。
    final reportedForActivation = useRef(false);
    final detailProviderKey = (tid: tid, authorid: authorid);
    final providerKey = (tid: tid, page: page, authorid: authorid);
    final state = ref.watch(topicSinglePageProvider(providerKey));
    final isCurrentPage = ref.watch(
      topicDetailProvider(detailProviderKey)
          .select((s) => s.currentPage == page),
    );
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
    final hasValidTarget = targetFloor?.isValid ?? false;
    // 带目标楼层的首屏不走 EasyRefresh 下拉头回弹，避免回弹动画打断楼层滚动定位。
    final needsSilentInitialLoad = hasValidTarget && needsInitialLoad;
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

    void reportCurrentVisibleFloor() {
      final callback = onVisibleFloorChanged;
      final replies = state.replyList;
      if (callback == null || replies.isEmpty) return;
      final viewportObject = viewportKey.currentContext?.findRenderObject();
      if (viewportObject is! RenderBox || !viewportObject.attached) return;

      final visibleItems = <({int index, double top, double bottom})>[];
      for (final entry in floorContexts.value.entries) {
        final index = entry.key;
        final ctx = entry.value;
        if (index < 0 || index >= replies.length || !ctx.mounted) continue;
        final ro = ctx.findRenderObject();
        if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
        final offset = ro.localToGlobal(Offset.zero, ancestor: viewportObject);
        visibleItems.add((
          index: index,
          top: offset.dy,
          bottom: offset.dy + ro.size.height,
        ));
      }
      final topIndex = pickTopVisibleFloorIndex(visibleItems, anchor: 12);
      if (topIndex == null || topIndex < 0 || topIndex >= replies.length) {
        return;
      }
      final reply = replies[topIndex];
      callback(page, reply.lou, reply.pid);
    }

    void cancelRecheckTimers() {
      for (final timer in recheckTimers.value) {
        timer.cancel();
      }
      recheckTimers.value.clear();
    }

    void cancelActiveLocate() {
      locateSeq.value++;
      activeLocateTarget.value = null;
      cancelRecheckTimers();
    }

    void startHighlight(int position) {
      highlightedPosition.value = position;
      highlightTimer.value?.cancel();
      highlightTimer.value = Timer(const Duration(milliseconds: 2200), () {
        if (context.mounted) highlightedPosition.value = null;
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
      if (targetFloor == null) {
        handledTarget.value = null;
      } else if (targetFloor!.isValid) {
        hadTargetOnActivation.value = true;
      }
      return null;
    }, [targetFloor]);

    useEffect(() {
      if (!isCurrentPage) {
        reportedForActivation.value = false;
        hadTargetOnActivation.value = false;
      }
      return null;
    }, [isCurrentPage]);

    // 普通非首页成为当前激活页且已有楼层数据时，上报当前阅读位置；
    // 若本页携带有楼层定位目标则由定位逻辑负责上报命中的精确楼层；
    // 刻意不对第 1 页未滚动时做写入，避免未点「继续阅读」时覆盖已有深页进度。
    usePostFrameEffect(() {
      if (page <= 1 ||
          !isCurrentPage ||
          reportedForActivation.value ||
          hadTargetOnActivation.value ||
          hasValidTarget ||
          state.replyList.isEmpty ||
          onVisibleFloorChanged == null) {
        return;
      }
      reportedForActivation.value = true;
      if (hasUserScrolled.value) {
        reportCurrentVisibleFloor();
      } else {
        final first = state.replyList.first;
        onVisibleFloorChanged!(page, first.lou, first.pid);
      }
    }, [page, isCurrentPage, state.replyList, hasValidTarget]);

    usePostFrameEffect(() {
      final target = targetFloor;
      if (target == null ||
          !target.isValid ||
          state.replyList.isEmpty ||
          handledTarget.value == target) {
        return;
      }
      hadTargetOnActivation.value = true;
      final targetIndex = resolveTargetFloorIndex(state.replyList, target);
      if (targetIndex == null) {
        handledTarget.value = target;
        activeLocateTarget.value = null;
        onTargetFloorHandled?.call();
        return;
      }
      if (activeLocateTarget.value == target) {
        return;
      }

      activeLocateTarget.value = target;
      final currentSeq = ++locateSeq.value;

      void reportLocatedFloor(Reply matchedReply) {
        reportedForActivation.value = true;
        if (!reportTargetFloor) return;
        onVisibleFloorChanged?.call(page, matchedReply.lou, matchedReply.pid);
      }

      void finishLocate() {
        if (!context.mounted) return;
        if (activeLocateTarget.value == target &&
            locateSeq.value == currentSeq) {
          activeLocateTarget.value = null;
        }
      }

      bool isLocateStillActive() {
        return context.mounted &&
            locateSeq.value == currentSeq &&
            activeLocateTarget.value == target &&
            ref.read(topicDetailProvider(detailProviderKey)).currentPage ==
                page;
      }

      void runLocateAttempt(int attempt) {
        if (!isLocateStillActive()) {
          finishLocate();
          return;
        }
        final latestReplies = ref
            .read(topicSinglePageProvider(providerKey))
            .replyList;
        final resolvedIndex = resolveTargetFloorIndex(latestReplies, target);
        if (resolvedIndex == null) {
          handledTarget.value = target;
          finishLocate();
          onTargetFloorHandled?.call();
          return;
        }
        final targetContext = floorContexts.value[resolvedIndex];
        if (targetContext != null && targetContext.mounted) {
          handledTarget.value = target;
          startHighlight(resolvedIndex);
          reportLocatedFloor(latestReplies[resolvedIndex]);
          cancelRecheckTimers();
          onTargetFloorHandled?.call();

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
              // 在短窗口内做两次轻量二次校准；每次均基于最新回复列表重新解析下标。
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
                    final currentReplies = ref
                        .read(topicSinglePageProvider(providerKey))
                        .replyList;
                    final recheckIndex = resolveTargetFloorIndex(
                      currentReplies,
                      target,
                    );
                    final ctx = recheckIndex == null
                        ? null
                        : floorContexts.value[recheckIndex];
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
          for (final entry in floorContexts.value.entries) {
            if (!entry.value.mounted) continue;
            final idx = entry.key;
            if (minMountedIndex == null || idx < minMountedIndex) {
              minMountedIndex = idx;
            }
            if (maxMountedIndex == null || idx > maxMountedIndex) {
              maxMountedIndex = idx;
            }
          }
          final nextOffset = computeLocateApproachOffset(
            targetIndex: resolvedIndex,
            itemCount: latestReplies.length,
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

        handledTarget.value = target;
        finishLocate();
        startHighlight(resolvedIndex);
        reportLocatedFloor(latestReplies[resolvedIndex]);
        onTargetFloorHandled?.call();
      }

      runLocateAttempt(0);
    }, [targetFloor, state.replyList]);

    // 绑定缓存到当前 replyList 实例，避免刷新在途发生重建（如键盘收起）回填旧楼层 Widget，
    // 同时取消针对旧列表实例的延迟二次校准，防止下标错位。
    if (!identical(cachedReplyList.value, state.replyList)) {
      if (cachedReplyList.value != null && activeLocateTarget.value != null) {
        cancelActiveLocate();
      }
      replyWidgetCache.value.clear();
      cachedReplyList.value = state.replyList;
    }

    Future<TopicSinglePageState?> refreshPage({
      bool joinInFlight = false,
    }) async {
      final notifier = ref.read(topicSinglePageProvider(providerKey).notifier);
      try {
        final next = await (joinInFlight
            ? notifier.ensureLoaded()
            : notifier.refresh());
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
      // 加载途中才设置目标楼层时，沿用下拉刷新已发出的请求。
      unawaited(refreshPage(joinInFlight: true));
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

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) {
          cancelActiveLocate();
          hasUserScrolled.value = true;
          onUserScrollStart?.call();
        } else if (notification is ScrollEndNotification &&
            hasUserScrolled.value &&
            activeLocateTarget.value == null &&
            isCurrentPage) {
          // 视图仍有效时立即采集并保存（Provider 内置按位置去重），避免退出页面时卸载失步丢进度。
          reportCurrentVisibleFloor();
        }
        return false;
      },
      child: EasyRefresh(
        controller: refreshController,
        header: isApple ? const AppCupertinoRefreshHeader() : null,
        triggerAxis: Axis.vertical,
        refreshOnStart: !hasValidTarget && needsInitialLoad,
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
              key: viewportKey,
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
                highlightedPosition: highlightedPosition,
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
    required ValueListenable<int?> highlightedPosition,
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
      position: position,
      highlightedPosition: highlightedPosition,
      floorContexts: floorContexts,
      child: InlineAudioFloorScope(
        floor: (page: page, pid: reply.pid, lou: reply.lou),
        child: _buildReplyWidget(
          position,
          reply,
          state,
          blockFilter,
          quoteBodyByPid,
          resolver,
          replyWidgetCache,
        ),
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
      topicSubject: state.topic?.subject,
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
/// - 通过 [floorContexts] 按列表下标注册已挂载楼层的 `BuildContext`，无需动态增删 `KeyedSubtree`；
/// - 仅在内部订阅 [highlightedPosition]，高亮淡入淡出不触发整页和兄弟楼层重建。
class _TopicFloorSlot extends StatefulWidget {
  const _TopicFloorSlot({
    required this.position,
    required this.highlightedPosition,
    required this.floorContexts,
    required this.child,
  });

  final int position;
  final ValueListenable<int?> highlightedPosition;
  final Map<int, BuildContext> floorContexts;
  final Widget child;

  @override
  State<_TopicFloorSlot> createState() => _TopicFloorSlotState();
}

class _TopicFloorSlotState extends State<_TopicFloorSlot> {
  @override
  void initState() {
    super.initState();
    _register(widget.position);
  }

  @override
  void didUpdateWidget(covariant _TopicFloorSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position ||
        !identical(oldWidget.floorContexts, widget.floorContexts)) {
      _unregister(oldWidget.position, oldWidget.floorContexts);
      _register(widget.position);
    }
  }

  @override
  void dispose() {
    _unregister(widget.position, widget.floorContexts);
    super.dispose();
  }

  void _register(int position) {
    widget.floorContexts[position] = context;
  }

  void _unregister(int position, Map<int, BuildContext> map) {
    if (identical(map[position], context)) {
      map.remove(position);
    }
  }

  @override
  Widget build(BuildContext context) {
    final position = widget.position;
    return ValueListenableBuilder<int?>(
      valueListenable: widget.highlightedPosition,
      child: widget.child,
      builder: (context, activePosition, child) {
        final isHighlighted = activePosition == position;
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
