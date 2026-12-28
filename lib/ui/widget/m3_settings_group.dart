import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// M3E 2025.12 Segmented Expressive List 片段卡片之间的标准间隙。
const double kM3SegmentedCardGap = 2.0;

/// M3E Segmented Expressive List 单条片段卡片容器：
/// 统一封装 `surfaceContainer` 底色、首尾外圆角/组内小圆角与裁剪，供静态分组与动态列表复用。
class M3SegmentedCardItem extends StatelessWidget {
  const M3SegmentedCardItem({
    super.key,
    required this.index,
    required this.count,
    this.color,
    required this.child,
  });

  final int index;
  final int count;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = M3SettingsGroup.segmentedItemShape(index, count);
    return Material(
      color: color ?? Theme.of(context).colorScheme.surfaceContainer,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: ListTileTheme.merge(shape: shape, child: child),
    );
  }
}

/// M3E Segmented Expressive List 静态分组列容器：
/// 将子项依次包裹在 [M3SegmentedCardItem] 中并以 [kM3SegmentedCardGap] 分隔。
class M3SegmentedCardColumn extends StatelessWidget {
  const M3SegmentedCardColumn({
    super.key,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAxisAlignment,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: kM3SegmentedCardGap),
          M3SegmentedCardItem(
            index: i,
            count: children.length,
            child: children[i],
          ),
        ],
      ],
    );
  }
}

/// 分组设置卡片：
/// - Material You：M3E Segmented Expressive List（组标题 + 独立圆角片段卡片 + 2dp 间隙）；
/// - Apple 风格：Inset Grouped 分组列表（次要灰标题 + 12pt 圆角卡片 + 0.5px hairline 分割线）。
class M3SettingsGroup extends StatelessWidget {
  const M3SettingsGroup({
    super.key,
    this.title,
    required this.children,
    this.dividerIndent = 72,
  });

  final String? title;
  final List<Widget> children;
  final double dividerIndent;

  static const Radius _outerRadius = Radius.circular(Dimen.radiusL);
  static const Radius _innerRadius = Radius.circular(Dimen.radiusXS);
  static const BorderRadius _singleRadius = BorderRadius.all(_outerRadius);
  static const BorderRadius _firstRadius = BorderRadius.vertical(
    top: _outerRadius,
    bottom: _innerRadius,
  );
  static const BorderRadius _lastRadius = BorderRadius.vertical(
    top: _innerRadius,
    bottom: _outerRadius,
  );
  static const BorderRadius _middleRadius = BorderRadius.all(_innerRadius);
  static const RoundedRectangleBorder _singleShape = RoundedRectangleBorder(
    borderRadius: _singleRadius,
  );
  static const RoundedRectangleBorder _firstShape = RoundedRectangleBorder(
    borderRadius: _firstRadius,
  );
  static const RoundedRectangleBorder _lastShape = RoundedRectangleBorder(
    borderRadius: _lastRadius,
  );
  static const RoundedRectangleBorder _middleShape = RoundedRectangleBorder(
    borderRadius: _middleRadius,
  );

  /// M3E 2025.12 Segmented Expressive List 圆角计算：
  /// 组外角 16dp（`Dimen.radiusL`），组内相邻角 4dp（`Dimen.radiusXS`）。
  static BorderRadius segmentedItemBorderRadius(int index, int count) {
    final isFirst = index == 0;
    final isLast = index == count - 1;
    if (isFirst && isLast) return _singleRadius;
    if (isFirst) return _firstRadius;
    if (isLast) return _lastRadius;
    return _middleRadius;
  }

