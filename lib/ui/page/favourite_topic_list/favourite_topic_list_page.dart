import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';
import 'package:flutter_nga/utils/app_snack_bar.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/route.dart';

class FavouriteTopicListPage extends HookConsumerWidget {
  const FavouriteTopicListPage({
    super.key,
    this.embedded = false,
    this.showAppBar = true,
    this.leading,
  });

  final bool embedded;
  final bool showAppBar;
  final Widget? leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final loadStatus = useListLoadStatus();
    final selectedTopic = useState<SelectedTopic?>(null);
    final state = ref.watch(favouriteTopicListProvider);
    final notifier = ref.read(favouriteTopicListProvider.notifier);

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
        final hasData = ref.read(favouriteTopicListProvider).list.isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
      }
    }

    Future<void> onLoading() async {
      try {
        final next = await notifier.loadMore();
        if (!context.mounted) return;
        if (next.page + 1 < next.maxPage) {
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

    final activeUndo = useRef<UndoSnackBarHandle?>(null);

    // 离开页面、App 退到后台/隐藏时关掉撤销提示，使待删条目立即提交
    useEffect(() {
      return () {
        if (!notifier.hasPendingDeletion) return;
        activeUndo.value?.dismiss();
        activeUndo.value = null;
        notifier.commitAllDeletions().then((err) {
          if (err != null) AppToast.error(err);
        });
      };
    }, [notifier]);
    useOnAppLifecycleStateChange((_, lifecycle) {
      if ((lifecycle == AppLifecycleState.paused ||
              lifecycle == AppLifecycleState.hidden) &&
          notifier.hasPendingDeletion) {
        activeUndo.value?.dismiss();
        activeUndo.value = null;
      }
    });

    void remove(BuildContext hostContext, Topic topic) {
      final tid = topic.tid;
      if (tid == null) return;
      if (selectedTopic.value?.tid == tid) {
        selectedTopic.value = null;
      }
      notifier.removeLocally(topic);
      activeUndo.value = AppSnackBar.undo(
        hostContext,
        message: '已取消收藏',
        onUndo: () => notifier.undoDeletion(tid),
        onCommit: () => notifier.commitDeletion(tid).catchError((err) {
          AppToast.error(err);
          return null;
        }),
      );
    }

    void selectTopic(Topic topic) {
      final tid = topic.tid;
      if (tid == null) return;
      selectedTopic.value = (
        tid: tid,
        fid: topic.fid,
        subject: topic.subject,
        authorid: null,
      );
    }

    void openFavouritedTopic(Topic topic) {
      final tid = topic.tid;
      if (tid == null) return;
      final subject = topic.subject;
      final buffer = StringBuffer('${Routes.TOPIC_DETAIL}?tid=$tid');
      if (topic.fid != null) buffer.write('&fid=${topic.fid}');
      if (subject != null && subject.isNotEmpty) {
        buffer.write('&subject=${code_utils.encodeParam(subject)}');
      }
      buffer.write('&favourited=1');
      Routes.navigateTo(context, buffer.toString());
    }

    return MasterDetailLayout(
      masterBuilder: (paneContext, isTwoPane) => AppScaffold(
        embedded: embedded,
        showAppBar: showAppBar,
        leading: leading,
        title: const Text('帖子收藏'),
        body: EasyRefresh(
          controller: refreshController,
          onRefresh: onRefresh,
          onLoad: state.enablePullUp ? onLoading : null,
          child: ListStatusSwitcher(
            status: loadStatus,
            isEmpty: state.list.isEmpty,
            emptyMessage: '暂无收藏',
            emptyIcon: Icons.favorite_border,
            onRetry: refreshController.callRefreshImmediately,
            child: ReadableListPadding(
              builder: (context, padding) => ListView.builder(
                padding: padding,
                itemCount: state.list.length,
                itemBuilder: (context, index) {
                  final topic = state.list[index];
                  return _FavouriteTopicItem(
                    key: ValueKey(topic.tid),
                    topic: topic,
                    selected:
                        isTwoPane && selectedTopic.value?.tid == topic.tid,
                    onTap: () => isTwoPane
                        ? selectTopic(topic)
                        : openFavouritedTopic(topic),
                    onRemove: () => remove(paneContext, topic),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      detailBuilder: (context) {
        final current = selectedTopic.value;
        final activeSelected =
            current != null && state.list.any((t) => t.tid == current.tid)
            ? current
            : null;
        return TopicDetailPane(
          selected: activeSelected,
          initiallyFavourited: true,
          emptySubtitle: '从左侧收藏列表选择一篇帖子查看详情',
          onClose: () => selectedTopic.value = null,
        );
      },
    );
  }
}

/// 收藏条目：行尾菜单是主入口，左滑和长按是快捷方式。
class _FavouriteTopicItem extends StatefulWidget {
  const _FavouriteTopicItem({
    super.key,
    required this.topic,
    required this.onRemove,
    this.onTap,
    this.selected = false,
  });

  final Topic topic;
  final VoidCallback onRemove;
  final VoidCallback? onTap;
  final bool selected;

  @override
  State<_FavouriteTopicItem> createState() => _FavouriteTopicItemState();
}

class _FavouriteTopicItemState extends State<_FavouriteTopicItem> {
  final _menuKey = GlobalKey<AppMoreMenuButtonState<String>>();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey('dismiss-${widget.topic.tid}'),
      direction: DismissDirection.endToStart,
      onUpdate: AppHaptics.onDismissUpdate,
      onDismissed: (_) => widget.onRemove(),
      background: Container(
        color: colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Icon(
          AppIcons.delete(context),
          color: colorScheme.onErrorContainer,
          semanticLabel: '取消收藏',
        ),
      ),
      child: TopicListItemWidget(
        topic: widget.topic,
        selected: widget.selected,
        onTap: widget.onTap,
        // 长按弹出与行尾按钮相同的菜单
        onLongPress: () => _menuKey.currentState?.showMenu(),
        trailing: AppMoreMenuButton<String>(
          key: _menuKey,
          tooltip: '更多操作',
          onSelected: (_) => widget.onRemove(),
          actions: [
            AppMenuAction(
              value: 'remove',
              label: '取消收藏',
              icon: AppIcons.delete(context),
              destructive: true,
            ),
          ],
        ),
      ),
    );
  }
}
