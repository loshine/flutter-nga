import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';

/// 选择结果，`folder` 为 null 表示新建收藏夹。
typedef FavouriteFolderChoice = ({FavouriteFolder? folder});

/// 选择收藏夹，取消时返回 null。[currentId] 为帖子当前所在的收藏夹，不可再选。
Future<FavouriteFolderChoice?> showFavouriteFolderPicker(
  BuildContext context, {
  required bool moving,
  int? currentId,
}) => showM3SelectionSheet<FavouriteFolderChoice>(
  context: context,
  builder: (_) => _FavouriteFolderPicker(moving: moving, currentId: currentId),
);

class _FavouriteFolderPicker extends HookConsumerWidget {
  const _FavouriteFolderPicker({required this.moving, required this.currentId});

  final bool moving;
  final int? currentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(favouriteFolderListProvider);
    final folders = state.folders;

    Future<void> load() async {
      try {
        await ref.read(favouriteFolderListProvider.notifier).refresh();
      } catch (err) {
        // 首次加载失败由面板展示错误；已有收藏夹时继续使用。
        debugPrint('加载收藏夹失败: $err');
      }
    }

    usePostFrameEffect(load, const []);

    void pick(FavouriteFolder? folder) =>
        Navigator.of(context).pop<FavouriteFolderChoice>((folder: folder));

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
              onTap: () => pick(folder),
            ),
          M3SelectionOptionTile(
            title: '新建收藏夹',
            subtitle: '由 NGA 自动命名',
            selected: false,
            isRadio: false,
            onTap: () => pick(null),
          ),
        ] else if (state.error case final error?) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Dimen.spacingXL),
            child: Text(errorMessage(error, fallback: '加载失败')),
          ),
          TextButton(onPressed: load, child: const Text('重试')),
        ] else
          const Padding(
            padding: EdgeInsets.all(Dimen.spacingXL),
            child: Center(child: AppActivityIndicator()),
          ),
      ],
    );
  }
}