  /// 返回缓存的 const [RoundedRectangleBorder]，避免滚动列表每项构建重复分配。
  static RoundedRectangleBorder segmentedItemShape(int index, int count) {
    final isFirst = index == 0;
    final isLast = index == count - 1;
    if (isFirst && isLast) return _singleShape;
    if (isFirst) return _firstShape;
    if (isLast) return _lastShape;
    return _middleShape;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final isHighContrast = MediaQuery.highContrastOf(context);
    final effectiveIndent = isApple
        ? (dividerIndent > 16 ? 58.0 : dividerIndent)
        : dividerIndent;

    final Widget content;
    if (isApple) {
      content = Material(
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dimen.radiusM),
          side: BorderSide(
            color: colorScheme.outlineVariant,
            width: isHighContrast ? 1 : 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: effectiveIndent,
                  endIndent: 0,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
              children[i],
            ],
          ],
        ),
      );
    } else {
      content = M3SegmentedCardColumn(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: children,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: isApple
                ? const EdgeInsets.fromLTRB(28, 18, 16, 6)
                : const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              title!,
              style: isApple
                  ? textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.2,
                    )
                  : textTheme.titleSmallEmphasizedOrSemiBold?.copyWith(
                      color: colorScheme.primary,
                    ),
            ),
          )
        else
          SizedBox(height: isApple ? Dimen.spacingL : Dimen.spacingM),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: isApple ? 16 : 12),
          child: content,
        ),
      ],
    );
  }
}

/// 分组设置条目统一图标容器（Apple 30×30 圆角矩形语义色块 / Material 40×40 圆形容器）。
class _SettingsTileIconBadge extends StatelessWidget {
  const _SettingsTileIconBadge({
    required this.icon,
    this.appleIconColor,
    this.selected = false,
    this.enabled = true,
    this.neutral = false,
  });

  final IconData icon;
  final Color? appleIconColor;
  final bool selected;
  final bool enabled;
  final bool neutral;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bg;
    final Color fg;
    if (!enabled) {
      bg = colorScheme.onSurface.withValues(alpha: 0.12);
      fg = colorScheme.onSurface.withValues(alpha: 0.38);
    } else if (neutral) {
      bg = isApple
          ? colorScheme.onSurfaceVariant.withValues(alpha: 0.12)
          : colorScheme.surfaceContainerHighest;
      fg = colorScheme.onSurfaceVariant;
    } else if (isApple) {
      bg = selected
          ? colorScheme.primary
          : (appleIconColor != null
                ? appleIconColor!.withValues(alpha: isDark ? 0.22 : 0.14)
                : colorScheme.onSurfaceVariant.withValues(alpha: 0.10));
      fg = selected
          ? colorScheme.onPrimary
          : (appleIconColor ?? colorScheme.onSurfaceVariant);
    } else {
      bg = selected ? colorScheme.primary : colorScheme.primaryContainer;
      fg = selected ? colorScheme.onPrimary : colorScheme.onPrimaryContainer;
    }

    return Container(
      width: isApple ? 30 : 40,
      height: isApple ? 30 : 40,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(isApple ? 7 : Dimen.radiusFull),
      ),
      child: Icon(icon, color: fg, size: isApple ? 17 : Dimen.iconSmall),
    );
  }
}

/// 分组设置卡片内的可点击条目，支持可选图标容器、未读角标与自定义尾部组件。
class M3SettingsTile extends StatelessWidget {
  const M3SettingsTile({
    super.key,
    this.icon,
    this.appleIconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.badgeCount = 0,
    this.showChevron = true,
    this.trailingIcon,
    this.selected = false,
  });

  final IconData? icon;

  /// Apple 风格下可选的克制功能语义色调；未指定时默认使用中性图标配色，
  /// 避免整页设置列表统一高亮主题色块稀释主操作焦点。Material 分支忽略此参数。
  final Color? appleIconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final int badgeCount;
  final bool showChevron;
  final IconData? trailingIcon;

  /// 是否在大屏双栏设置页中处于当前选中状态
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;

