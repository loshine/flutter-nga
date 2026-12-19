import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

class LineHeightSelectionDialog extends ConsumerWidget {
  const LineHeightSelectionDialog({super.key, this.embedded = false});

  final bool embedded;

  static const _lineHeights = [
    CustomLineHeight.NORMAL,
    CustomLineHeight.MEDIUM,
    CustomLineHeight.LARGE,
    CustomLineHeight.XLARGE,
    CustomLineHeight.XXLARGE,
  ];

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const LineHeightSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(interfaceSettingsProvider);
    final notifier = ref.read(interfaceSettingsProvider.notifier);

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: 20,
      child: M3SelectionSheet(
        title: "选择行间距",
        children: [
          for (final e in _lineHeights)
            M3SelectionOptionTile(
              title: e.nameWithSize,
              selected: state.lineHeight == e,
              onTap: () => notifier.setLineHeight(e.index),
            ),
        ],
      ),
    );
  }
}
