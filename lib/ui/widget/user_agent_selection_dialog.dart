import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/user_agent_settings_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

/// UserAgent 选择对话框 / 底部面板
class UserAgentSelectionDialog extends ConsumerWidget {
  const UserAgentSelectionDialog({super.key, this.embedded = false});

  final bool embedded;

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const UserAgentSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(userAgentSettingsProvider);
    final isApple = context.isAppleStyle;
    final options = UserAgentPresets.all
        .map(
          (config) =>
              config.key == UserAgentPresets.custom.key &&
                  state.currentConfig.key == UserAgentPresets.custom.key
              ? state.currentConfig
              : config,
        )
        .toList();

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: 20,
      child: M3SelectionSheet(
        title: '选择 User-Agent',
        selectOnArrowNavigation: false,
        children: [
          for (final config in options)
            M3SelectionOptionTile(
              title: config.name,
              subtitle: config.isDeviceSpecific
                  ? '根据当前设备自动选择'
                  : (config.userAgent.isEmpty
                        ? '点击后输入自定义 User-Agent'
                        : config.userAgent),
              subtitleMaxLines: 2,
              subtitleFontSize: isApple && !config.isDeviceSpecific ? 11 : null,
              selected: state.currentConfig == config,
              enabled: !state.isLoading,
              onTap: () => _onSelectConfig(context, ref, state, config),
            ),
        ],
      ),
    );
  }

  Future<void> _onSelectConfig(
    BuildContext context,
    WidgetRef ref,
    UserAgentSettingsState state,
    UserAgentConfig config,
  ) async {
    var selected = config;
    if (config.key == UserAgentPresets.custom.key) {
      final customUserAgent = await _showCustomUserAgentInput(
        context,
        initialValue: state.currentConfig.key == UserAgentPresets.custom.key
            ? state.currentConfig.userAgent
            : '',
      );
      if (customUserAgent == null) return;
      selected = UserAgentPresets.custom.copyWith(userAgent: customUserAgent);
    } else if (config == state.currentConfig) {
      if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      return;
    }
    await ref
        .read(userAgentSettingsProvider.notifier)
        .setUserAgentConfig(selected);
    if (context.mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<String?> _showCustomUserAgentInput(
    BuildContext context, {
    required String initialValue,
  }) {
    return showM3TextInputDialog(
      context,
      title: '自定义 User-Agent',
      initialValue: initialValue,
      hintText: 'Mozilla/5.0 ...',
      minLines: 1,
      maxLines: 3,
      validator: (input) {
        final trimmed = input.trim();
        return trimmed.isEmpty
            ? (value: null, error: 'User-Agent 不能为空')
            : (value: trimmed, error: null);
      },
    );
  }
}
