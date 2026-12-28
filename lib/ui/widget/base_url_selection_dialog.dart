import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/base_url_config.dart';
import 'package:flutter_nga/providers/settings/base_url_settings_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

/// BaseUrl 选择对话框 / 底部面板
class BaseUrlSelectionDialog extends ConsumerWidget {
  const BaseUrlSelectionDialog({super.key, this.embedded = false});

  final bool embedded;

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const BaseUrlSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(baseUrlSettingsProvider);
    final options = BaseUrlPresets.all
        .map(
          (config) =>
              config.key == BaseUrlPresets.custom.key &&
                  state.currentConfig.key == BaseUrlPresets.custom.key
              ? state.currentConfig
              : config,
        )
        .toList();

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: 20,
      child: M3SelectionSheet(
        title: '选择服务器',
        selectOnArrowNavigation: false,
        children: [
          for (final config in options)
            M3SelectionOptionTile(
              title: config.name,
              subtitle: config.url.isEmpty ? '点击后输入自定义地址' : config.url,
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
    BaseUrlSettingsState state,
    BaseUrlConfig config,
  ) async {
    var selected = config;
    if (config.key == BaseUrlPresets.custom.key) {
      final customUrl = await _showCustomBaseUrlInput(
        context,
        initialValue: state.currentConfig.key == BaseUrlPresets.custom.key
            ? state.currentConfig.url
            : '',
      );
      if (customUrl == null) return;
      selected = BaseUrlPresets.custom.copyWith(url: customUrl);
    } else if (config == state.currentConfig) {
      if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      return;
    }
    await ref.read(baseUrlSettingsProvider.notifier).setBaseUrlConfig(selected);
    if (context.mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<String?> _showCustomBaseUrlInput(
    BuildContext context, {
    required String initialValue,
  }) {
    return showM3TextInputDialog(
      context,
      title: '自定义服务器地址',
      initialValue: initialValue,
      hintText: 'https://example.com/',
      keyboardType: TextInputType.url,
      validator: (input) {
        final normalized = _normalizeBaseUrl(input);
        return normalized == null
            ? (value: null, error: '请输入有效的 http/https 地址')
            : (value: normalized, error: null);
      },
    );
  }

  String? _normalizeBaseUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasScheme ||
        !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }
}
