import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 界面设计风格选择面板（跟随平台 / Material You / Apple 风格）。
class DesignStyleSelectionDialog extends ConsumerWidget {
  const DesignStyleSelectionDialog({super.key, this.embedded = false});

  final bool embedded;

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const DesignStyleSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(designStyleProvider);
    final notifier = ref.read(designStyleProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final platform = theme.platform;
    final defaultStyleName =
        platform == TargetPlatform.iOS || platform == TargetPlatform.macOS
        ? 'Apple 风格'
        : 'Material You';

    final body = SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          0,
          isApple ? 0 : (embedded ? 4 : 24),
          0,
          16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isApple)
              const AppleSheetHeader(title: '界面风格', trailingLabel: '完成')
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  '界面风格',
                  style: textTheme.headlineSmallEmphasizedOrDefault?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            SizedBox(height: isApple ? 8 : 12),
            M3SelectionRadioGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  M3SelectionOptionTile(
                    title: DesignStylePreference.auto.label,
                    subtitle: '当前平台默认使用 $defaultStyleName',
                    icon: AppIcons.devices(context),
                    selected: state.preference == DesignStylePreference.auto,
                    onTap: () =>
                        notifier.setPreference(DesignStylePreference.auto),
                  ),
                  M3SelectionOptionTile(
                    title: DesignStylePreference.material.label,
                    subtitle: DesignStylePreference.material.subtitle,
                    icon: Icons.android_outlined,
                    selected:
                        state.preference == DesignStylePreference.material,
                    onTap: () =>
                        notifier.setPreference(DesignStylePreference.material),
                  ),
                  M3SelectionOptionTile(
                    title: DesignStylePreference.apple.label,
                    subtitle: state.nativeLiquidGlassSupported
                        ? 'Apple HIG 规范 · 已启用原生 Liquid Glass'
                        : (AppleNativeService.isRealApplePlatform
                              ? 'Apple HIG 规范 · 毛玻璃视觉模拟'
                              : 'Apple HIG 规范 · 经典层级质感降级'),
                    icon: Icons.apple,
                    selected: state.preference == DesignStylePreference.apple,
                    onTap: () =>
                        notifier.setPreference(DesignStylePreference.apple),
                  ),
                ],
              ),
            ),
            if (!isApple) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return M3SelectionDialogFrame(embedded: embedded, child: body);
  }
}