    return Material(
      color: selected
          ? (isApple
                ? colorScheme.primary.withValues(alpha: 0.14)
                : colorScheme.secondaryContainer)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: isApple ? (isMacDesktop ? 8 : 11) : 12,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Badge.count(
                  count: badgeCount,
                  isLabelVisible: badgeCount > 0,
                  child: _SettingsTileIconBadge(
                    icon: icon!,
                    appleIconColor: appleIconColor,
                    selected: selected,
                  ),
                ),
                SizedBox(width: isApple ? 12 : Dimen.spacingL),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: isApple
                          ? textTheme.bodyLarge?.copyWith(
                              fontSize: isMacDesktop ? 13 : 16,
                              color: selected
                                  ? colorScheme.primary
                                  : colorScheme.onSurface,
                              fontWeight: selected ? FontWeight.w600 : null,
                            )
                          : (selected
                                    ? textTheme.bodyLargeEmphasizedOrSemiBold
                                    : textTheme.bodyLarge)
                                ?.copyWith(
                                  color: selected
                                      ? colorScheme.onSecondaryContainer
                                      : colorScheme.onSurface,
                                ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: textTheme.bodySmall?.copyWith(
                          color: selected
                              ? (isApple
                                    ? colorScheme.primary.withValues(alpha: 0.8)
                                    : colorScheme.onSecondaryContainer
                                          .withValues(alpha: 0.8))
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: Dimen.spacingS),
                trailing!,
              ],
              if (onTap != null && showChevron) ...[
                const SizedBox(width: Dimen.spacingXS),
                Icon(
                  trailingIcon ?? AppIcons.chevronRight(context),
                  color: selected
                      ? (isApple
                            ? colorScheme.primary
                            : colorScheme.onSecondaryContainer)
                      : colorScheme.onSurfaceVariant.withValues(
                          alpha: isApple ? 0.65 : 1.0,
                        ),
                  size: trailingIcon != null ? 18 : (isApple ? 16 : 24),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 分组设置卡片内的开关条目。
class M3SettingsSwitchTile extends StatelessWidget {
  const M3SettingsSwitchTile({
    super.key,
    this.icon,
    this.appleIconColor,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData? icon;
  final Color? appleIconColor;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final enabled = onChanged != null;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final disabledForeground = colorScheme.onSurface.withValues(alpha: 0.38);

    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: isApple ? (isMacDesktop ? 7 : 9) : 10,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                _SettingsTileIconBadge(
                  icon: icon!,
                  appleIconColor: appleIconColor,
                  enabled: enabled,
                ),
                SizedBox(width: isApple ? 12 : Dimen.spacingL),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: textTheme.bodyLarge?.copyWith(
                        fontSize: isApple ? (isMacDesktop ? 13 : 16) : null,
                        color: enabled
                            ? colorScheme.onSurface
                            : disabledForeground,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: textTheme.bodySmall?.copyWith(
                          color: enabled
                              ? colorScheme.onSurfaceVariant
                              : disabledForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Dimen.spacingS),
              AppSwitch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分组设置卡片内的滑块条目，支持可选图标容器与右侧数值标签。
class M3SettingsSliderTile extends StatelessWidget {
  const M3SettingsSliderTile({
    super.key,
    this.icon,
    this.appleIconColor,
    required this.title,
    this.subtitle,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.onChanged,
  });

  final IconData? icon;
  final Color? appleIconColor;
  final String title;
  final String? subtitle;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final enabled = onChanged != null;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final disabledForeground = colorScheme.onSurface.withValues(alpha: 0.38);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        isApple ? (isMacDesktop ? 8 : 11) : 12,
        16,
        isApple ? 6 : 8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                _SettingsTileIconBadge(
                  icon: icon!,
                  appleIconColor: appleIconColor,
                  enabled: enabled,
                ),
                SizedBox(width: isApple ? 12 : Dimen.spacingL),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: textTheme.bodyLarge?.copyWith(
                        fontSize: isApple ? (isMacDesktop ? 13 : 16) : null,
                        color: enabled
                            ? colorScheme.onSurface
                            : disabledForeground,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: textTheme.bodySmall?.copyWith(
                          color: enabled
                              ? colorScheme.onSurfaceVariant
                              : disabledForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: Dimen.spacingS),
              Text(
                valueLabel,
                style: textTheme.labelLarge?.copyWith(
                  color: enabled ? colorScheme.primary : disabledForeground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimen.spacingXS),
          AppSlider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: valueLabel,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// 分组设置卡片内的只读信息条目。
class M3SettingsInfoTile extends StatelessWidget {
  const M3SettingsInfoTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: isApple ? (isMacDesktop ? 8 : 11) : 12,
      ),
      child: Row(
        children: [
          _SettingsTileIconBadge(icon: icon, neutral: true),
          SizedBox(width: isApple ? 12 : Dimen.spacingL),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.bodyLarge?.copyWith(
                    fontSize: isApple ? (isMacDesktop ? 13 : 16) : null,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
