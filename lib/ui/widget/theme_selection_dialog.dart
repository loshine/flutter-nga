import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

class ThemeSelectionDialog extends ConsumerWidget {
  const ThemeSelectionDialog({super.key, this.embedded = false});

  /// 为 true 时直接渲染内容面板，供 [showM3SelectionSheet] 包裹。
  final bool embedded;

  /// 按屏幕尺寸以 Modal Bottom Sheet（窄屏）或居中 Dialog（宽屏）打开。
  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const ThemeSelectionDialog(embedded: true),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(themeProvider);
    final notifier = ref.read(themeProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    final body = SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, embedded ? 4 : 24, 0, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题
            if (isApple)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: context.isMacDesktopAppleStyle ? 32.0 : 44.0,
                    ),
                    Expanded(
                      child: Text(
                        "主题与配色",
                        textAlign: TextAlign.center,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('apple_sheet_close'),
                      tooltip: '关闭',
                      constraints: BoxConstraints.tightFor(
                        width: context.isMacDesktopAppleStyle ? 32.0 : 44.0,
                        height: context.isMacDesktopAppleStyle ? 32.0 : 44.0,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        AppIcons.close(context),
                        size: context.isMacDesktopAppleStyle ? 16 : 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  "主题与配色",
                  style: textTheme.headlineSmallEmphasizedOrDefault?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            const SizedBox(height: 16),

            // 主题模式区域
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                "主题模式",
                style: isApple
                    ? textTheme.titleSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      )
                    : textTheme.titleSmallEmphasizedOrSemiBold?.copyWith(
                        color: colorScheme.primary,
                      ),
              ),
            ),
            const SizedBox(height: 8),

            M3SelectionRadioGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  M3SelectionOptionTile(
                    title: "跟随系统",
                    subtitle: "根据系统设置自动切换",
                    icon: AppIcons.autoBrightness(context),
                    selected:
                        state.mode == AdaptiveThemeMode.system ||
                        state.mode == null,
                    onTap: () =>
                        notifier.update(context, AdaptiveThemeMode.system),
                  ),
                  M3SelectionOptionTile(
                    title: "亮色主题",
                    subtitle: "始终使用亮色主题",
                    icon: AppIcons.lightMode(context),
                    selected: state.mode == AdaptiveThemeMode.light,
                    onTap: () =>
                        notifier.update(context, AdaptiveThemeMode.light),
                  ),
                  M3SelectionOptionTile(
                    title: "暗色主题",
                    subtitle: "始终使用暗色主题",
                    icon: AppIcons.darkMode(context),
                    selected: state.mode == AdaptiveThemeMode.dark,
                    onTap: () =>
                        notifier.update(context, AdaptiveThemeMode.dark),
                  ),
                ],
              ),
            ),

            // 颜色设置区域
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: isApple
                  ? Row(
                      children: [
                        Text(
                          "颜色方案",
                          style: textTheme.titleSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _selectedColorLabel(state),
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      "颜色方案",
                      style: textTheme.titleSmallEmphasizedOrSemiBold?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
            ),
            const SizedBox(height: 4),

            if (state.isDynamicColorAvailable)
              InkWell(
                onTap: () => notifier.setUseDynamicColor(
                  context,
                  !state.useDynamicColor,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        AppIcons.wallpaper(context),
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '动态配色',
                              style: textTheme.bodyLarge?.copyWith(
                                color: colorScheme.onSurface,
                              ),
                            ),
                            Text(
                              '跟随系统壁纸或系统强调色',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppSwitch(
                        value: state.useDynamicColor,
                        onChanged: (enabled) =>
                            notifier.setUseDynamicColor(context, enabled),
                      ),
                    ],
                  ),
                ),
              ),

            _ColorPicker(
              selectedColor: state.seedColor,
              isDynamicActive: state.isDynamicColorActive,
              onColorSelected: (color) => notifier.setSeedColor(context, color),
            ),

            if (!isApple) ...[
              const SizedBox(height: 8),

              // 关闭按钮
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

  static String _selectedColorLabel(ThemeState state) {
    if (state.isDynamicColorActive) return '动态配色';
    final selectedValue = state.seedColor.toARGB32();
    for (var i = 0; i < ThemeColors.presets.length; i++) {
      if (ThemeColors.presets[i].toARGB32() == selectedValue) {
        return ThemeColors.names[i];
      }
    }
    return '自定义';
  }
}

/// 颜色选择器组件
class _ColorPicker extends StatelessWidget {
  final Color selectedColor;
  final bool isDynamicActive;
  final ValueChanged<Color> onColorSelected;

