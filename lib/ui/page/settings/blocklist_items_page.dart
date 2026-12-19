import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/undo_snack_bar_hook.dart';

import 'blocklist_edit_dialog.dart';

/// 屏蔽列表通用管理页，供屏蔽关键词页与屏蔽用户页复用。
class BlocklistItemsPage extends HookConsumerWidget {
  const BlocklistItemsPage({
    super.key,
    required this.title,
    required this.deleteAllTooltip,
    required this.deleteAllTitle,
    required this.deleteAllContent,
    required this.emptyIcon,
    required this.emptyMessage,
    required this.keyPrefix,
    required this.removeMessageBuilder,
    required this.addTooltip,
    required this.addDialogTitle,
    required this.addDialogHint,
    required this.selectItems,
    required this.hasPendingDeletion,
    required this.commitAllDeletions,
    required this.removeLocally,
    required this.undoDeletion,
    required this.commitDeletion,
    required this.deleteAll,
    required this.addItem,
  });

  final String title;
  final String deleteAllTooltip;
  final String deleteAllTitle;
  final String deleteAllContent;
  final IconData emptyIcon;
  final String emptyMessage;
  final String keyPrefix;
  final String Function(String displayName) removeMessageBuilder;
  final String addTooltip;
  final String addDialogTitle;
  final String addDialogHint;
  final List<String> Function(BlocklistSettingsState state) selectItems;
  final bool Function(BlocklistSettingsNotifier notifier) hasPendingDeletion;
  final Future<Object?> Function(BlocklistSettingsNotifier notifier)
  commitAllDeletions;
  final void Function(BlocklistSettingsNotifier notifier, String item)
  removeLocally;
  final void Function(BlocklistSettingsNotifier notifier, String item)
  undoDeletion;
  final Future<String?> Function(
    BlocklistSettingsNotifier notifier,
    String item,
  )
  commitDeletion;
  final Future<String> Function(BlocklistSettingsNotifier notifier) deleteAll;
  final Future<String> Function(BlocklistSettingsNotifier notifier, String item)
  addItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    usePostFrameEffect(() {
      ref.read(blocklistSettingsProvider.notifier).load();
    });

    final items = ref.watch(blocklistSettingsProvider.select(selectItems));
    final notifier = ref.read(blocklistSettingsProvider.notifier);

    final showUndo = useUndoSnackBar(
      hasPending: () => hasPendingDeletion(notifier),
      commitAll: () => commitAllDeletions(notifier),
      keys: [notifier],
    );

    void remove(String item) {
      final displayName = code_utils.unescapeHtml(item);
      removeLocally(notifier, item);
      showUndo(
        context,
        message: removeMessageBuilder(displayName),
        onUndo: () => undoDeletion(notifier, item),
        onCommit: () => commitDeletion(notifier, item),
      );
    }

    return AppScaffold(
      title: Text(title),
      actions: [
        IconButton(
          onPressed: items.isEmpty
              ? null
              : () => _confirmDeleteAll(context, notifier),
          icon: Icon(AppIcons.delete(context)),
          tooltip: deleteAllTooltip,
        ),
      ],
      body: items.isEmpty
          ? ListStatusView(
              icon: emptyIcon,
              message: emptyMessage,
              scrollable: true,
            )
          : ReadableListPadding(
              builder: (context, padding) {
                final isApple = context.isAppleStyle;
                if (isApple) {
                  return ListView.builder(
                    padding: padding,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final displayName = code_utils.unescapeHtml(item);
                      return ListTile(
                        key: ValueKey('$keyPrefix$item'),
                        title: Text(displayName),
                        trailing: IconButton(
                          icon: Icon(AppIcons.delete(context)),
                          tooltip: '移除屏蔽',
                          onPressed: () => remove(item),
                        ),
                      );
                    },
                  );
                }
                final colorScheme = Theme.of(context).colorScheme;
                final listPadding =
                    padding + const EdgeInsets.fromLTRB(12, 12, 12, 88);
                return ListView.separated(
                  padding: listPadding,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final displayName = code_utils.unescapeHtml(item);
                    return Material(
                      color: colorScheme.surfaceContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: M3SettingsGroup.segmentedItemBorderRadius(
                          index,
                          items.length,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: ValueKey('$keyPrefix$item'),
                        title: Text(displayName),
                        trailing: IconButton(
                          icon: Icon(AppIcons.delete(context)),
                          tooltip: '移除屏蔽',
                          onPressed: () => remove(item),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
      primaryAction: AppPrimaryAction(
        tooltip: addTooltip,
        onPressed: () => _showAddDialog(context, notifier),
        icon: const Icon(Icons.add),
        appleIcon: Icon(AppIcons.add(context)),
      ),
    );
  }

  void _confirmDeleteAll(
    BuildContext context,
    BlocklistSettingsNotifier notifier,
  ) {
    showDialog(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: deleteAllTitle,
        content: deleteAllContent,
        confirmText: "全部删除",
        destructive: true,
        onConfirm: () => _deleteAll(notifier),
      ),
    );
  }

  Future<void> _deleteAll(BlocklistSettingsNotifier notifier) async {
    try {
      AppToast.success(await deleteAll(notifier));
    } catch (e) {
      AppToast.error(e);
    }
  }

  Future<void> _add(BlocklistSettingsNotifier notifier, String item) async {
    AppToast.success(await addItem(notifier, item));
  }

  void _showAddDialog(
    BuildContext context,
    BlocklistSettingsNotifier notifier,
  ) {
    showDialog(
      context: context,
      builder: (_) {
        return BlocklistEditDialog(
          title: addDialogTitle,
          inputHint: addDialogHint,
          callback: (item) => _add(notifier, item),
        );
      },
    );
  }
}
