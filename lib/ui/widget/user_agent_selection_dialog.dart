import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/user_agent_settings_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';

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
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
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

    if (!isApple) {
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
        final subtitleText = config.isDeviceSpecific
            ? '根据当前设备自动选择'
            : (config.userAgent.isEmpty
                  ? '点击后输入自定义 User-Agent'
                  : config.userAgent);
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
                            subtitleText,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontSize: config.isDeviceSpecific ? null : 11,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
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
                    '选择 User-Agent',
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
