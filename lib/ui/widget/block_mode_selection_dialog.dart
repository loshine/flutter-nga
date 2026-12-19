import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

class BlockModeSelectionDialog extends ConsumerWidget {
  const BlockModeSelectionDialog({super.key, this.embedded = false});

  final bool embedded;

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const BlockModeSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(blocklistSettingsProvider);
    final notifier = ref.read(blocklistSettingsProvider.notifier);

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: 20,
      child: M3SelectionSheet(
        title: "选择屏蔽模式",
        children: [
          for (final mode in BlockMode.values)
            M3SelectionOptionTile(
              title: mode.name,
              selected: state.blockMode == mode,
              onTap: () => notifier.updateBlockMode(mode),
            ),
        ],
      ),
    );
  }
}
