import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';

/// 选择收藏夹，取消时返回 null。[currentId] 为帖子当前所在的收藏夹，不可再选。
Future<FavouriteTarget?> showFavouriteFolderPicker(
  BuildContext context, {
  required bool moving,
  int? currentId,
}) => showM3SelectionSheet<FavouriteTarget>(
  context: context,
  builder: (_) => _FavouriteFolderPicker(moving: moving, currentId: currentId),
);

/// 输入收藏夹名称，取消时返回 null；[allowEmpty] 为 true 时可以返回空字符串。
Future<String?> showFavouriteFolderNameDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  bool allowEmpty = false,
}) => showM3TextInputDialog(
  context,
  title: title,
  initialValue: initialValue,
  hintText: allowEmpty ? '收藏夹名称，留空则自动命名' : '收藏夹名称',
  validator: (input) => _validateFolderName(input, allowEmpty: allowEmpty),
);

/// 服务端最多接受 100 字节 GBK，超出时报错。HTML 特殊字符按转义后计算，
/// 这里不细算，交给服务端提示。
({String? value, String? error}) _validateFolderName(
  String input, {
  required bool allowEmpty,
}) {
  final name = input.trim();
  if (name.isEmpty && !allowEmpty) return (value: null, error: '名称不能为空');
  if (code_utils.encodeForGbkSubmit(name) != name) {
    return (value: null, error: '名称不能包含 Emoji 等特殊字符');
  }
  if (code_utils.gbkSubmitByteLength(name) > 100) {
    return (value: null, error: '名称过长，最多 50 个汉字');
  }
  return (value: name, error: null);
}

class _FavouriteFolderPicker extends HookConsumerWidget {
  const _FavouriteFolderPicker({required this.moving, required this.currentId});

  final bool moving;
  final int? currentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(favouriteFolderListProvider);
    final folders = state.folders;

    Future<void> load() =>
        ref.read(favouriteFolderListProvider.notifier).reload();

    usePostFrameEffect(load, const []);

    void pick(FavouriteTarget target) =>
        Navigator.of(context).pop<FavouriteTarget>(target);

    // 取消输入时停留在面板，可以改选其他收藏夹。
    Future<void> pickNew() async {
      final name = await showFavouriteFolderNameDialog(
        context,
        title: '新建收藏夹',
        allowEmpty: true,
      );
      if (name == null || !context.mounted) return;
      pick(NewFolderTarget(name: name.isEmpty ? null : name));
    }

    return M3SelectionSheet(
      title: moving ? '移动到收藏夹' : '收藏到',
      closeLabel: '取消',
      selectOnArrowNavigation: false,
      children: [
        if (folders != null) ...[
          for (final folder in folders)
            M3SelectionOptionTile(
              key: ValueKey(folder.id),
              title: folder.name,
              subtitle: folder.isDefault ? '默认收藏夹' : null,
              selected: folder.id == currentId,
              enabled: folder.id != currentId,
              onTap: () => pick(ExistingFolderTarget(folder)),
            ),
          M3ActionListTile(
            leading: Icon(
              AppIcons.add(context),
              color: Theme.of(context).colorScheme.primary,
            ),
            label: '新建收藏夹',
            onTap: pickNew,
          ),
        ] else if (state.error case final error?) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Dimen.spacingXL,
              Dimen.spacingM,
              Dimen.spacingXL,
              Dimen.spacingM,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  AppIcons.resolve(context, Icons.cloud_off_outlined),
                  size: 32,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: Dimen.spacingS),
                Text(
                  errorMessage(error, fallback: '加载失败'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: Dimen.spacingM),
                FilledButton.tonal(onPressed: load, child: const Text('重试')),
              ],
            ),
          ),
        ] else
          const Padding(
            padding: EdgeInsets.all(Dimen.spacingXL),
            child: Center(child: AppActivityIndicator()),
          ),
      ],
    );
  }
}
