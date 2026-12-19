import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/constant.dart';

class FontColorDialog extends StatelessWidget {
  const FontColorDialog({this.callback, this.embedded = false, super.key});

  final InputCallback? callback;
  final bool embedded;

  static Future<void> show(BuildContext context, {InputCallback? callback}) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => FontColorDialog(callback: callback, embedded: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outlineVariant = Theme.of(context).colorScheme.outlineVariant;
    final entries = TEXT_COLOR_MAP.entries.toList();

    return M3ActionListSheet(
      title: '颜色',
      embedded: embedded,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        return M3ActionListTile(
          label: entry.key,
          leading: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: entry.value,
              shape: BoxShape.circle,
              border: Border.all(color: outlineVariant, width: 1),
            ),
          ),
          onTap: () {
            callback?.call('[color=${entry.key}]', '[/color]', true);
            Navigator.of(context).pop();
          },
        );
      },
    );
  }
}
