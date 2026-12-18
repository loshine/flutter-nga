import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/font_color_dialog.dart';
import 'package:flutter_nga/ui/widget/font_size_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';

typedef InputCallback = void Function(
  String startTag,
  String endTag,
  bool hasEnd,
);

class FontStyleWidget extends StatelessWidget {
  const FontStyleWidget({this.callback, super.key});

  static const _operationMap = {
    "字号": Icons.format_size,
    "颜色": Icons.format_color_text,
    "加粗": Icons.format_bold,
    "斜体": Icons.format_italic,
    "下划线": Icons.format_underlined,
    "删除线": Icons.strikethrough_s,
    "[@用户]": Icons.alternate_email,
    "[quote]": Icons.format_quote,
    "[url]": Icons.link,
    ">折叠<": Icons.unfold_less,
  };

  static const _appleOperationMap = {
    "字号": CupertinoIcons.textformat_size,
    "颜色": CupertinoIcons.paintbrush,
    "加粗": CupertinoIcons.bold,
    "斜体": CupertinoIcons.italic,
    "下划线": CupertinoIcons.underline,
    "删除线": CupertinoIcons.strikethrough,
    "[@用户]": CupertinoIcons.at,
    "[quote]": CupertinoIcons.text_quote,
    "[url]": CupertinoIcons.link,
    ">折叠<": CupertinoIcons.chevron_up_chevron_down,
  };

  final InputCallback? callback;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final operations = isApple ? _appleOperationMap : _operationMap;

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final grid = GridView.count(
      padding: EdgeInsets.only(bottom: bottomInset),
      crossAxisCount: 4,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      children: operations.entries.map((entry) {
        final content = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              entry.value,
              size: isApple ? 20 : 24,
              color: isApple ? colorScheme.onSurface : colorScheme.onSurface,
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                entry.key,
                style: isApple
                    ? TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      )
                    : textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
              ),
            ),
          ],
        );

        if (isApple) {
          return Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => handleByKey(context, entry.key),
              child: content,
            ),
          );
        }

        final tileRadius = BorderRadius.circular(Dimen.radiusM);
        return Material(
          color: colorScheme.surfaceContainerLow,
          borderRadius: tileRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: tileRadius,
            onTap: () => handleByKey(context, entry.key),
            child: content,
          ),
        );
      }).toList(),
    );

    if (isApple) return grid;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: grid,
    );
  }

  void handleByKey(BuildContext context, String key) {
    if (callback == null) return;
    switch (key) {
      case "字号":
        FontSizeDialog.show(context, callback: callback);
        break;
      case "颜色":
        FontColorDialog.show(context, callback: callback);
        break;
      case "加粗":
        callback?.call("[b]", "[/b]", true);
        break;
      case "斜体":
        callback?.call("[i]", "[/i]", true);
        break;
      case "下划线":
        callback?.call("[u]", "[/u]", true);
        break;
      case "删除线":
        callback?.call("[del]", "[/del]", true);
        break;
      case "[@用户]":
        callback?.call("[@", "]", true);
        break;
      case "[quote]":
        callback?.call("[quote]", "[/quote]", true);
        break;
      case "[url]":
        callback?.call("[url]", "[/url]", true);
        break;
      case ">折叠<":
        callback?.call("[collapse]", "[/collapse]", true);
        break;
    }
  }
}
