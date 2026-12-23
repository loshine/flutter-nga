import 'dart:async';

import 'package:collection/collection.dart';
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
import 'package:flutter_nga/ui/widget/favourite_folder_picker.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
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

    Future<void> loadFolders() =>
        ref.read(favouriteFolderListProvider.notifier).reload();

    usePostFrameEffect(loadFolders, [accountSession]);

    final pickedFolder = folders?.firstWhereOrNull(
      (folder) => folder.id == pickedFolderId.value,
    );
    final folderId = (pickedFolder ?? folders?.firstOrNull)?.id;

    // 单双栏切换会改变列表所在的子树，用 GlobalKey 保留已加载的分页与撤销状态。
    final listKey = useMemoized(GlobalKey.new, [folderId]);

    final current = selectedTopic.value;
    final (:listed, :favourited) = folderId == null || current == null
        ? (listed: false, favourited: false)
        : ref.watch(
            favouriteTopicListProvider(folderId).select((state) {
              final items = state.list.where((t) => t.tid == current.tid);
              return (
                listed: items.isNotEmpty,
                // 只收藏了单条回复时，帖子本身并未收藏，详情页不能显示为已收藏。
                favourited: items.any((t) => t.favouriteKey.pid == null),
              );
            }),
          );
    final activeSelected = listed ? current : null;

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
      Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
        'tid': '$tid',
        if (topic.fid != null) 'fid': '${topic.fid}',
        if (subject != null && subject.isNotEmpty) 'subject': subject,
        if (topic.favouriteKey.pid == null) 'favfolder': '$folderId',
      });
    }

    void pickFolder(int id) {
      pickedFolderId.value = id;
      if (id != folderId) selectedTopic.value = null;
    }

    Widget buildBody(bool isTwoPane) {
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
          _FavouriteFolderBar(
            folders: folders,
            selectedId: folderId,
            onSelected: pickFolder,
          ),
          Expanded(
            child: _FavouriteFolderTopicList(
              key: listKey,
              folderId: folderId,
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
      masterBuilder: (_, isTwoPane) => AppScaffold(
        embedded: embedded,
        showAppBar: showAppBar,
        leading: leading,
        title: const Text('帖子收藏'),
        body: buildBody(isTwoPane),
      ),
      detailBuilder: (context) => TopicDetailPane(
        selected: activeSelected,
        favouriteFolderId: favourited ? folderId : null,
        emptySubtitle: '从左侧收藏列表选择一篇帖子查看详情',
        onClose: () => selectedTopic.value = null,
      ),
    );
  }
}

enum _FavouriteMenuAction { move, remove }

enum _FolderMenuAction { setDefault, rename, togglePublic, delete }

/// 收藏夹名称，后面用图标标出公开或私密。
class _FavouriteFolderLabel extends StatelessWidget {
  const _FavouriteFolderLabel({required this.folder});

  final FavouriteFolder folder;

  @override
  Widget build(BuildContext context) {
    final isPublic = folder.isPublic;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Dimen.spacingXS,
      children: [
        Text(folder.name),
        Icon(
          isPublic ? AppIcons.public(context) : AppIcons.lock(context),
          size: 14,
          color: DefaultTextStyle.of(context).style.color,
          semanticLabel: isPublic ? '公开' : '私密',
        ),
      ],
    );
  }
}

/// 收藏夹切换栏，标出默认夹与公开状态，放不下时横向滚动。长按（或右键）收藏夹弹出管理菜单，
/// 末尾的按钮管理当前查看的收藏夹。
class _FavouriteFolderBar extends ConsumerWidget {
  const _FavouriteFolderBar({
    required this.folders,
    required this.selectedId,
    required this.onSelected,
  });

