import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

class ImportCookiesDialog extends HookWidget {
  final FutureOr<void> Function(String cookies) cookiesCallback;

  const ImportCookiesDialog({super.key, required this.cookiesCallback});

  @override
  Widget build(BuildContext context) {
    final controller = useTextEditingController();
    final errorText = useState<String?>(null);
    final submitting = useState(false);
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    Future<void> submit() async {
      if (submitting.value) return;
      final trimmed = controller.text.trim();
      if (trimmed.isEmpty) {
        errorText.value = '请输入 Cookies 内容';
        return;
      }
      errorText.value = null;
      submitting.value = true;
      try {
        await cookiesCallback(trimmed);
        if (context.mounted) {
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.of(context).pop(true);
          } else {
            submitting.value = false;
          }
        }
      } catch (err) {
        if (context.mounted) {
          errorText.value = '$err'.replaceFirst(
            RegExp(r'^(FormatException|Exception):\s*'),
            '',
          );
          submitting.value = false;
        }
      }
    }

    final decoration = isApple
        ? InputDecoration(
            labelText: 'Cookies',
            hintText: '粘贴包含 ngaPassportUid、ngaPassportCid、ngaPassportUrlencodedUname 的 Cookies',
            errorText: errorText.value,
            errorMaxLines: 3,
            filled: true,
            fillColor: colorScheme.surfaceContainerLow,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: colorScheme.outlineVariant,
                width: 0.5,
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                color: colorScheme.outlineVariant,
                width: 0.5,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
            ),
          )
        : InputDecoration(
            labelText: 'Cookies',
            hintText: '粘贴包含 ngaPassportUid、ngaPassportCid、ngaPassportUrlencodedUname 的 Cookies',
            errorText: errorText.value,
            errorMaxLines: 3,
          );

    return PopScope(
      canPop: !submitting.value,
      child: M3Dialog(
        title: '导入 Cookies',
        scrollable: true,
        content: TextField(
          controller: controller,
          autofocus: true,
          enabled: !submitting.value,
          minLines: 3,
          maxLines: 6,
          keyboardType: TextInputType.multiline,
          onChanged: (_) {
            if (errorText.value != null) errorText.value = null;
          },
          decoration: decoration,
        ),
        actions: [
          TextButton(
            onPressed: submitting.value
                ? null
                : () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: submitting.value ? null : submit,
            child: submitting.value
                ? AppActivityIndicator(
                    radius: 8,
                    strokeWidth: 2,
                    color: isApple ? null : colorScheme.onSurfaceVariant,
                  )
                : const Text('确定'),
          ),
        ],
      ),
    );
  }
}
