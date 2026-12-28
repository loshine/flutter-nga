import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_cupertino_refresh.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_history_list_item_widget.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/hooks/undo_snack_bar_hook.dart';
import 'package:flutter_nga/utils/link_actions.dart';
import 'package:flutter_nga/utils/nga_links.dart';

enum _HistoryMenuAction { copyLink, openInBrowser, delete }

class TopicHistoryListPage extends HookConsumerWidget {
  const TopicHistoryListPage({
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
    final selectedHistory = useState<({int? id, SelectedTopic topic})?>(null);
    final historyState = ref.watch(topicHistoryListProvider);
    final notifier = ref.read(topicHistoryListProvider.notifier);

    ref.listen(topicHistoryListProvider, (_, next) {
      if (next.isEmpty) {
        selectedHistory.value = null;
      }
    });

    Future<void> onRefresh() async {
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
        refreshController.resetFooter();
      } catch (err) {
        if (!context.mounted) return;
        final hasData = !ref.read(topicHistoryListProvider).isEmpty;
        final shownInlineError =
            !context.isAppleStyle && loadStatus.fail(err, hasData: hasData);
        if (!shownInlineError) AppToast.error(err);
        refreshController.finishRefresh(IndicatorResult.fail);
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
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishLoad(IndicatorResult.fail);
        AppToast.error(err);
      }
    }

    useInitialRefresh(refreshController);

    final isMacDesktop = context.isMacDesktopAppleStyle && showAppBar;
    final currentRoute = ModalRoute.of(context);
    final menuToken = useMemoized(Object.new);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      if (!isMacDesktop) {
        menuCommands.clearListPane(menuToken);
        return null;
      }
      menuCommands.setListPane(
        menuToken,
        MacListPaneMenuSlot(
          onRefresh: () => refreshController.callRefreshImmediately(),
          isActive: () => currentRoute?.isCurrent ?? true,
        ),
      );
      return null;
    }, [isMacDesktop, refreshController, currentRoute]);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      return () => menuCommands.clearListPane(menuToken);
    }, const []);

    final showUndo = useUndoSnackBar(
      hasPending: () => notifier.hasPendingDeletion,
      commitAll: notifier.commitAllDeletions,
      keys: [notifier],
    );

    void remove(BuildContext hostContext, TopicHistory history) {
      final id = history.id;
      if (id == null) return;
      if (selectedHistory.value?.id == id) {
        selectedHistory.value = null;
      }
      notifier.removeLocally(history);
      showUndo(
        hostContext,
        message: '已删除浏览记录',
        onUndo: () => notifier.undoDeletion(id),
        onCommit: () => notifier.commitDeletion(id),
      );
    }

    void selectHistory(TopicHistory history) {
      selectedHistory.value = (
        id: history.id,
        topic: (
          tid: history.tid,
          fid: history.fid,
          subject: history.subject,
          authorid: null,
        ),
      );
    }

    return MasterDetailLayout(
      masterBuilder: (paneContext, isTwoPane) => AppScaffold(
        embedded: embedded,
        showAppBar: showAppBar,
        leading: leading,
        extendBodyBehindAppBar: true,
        title: const Text('浏览历史'),
        actions: [
          IconButton(
            icon: Icon(AppIcons.delete(paneContext)),
            tooltip: '清空浏览历史',
            onPressed: historyState.isEmpty
                ? null
                : () => _showCleanDialog(
                    paneContext,
                    notifier,
                    refreshController,
                  ),
          ),
        ],
        body: EasyRefresh(
          controller: refreshController,
          header: paneContext.isAppleStyle
              ? const AppCupertinoRefreshHeader()
              : null,
          onRefresh: onRefresh,
          onLoad: historyState.enablePullUp ? onLoading : null,
          child: _buildChild(
            paneContext,
            historyState,
            loadStatus,
            refreshController,
            (history) => remove(paneContext, history),
            selectedHistoryId: isTwoPane ? selectedHistory.value?.id : null,
            onSelect: isTwoPane ? selectHistory : null,
          ),
        ),
      ),
      detailBuilder: (context) {
        return TopicDetailPane(
          selected: selectedHistory.value?.topic,
          emptySubtitle: '从左侧历史记录选择一篇帖子继续阅读',
          onClose: () => selectedHistory.value = null,
        );
      },
    );
  }

  Widget _buildListItem(
    BuildContext context,
    dynamic itemData,
    ValueChanged<TopicHistory> onRemove, {
    int? selectedHistoryId,
    ValueChanged<TopicHistory>? onSelect,
  }) {
    if (itemData is TopicHistory) {
      return TopicHistoryListItemWidget(
        key: ValueKey('history-${itemData.id}'),
        topicHistory: itemData,
        selected: selectedHistoryId != null && selectedHistoryId == itemData.id,
        onTap: onSelect != null ? () => onSelect(itemData) : null,
        onShowMenu: (position) =>
            _showHistoryMenu(context, itemData, position, onRemove),
      );
    } else {
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Text(
          itemData ?? "",
          style: theme.textTheme.adaptiveTitleSmallEmphasized(
            isApple: context.isAppleStyle,
            color: theme.colorScheme.primary,
          ),
        ),
      );
    }
  }

  Future<void> _showHistoryMenu(
    BuildContext context,
    TopicHistory history,
    Offset position,
    ValueChanged<TopicHistory> onRemove,
  ) async {
    final action = await showAppActionMenu<_HistoryMenuAction>(
      context: context,
      title: code_utils.unescapeHtml(history.subject),
      globalPosition: position,
      actions: [
        AppMenuAction(
          value: _HistoryMenuAction.copyLink,
          label: '复制帖子链接',
          icon: AppIcons.link(context),
        ),
        AppMenuAction(
          value: _HistoryMenuAction.openInBrowser,
          label: '在浏览器中打开',
          icon: AppIcons.browser(context),
        ),
        AppMenuAction(
          value: _HistoryMenuAction.delete,
          label: '删除记录',
          icon: AppIcons.delete(context),
          destructive: true,
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case _HistoryMenuAction.copyLink:
        await copyLink(topicWebUrl(history.tid), label: '帖子链接');
      case _HistoryMenuAction.openInBrowser:
        await openLinkInBrowser(topicWebUrl(history.tid));
      case _HistoryMenuAction.delete:
        onRemove(history);
    }
  }

  void _showCleanDialog(
    BuildContext context,
    TopicHistoryListNotifier notifier,
    EasyRefreshController refreshController,
  ) {
    showDialog(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: '清空浏览历史',
        content: '将删除本机保存的全部浏览历史与阅读进度（已保存的楼层书签不受影响），此操作不可恢复。',
        confirmText: '清空',
        destructive: true,
        onConfirm: () {
          notifier
              .clean()
              .catchError((err) {
                AppToast.error(err);
                return 0;
              })
              .whenComplete(() {
                refreshController.callRefreshImmediately();
              });
        },
      ),
    );
  }

  Widget _buildChild(
    BuildContext context,
    TopicHistoryListState historyState,
    ListLoadStatus loadStatus,
    EasyRefreshController refreshController,
    ValueChanged<TopicHistory> onRemove, {
    int? selectedHistoryId,
    ValueChanged<TopicHistory>? onSelect,
  }) {
    final listWidget = ReadableListPadding(
      builder: (context, padding) => ListView.builder(
        padding: padding,
        itemCount: historyState.list.length,
        itemBuilder: (_, position) => _buildListItem(
          context,
          historyState.list[position],
          onRemove,
          selectedHistoryId: selectedHistoryId,
          onSelect: onSelect,
        ),
      ),
    );
    if (!context.isAppleStyle) {
      return ListStatusSwitcher(
        status: loadStatus,
        isEmpty: historyState.isEmpty,
        emptyMessage: '暂无浏览历史',
        emptyIcon: Icons.history,
        onRetry: refreshController.callRefreshImmediately,
        child: listWidget,
      );
    }
    if (!historyState.isEmpty) {
      return listWidget;
    } else {
      return const CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: ListStatusView(icon: Icons.history, message: '暂无浏览历史'),
          ),
        ],
      );
    }
  }
}
