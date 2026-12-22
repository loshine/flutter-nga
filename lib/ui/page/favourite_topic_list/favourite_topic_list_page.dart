import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/hooks/undo_snack_bar_hook.dart';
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
    final accountSession = ref.watch(accountSessionVersionProvider);
    final folderState = ref.watch(favouriteFolderListProvider);
    final folders = folderState.folders;
    // 用户手动选中的收藏夹；为 null 或已不存在时显示默认收藏夹。
    final pickedFolderId = useState<int?>(null);
    final selectedTopic = useState<SelectedTopic?>(null);

    Future<void> loadFolders() async {
      try {
        await ref.read(favouriteFolderListProvider.notifier).refresh();
      } catch (err) {
        // 首次加载失败由页面展示错误；已有收藏夹时继续使用，列表请求会自行报错。
        debugPrint('加载收藏夹失败: $err');
      }
    }

    usePostFrameEffect(loadFolders, [accountSession]);

    final folderId = folders == null
        ? null
        : folders.any((folder) => folder.id == pickedFolderId.value)
        ? pickedFolderId.value
        : FavouriteFolder.defaultOf(folders)?.id;

    final current = selectedTopic.value;
    final activeSelected =
        folderId != null &&
            current != null &&
            ref.watch(
              favouriteTopicListProvider(folderId).select(
                (state) => state.list.any((topic) => topic.tid == current.tid),
              ),
            )
        ? current
        : null;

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
      buffer.write('&favfolder=$folderId');
      Routes.navigateTo(context, buffer.toString());
    }

    void pickFolder(BuildContext paneContext, int id) {
      if (id == folderId) return;
      // 先关闭撤销提示，让待删条目按原收藏夹提交。
      ScaffoldMessenger.of(paneContext).hideCurrentSnackBar();
      selectedTopic.value = null;
      pickedFolderId.value = id;
    }

    Widget buildBody(BuildContext paneContext, bool isTwoPane) {
      if (folders == null) {
        final error = folderState.error;
        if (error == null) return const Center(child: AppActivityIndicator());
        return ListStatusView.error(
          error,
          onRetry: loadFolders,
          scrollable: true,
        );
      }
      if (folderId == null) {
        return ListStatusView(
          icon: Icons.favorite_border,
          message: '暂无收藏',
          onRetry: loadFolders,
          scrollable: true,
        );
      }
      return Column(
        children: [
          if (folders.length > 1)
            _FavouriteFolderBar(
              folders: folders,
              selectedId: folderId,
              onSelected: (id) => pickFolder(paneContext, id),
            ),
          Expanded(
            child: _FavouriteFolderTopicList(
              key: ValueKey(folderId),
              folderId: folderId,
              hostContext: paneContext,
              selectedTid: isTwoPane ? activeSelected?.tid : null,
              onTopicTap: isTwoPane ? selectTopic : openFavouritedTopic,
              onTopicRemoved: (tid) {
                if (selectedTopic.value?.tid == tid) selectedTopic.value = null;
              },
              onReload: loadFolders,
            ),
          ),
        ],
      );
    }

    return MasterDetailLayout(
      masterBuilder: (paneContext, isTwoPane) => AppScaffold(
        embedded: embedded,
        showAppBar: showAppBar,
        leading: leading,
        title: const Text('帖子收藏'),
        body: buildBody(paneContext, isTwoPane),
      ),
      detailBuilder: (context) => TopicDetailPane(
        selected: activeSelected,
        favouriteFolderId: folderId,
        emptySubtitle: '从左侧收藏列表选择一篇帖子查看详情',
        onClose: () => selectedTopic.value = null,
      ),
    );
  }
}

/// 收藏夹切换栏：默认收藏夹排在最前，其余保持服务端顺序，放不下时横向滚动。
class _FavouriteFolderBar extends StatelessWidget {
  const _FavouriteFolderBar({
    required this.folders,
    required this.selectedId,
    required this.onSelected,
  });

  final List<FavouriteFolder> folders;
  final int selectedId;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final ordered = [
      ...folders.where((folder) => folder.isDefault),
      ...folders.where((folder) => !folder.isDefault),
    ];
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: Dimen.spacingL,
          vertical: Dimen.spacingS,
        ),
        child: Row(
          spacing: Dimen.spacingS,
          children: [
            for (final folder in ordered)
              ChoiceChip(
                key: ValueKey(folder.id),
                label: Text(folder.name),
                selected: folder.id == selectedId,
                showCheckmark: false,
                onSelected: (_) => onSelected(folder.id),
              ),
          ],
        ),
      ),
    );
  }
}

/// 单个收藏夹的帖子列表。以收藏夹 id 为 key，切换时整体重建，
/// 刷新、分页与撤销状态互不影响，待删条目由卸载流程提交。
class _FavouriteFolderTopicList extends HookConsumerWidget {
  const _FavouriteFolderTopicList({
    super.key,
    required this.folderId,
    required this.hostContext,
    required this.selectedTid,
    required this.onTopicTap,
    required this.onTopicRemoved,
    required this.onReload,
  });

  final int folderId;

  /// 展示撤销提示的宿主，双栏布局下位于列表栏内。
  final BuildContext hostContext;
  final int? selectedTid;
  final ValueChanged<Topic> onTopicTap;
  final ValueChanged<int> onTopicRemoved;

  /// 用户下拉或重试时同步刷新收藏夹列表。
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final loadStatus = useListLoadStatus();
    final initialRefresh = useRef(true);
    final provider = favouriteTopicListProvider(folderId);
    final state = ref.watch(provider);
    final notifier = ref.read(provider.notifier);

    Future<void> onRefresh() async {
      // 首次加载时收藏夹列表刚取过，不重复请求。
      if (!initialRefresh.value) unawaited(onReload());
      initialRefresh.value = false;
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
        refreshController.resetFooter();
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishRefresh(IndicatorResult.fail);
        final hasData = ref.read(provider).list.isNotEmpty;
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

    final showUndo = useUndoSnackBar(
      hasPending: () => notifier.hasPendingDeletion,
      commitAll: notifier.commitAllDeletions,
      keys: [notifier],
    );

    void remove(Topic topic) {
      final tid = topic.tid;
      if (tid == null) return;
      onTopicRemoved(tid);
      notifier.removeLocally(topic);
      showUndo(
        hostContext,
        message: '已取消收藏',
        onUndo: () => notifier.undoDeletion(tid),
        onCommit: () => notifier.commitDeletion(tid),
      );
    }

    return EasyRefresh(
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
              return AppMoreMenuAnchor<String>(
                key: ValueKey(topic.tid),
                titleBuilder: () => topic.unescapedSubject,
                onSelected: (_) => remove(topic),
                actions: [
                  AppMenuAction(
                    value: 'remove',
                    label: '取消收藏',
                    icon: AppIcons.delete(context),
                    destructive: true,
                  ),
                ],
                builder: (context, showMenu, menuButton) => TopicListItemWidget(
                  topic: topic,
                  selected: selectedTid != null && selectedTid == topic.tid,
                  onTap: () => onTopicTap(topic),
                  onLongPress: showMenu,
                  trailing: menuButton,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