  final List<FavouriteFolder> folders;
  final int selectedId;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void manage(FavouriteFolder folder, Offset position) =>
        _manageFolder(context, ref, folder, position);

    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: Dimen.spacingL,
              vertical: Dimen.spacingS,
            ),
            child: Row(
              spacing: Dimen.spacingS,
              children: [
                for (final folder in folders)
                  GestureDetector(
                    key: ValueKey(folder.id),
                    onLongPressStart: (details) {
                      Feedback.forLongPress(context);
                      manage(folder, details.globalPosition);
                    },
                    onSecondaryTapDown: (details) =>
                        manage(folder, details.globalPosition),
                    child: ChoiceChip(
                      avatar: folder.isDefault
                          ? Icon(
                              AppIcons.star(context, filled: true),
                              semanticLabel: '默认收藏夹',
                            )
                          : null,
                      label: _FavouriteFolderLabel(folder: folder),
                      selected: folder.id == selectedId,
                      showCheckmark: false,
                      onSelected: (_) => onSelected(folder.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Builder(
          builder: (buttonContext) => IconButton(
            tooltip: '管理收藏夹',
            icon: Icon(AppIcons.more(context)),
            onPressed: () {
              final box = buttonContext.findRenderObject()! as RenderBox;
              manage(
                folders.firstWhere((folder) => folder.id == selectedId),
                box.localToGlobal(box.size.bottomRight(Offset.zero)),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 删除当前查看的收藏夹后，页面会自动回到默认收藏夹。
  Future<void> _manageFolder(
    BuildContext context,
    WidgetRef ref,
    FavouriteFolder folder,
    Offset position,
  ) async {
    final FavouriteFolder(:id, :name, :isDefault, :isPublic) = folder;
    final notifier = ref.read(favouriteFolderListProvider.notifier);

    final action = await showAppActionMenu<_FolderMenuAction>(
      context: context,
      title: name,
      globalPosition: position,
      actions: [
        if (!isDefault)
          AppMenuAction(
            value: _FolderMenuAction.setDefault,
            label: '设为默认',
            icon: AppIcons.star(context),
          ),
        AppMenuAction(
          value: _FolderMenuAction.rename,
          label: '重命名',
          icon: AppIcons.edit(context),
        ),
        AppMenuAction(
          value: _FolderMenuAction.togglePublic,
          label: isPublic ? '设为私密' : '设为公开',
          icon: isPublic ? AppIcons.lock(context) : AppIcons.public(context),
        ),
        AppMenuAction(
          value: _FolderMenuAction.delete,
          label: '删除',
          icon: AppIcons.delete(context),
          destructive: true,
        ),
      ],
    );
    if (action == null || !context.mounted) return;

    try {
      switch (action) {
        case _FolderMenuAction.setDefault:
          // 未手动选过时页面跟随默认夹，先固定当前夹，避免列表突然切换。
          onSelected(selectedId);
          await notifier.setDefaultFolder(id);
          AppToast.success('已将「$name」设为默认收藏夹');
        case _FolderMenuAction.rename:
          final newName = await showM3TextInputDialog(
            context,
            title: '重命名收藏夹',
            initialValue: name,
            hintText: '收藏夹名称',
            validator: _validateFolderName,
          );
          if (newName == null || newName == name) return;
          await notifier.renameFolder(id, newName);
          AppToast.success('已重命名为「$newName」');
        case _FolderMenuAction.togglePublic:
          await notifier.setFolderPublic(id, isPublic: !isPublic);
          AppToast.success(
            isPublic ? '已将「$name」设为私密' : '已将「$name」设为公开，其他用户可以查看',
          );
        case _FolderMenuAction.delete:
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (_) => M3ConfirmDialog(
              title: '删除收藏夹',
              content:
                  '确定删除「$name」吗？夹内的收藏会一并删除，且无法恢复。'
                  '${isDefault && folders.length > 1 ? '删除后，最新建的收藏夹会成为默认收藏夹。' : ''}',
              confirmText: '删除',
              destructive: true,
            ),
          );
          if (confirmed != true) return;
          await notifier.deleteFolder(id);
          AppToast.success('已删除「$name」');
      }
    } catch (err) {
      AppToast.error(err);
    }
  }

  /// 服务端最多接受 100 字节 GBK，超出时报错。HTML 特殊字符按转义后计算，
  /// 这里不细算，交给服务端提示。
  static ({String? value, String? error}) _validateFolderName(String input) {
    final name = input.trim();
    if (name.isEmpty) return (value: null, error: '名称不能为空');
    if (code_utils.encodeForGbkSubmit(name) != name) {
      return (value: null, error: '名称不能包含 Emoji 等特殊字符');
    }
    if (code_utils.gbkSubmitByteLength(name) > 100) {
      return (value: null, error: '名称过长，最多 50 个汉字');
    }
    return (value: name, error: null);
  }
}

/// 单个收藏夹的帖子列表。切换收藏夹时整体重建，刷新、分页与撤销状态互不影响，
/// 待删条目在卸载时提交。
class _FavouriteFolderTopicList extends HookConsumerWidget {
  const _FavouriteFolderTopicList({
    super.key,
    required this.folderId,
    required this.selectedTid,
    required this.onTopicTap,
    required this.onTopicRemoved,
    required this.onReload,
  });

  final int folderId;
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
        context,
        message: '已取消收藏',
        onUndo: () => notifier.undoDeletion(topic),
        onCommit: () => notifier.commitDeletion(topic),
      );
    }

    Future<void> move(Topic topic) async {
      final tid = topic.tid;
      if (tid == null) return;
      final choice = await showFavouriteFolderPicker(
        context,
        moving: true,
        currentId: folderId,
      );
      if (choice == null || !context.mounted) return;
      onTopicRemoved(tid);
      try {
        final folder = await notifier.moveTopic(topic, choice.folder);
        AppToast.success(favouriteSavedMessage(folder, moved: true));
      } catch (err) {
        AppToast.error(err);
      }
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
              return AppMoreMenuAnchor<_FavouriteMenuAction>(
                key: ValueKey(topic.favouriteKey),
                titleBuilder: () => topic.unescapedSubject,
                onSelected: (action) => switch (action) {
                  _FavouriteMenuAction.move => move(topic),
                  _FavouriteMenuAction.remove => remove(topic),
                },
                actions: [
                  AppMenuAction(
                    value: _FavouriteMenuAction.move,
                    label: '移动到收藏夹',
                    icon: AppIcons.moveToFolder(context),
                  ),
                  AppMenuAction(
                    value: _FavouriteMenuAction.remove,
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
