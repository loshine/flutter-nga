import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/base_url_config.dart';
import 'package:flutter_nga/providers/settings/base_url_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';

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
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final options = BaseUrlPresets.all
        .map(
          (config) =>
              config.key == BaseUrlPresets.custom.key &&
                  state.currentConfig.key == BaseUrlPresets.custom.key
              ? state.currentConfig
              : config,
        )
        .toList();

    if (!isApple) {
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

    final optionList = ListView.builder(
      shrinkWrap: true,
      itemCount: options.length,
      itemBuilder: (context, index) {
        final config = options[index];
        final selected = state.currentConfig == config;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Material(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(Dimen.radiusM),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: state.isLoading
                  ? null
                  : () => _onSelectConfig(context, ref, state, config),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            config.name,
                            style: textTheme.bodyLarge?.copyWith(
                              fontSize: 15,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: selected
                                  ? colorScheme.primary
                                  : colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            config.url.isEmpty ? '点击后输入自定义地址' : config.url,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (selected)
                      Icon(
                        AppIcons.check(context),
                        size: 18,
                        color: colorScheme.primary,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    final isMac = context.isMacDesktopAppleStyle;
    final closeSize = isMac ? 32.0 : 44.0;
    final sheetContent = Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                SizedBox(width: closeSize),
                Expanded(
                  child: Text(
                    '选择服务器',
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('apple_sheet_close'),
                  tooltip: '关闭',
                  constraints: BoxConstraints.tightFor(
                    width: closeSize,
                    height: closeSize,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    AppIcons.close(context),
                    size: isMac ? 16 : 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Flexible(child: optionList),
        ],
      ),
    );

    return M3SelectionDialogFrame(
      embedded: embedded,
      topPadding: embedded ? 0 : 16,
      child: sheetContent,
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
