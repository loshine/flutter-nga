import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';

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
    final platform = Theme.of(context).platform;
    final defaultStyleName =
        platform == TargetPlatform.iOS || platform == TargetPlatform.macOS
        ? 'Apple 风格'
        : 'Material You';

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: 20,
      child: M3SelectionSheet(
        title: '界面风格',
        children: [
          M3SelectionOptionTile(
            title: DesignStylePreference.auto.label,
            subtitle: '当前平台默认使用 $defaultStyleName',
            icon: AppIcons.devices(context),
            selected: state.preference == DesignStylePreference.auto,
            onTap: () => notifier.setPreference(DesignStylePreference.auto),
          ),
          M3SelectionOptionTile(
            title: DesignStylePreference.material.label,
            subtitle: DesignStylePreference.material.subtitle,
            icon: Icons.android_outlined,
            selected: state.preference == DesignStylePreference.material,
            onTap: () => notifier.setPreference(DesignStylePreference.material),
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
            onTap: () => notifier.setPreference(DesignStylePreference.apple),
          ),
        ],
      ),
    );
  }
}
