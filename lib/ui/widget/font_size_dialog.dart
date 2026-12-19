import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

class FontSizeDialog extends StatelessWidget {
  const FontSizeDialog({this.callback, this.embedded = false, super.key});

  final InputCallback? callback;
  final bool embedded;

  static const sizeList = [
    ("110%", 1.1),
    ("120%", 1.2),
    ("130%", 1.3),
    ("150%", 1.5),
    ("200%", 2.0),
    ("300%", 3.0),
    ("400%", 4.0),
    ("500%", 5.0),
  ];

  static Future<void> show(BuildContext context, {InputCallback? callback}) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => FontSizeDialog(callback: callback, embedded: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final iconColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return M3ActionListSheet(
      title: '字号',
      embedded: embedded,
      itemCount: sizeList.length,
      itemBuilder: (context, index) {
        final (label, _) = sizeList[index];
        return M3ActionListTile(
          label: label,
          leading: Icon(
            AppIcons.textFields(context),
            color: iconColor,
            size: 20,
          ),
          onTap: () {
            callback?.call('[size=$label]', '[/size]', true);
            Navigator.of(context).pop();
          },
        );
      },
    );
  }
}