  const _ColorPicker({
    required this.selectedColor,
    required this.isDynamicActive,
    required this.onColorSelected,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isApple ? 20 : 20,
        vertical: isApple ? 10 : 8,
      ),
      child: Wrap(
        spacing: isApple ? (isMacDesktop ? 6 : 8) : 8,
        runSpacing: isApple ? (isMacDesktop ? 6 : 8) : 8,
        children: [
          for (var i = 0; i < ThemeColors.presets.length; i++)
            if (isApple)
              _AppleAccentSwatch(
                seedColor: ThemeColors.presets[i],
                label: ThemeColors.names[i],
                brightness: brightness,
                isMacDesktop: isMacDesktop,
                isSelected:
                    !isDynamicActive &&
                    ThemeColors.presets[i].toARGB32() ==
                        selectedColor.toARGB32(),
                onTap: () => onColorSelected(ThemeColors.presets[i]),
              )
            else
              _PaletteSwatch(
                seedColor: ThemeColors.presets[i],
                label: ThemeColors.names[i],
                brightness: brightness,
                isSelected:
                    !isDynamicActive &&
                    ThemeColors.presets[i].toARGB32() ==
                        selectedColor.toARGB32(),
                onTap: () => onColorSelected(ThemeColors.presets[i]),
              ),
        ],
      ),
    );
  }
}

/// Apple 系统设置风格的纯色强调色圆点：
/// - iOS / iPadOS：44×44pt 触控热区、32pt 纯色圆点；
/// - macOS：32×32pt 桌面热区、22pt 纯色圆点；
/// - 选中态使用外圈强调环 + 居中高对比勾号，无 Material 三色盘与水波纹。
class _AppleAccentSwatch extends StatelessWidget {
  const _AppleAccentSwatch({
    required this.seedColor,
    required this.label,
    required this.brightness,
    required this.isMacDesktop,
    required this.isSelected,
    required this.onTap,
  });

  final Color seedColor;
  final String label;
  final Brightness brightness;
  final bool isMacDesktop;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final previewScheme = brightness == Brightness.dark
        ? ThemeBuilder.buildDarkTheme(seedColor).colorScheme
        : ThemeBuilder.buildLightTheme(seedColor).colorScheme;
    final accentColor = previewScheme.primary;
    final isDark = brightness == Brightness.dark;
    final hitSize = isMacDesktop ? 32.0 : 44.0;
    final outerSize = isMacDesktop ? 28.0 : 38.0;
    final dotSize = isMacDesktop ? 22.0 : 32.0;

    return Semantics(
      label: label,
      selected: isSelected,
      button: true,
      child: Tooltip(
        message: label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(
              width: hitSize,
              height: hitSize,
              child: Center(
                child: AnimatedContainer(
                  key: ValueKey('apple_accent_swatch_$label'),
                  duration: Motion.resolveDuration(
                    context,
                    Motion.durationShort3,
                  ),
                  curve: Curves.easeOut,
                  width: outerSize,
                  height: outerSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? accentColor : Colors.transparent,
                      width: isMacDesktop ? 1.75 : 2.0,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: dotSize,
                      height: dotSize,
                      decoration: BoxDecoration(
                        color: accentColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.16)
                              : Colors.black.withValues(alpha: 0.12),
                          width: 0.5,
                        ),
                      ),
                      child: isSelected
                          ? Icon(
                              AppIcons.check(context),
                              size: isMacDesktop ? 12 : 16,
                              color: previewScheme.onPrimary,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Material You 三色调色盘色块：满足 48dp 最小触控热区、水波纹与读屏语义
class _PaletteSwatch extends StatelessWidget {
  final Color seedColor;
  final String label;
  final Brightness brightness;
  final bool isSelected;
  final VoidCallback onTap;

  const _PaletteSwatch({
    required this.seedColor,
    required this.label,
    required this.brightness,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final previewScheme = brightness == Brightness.dark
        ? ThemeBuilder.buildDarkTheme(seedColor).colorScheme
        : ThemeBuilder.buildLightTheme(seedColor).colorScheme;
    final hostScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    return Semantics(
      label: label,
      selected: isSelected,
      button: true,
      child: Tooltip(
        message: label,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkResponse(
              onTap: onTap,
              customBorder: const CircleBorder(),
              radius: 24,
              child: Center(
                child: AnimatedContainer(
                  duration: Motion.resolveDuration(
                    context,
                    isApple
                        ? Motion.durationShort4
                        : Motion.expressiveFastEffectsDuration,
                  ),
                  curve: isApple
                      ? Curves.linear
                      : Motion.expressiveFastEffectsCurve,
                  width: 40,
                  height: 40,
                  padding: EdgeInsets.all(isSelected ? 2 : 0),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: isSelected
                        ? Border.all(color: hostScheme.primary, width: 2.5)
                        : Border.all(
                            color: hostScheme.outlineVariant,
                            width: 1,
                          ),
                  ),
                  child: ClipOval(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Column(
                          children: [
                            Expanded(
                              child: ColoredBox(
                                color: previewScheme.primary,
                                child: const SizedBox.expand(),
                              ),
                            ),
                            Expanded(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: ColoredBox(
                                      color: previewScheme.secondaryContainer,
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                  Expanded(
                                    child: ColoredBox(
                                      color: previewScheme.tertiaryContainer,
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (isSelected)
                          Center(
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: isApple
                                  ? BoxDecoration(
                                      color: previewScheme.primaryContainer,
                                      shape: BoxShape.circle,
                                    )
                                  : ShapeDecoration(
                                      color: previewScheme.primaryContainer,
                                      shape: MaterialShapeBorder(
                                        shape: MaterialShapes.softBurst,
                                      ),
                                    ),
                              child: Icon(
                                AppIcons.check(context),
                                size: 15,
                                color: previewScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
