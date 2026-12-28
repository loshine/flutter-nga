import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActivityIndicator,
        CupertinoSlider,
        CupertinoSlidingSegmentedControl,
        CupertinoSwitch;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';

/// 平台自适应开关：Apple 风格下渲染 [CupertinoSwitch]，其余使用 M3 [Switch]。
class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      final sw = CupertinoSwitch(
        value: value,
        activeTrackColor: Theme.of(context).colorScheme.primary,
        onChanged: onChanged,
      );
      if (context.isMacDesktopAppleStyle) {
        // 对齐 macOS 原生 NSSwitch 比例，避免 iOS 触控大号开关在桌面端过于突兀。
        return SizedBox(
          width: 44,
          height: 28,
          child: FittedBox(fit: BoxFit.contain, child: sw),
        );
      }
      return sw;
    }
    return Switch(value: value, onChanged: onChanged);
  }
}

/// 平台自适应滑块：Apple 风格下渲染 [CupertinoSlider]，其余使用 M3 [Slider]。
class AppSlider extends StatelessWidget {
  const AppSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    this.label,
    required this.onChanged,
    this.onChangeEnd,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return SizedBox(
        width: double.infinity,
        child: CupertinoSlider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          activeColor: Theme.of(context).colorScheme.primary,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      );
    }
    return Slider(
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChanged: onChanged,
      onChangeEnd: onChangeEnd,
    );
  }
}

/// 分段选择项描述。
class AppSegment<T> {
  const AppSegment({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// 平台自适应分段控制器：Apple 风格下使用 [CupertinoSlidingSegmentedControl]，
/// 其余使用 M3 [SegmentedButton]。
class AppSegmentedControl<T extends Object> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = true,
    this.showSelectedIcon = true,
  });

  final List<AppSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool expand;
  final bool showSelectedIcon;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      final colorScheme = Theme.of(context).colorScheme;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final isHighContrast = MediaQuery.highContrastOf(context);
      final control = CupertinoSlidingSegmentedControl<T>(
        groupValue: selected,
        backgroundColor: isHighContrast
            ? colorScheme.surfaceContainerHighest
            : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA)),
        thumbColor: isHighContrast
            ? colorScheme.surface
            : (isDark ? const Color(0xFF48484A) : Colors.white),
        onValueChanged: (value) {
          if (value != null) onChanged(value);
        },
        children: {
          for (final segment in segments)
            segment.value: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (segment.icon != null) ...[
                    Icon(segment.icon, size: 16, color: colorScheme.onSurface),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      segment.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: context.isMacDesktopAppleStyle ? 12 : 13,
                        fontWeight: segment.value == selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        },
      );
      final wrapped = expand
          ? SizedBox(width: double.infinity, child: control)
          : control;
      // 顶栏与弹窗内的分段控件高度固定，限制辅助字号缩放上限以防 AX3–AX5 溢出。
      return MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.20,
        child: wrapped,
      );
    }

    final button = SegmentedButton<T>(
      showSelectedIcon: showSelectedIcon,
      segments: [
        for (final segment in segments)
          ButtonSegment<T>(
            value: segment.value,
            label: Text(segment.label),
            icon: segment.icon != null ? Icon(segment.icon) : null,
          ),
      ],
      selected: {selected},
      onSelectionChanged: (values) => onChanged(values.first),
    );
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// 嵌入 [AppTopBar.bottom] 的居中限宽分段栏（高度固定 44pt，最大宽 420pt）。
class AppSegmentedTopBarBottom<T extends Object> extends StatelessWidget
    implements PreferredSizeWidget {
  const AppSegmentedTopBarBottom({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  static const double barHeight = 44.0;
  static const double maxControlWidth = 420.0;

  final List<AppSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Size get preferredSize => const Size.fromHeight(barHeight);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxControlWidth),
          child: AppSegmentedControl<T>(
            segments: segments,
            selected: selected,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }
}

/// 独立展示在页面顶部的内联居中限宽分段栏（Material 风格附带底部分割线）。
class AppSegmentedHeaderBar<T extends Object> extends StatelessWidget {
  const AppSegmentedHeaderBar({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final List<AppSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          color: Theme.of(context).colorScheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSegmentedTopBarBottom.maxControlWidth,
              ),
              child: AppSegmentedControl<T>(
                segments: segments,
                selected: selected,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        if (!context.isAppleStyle) const Divider(height: 1),
      ],
    );
  }
}

/// 平台自适应加载指示器：
/// - Apple 风格：始终使用 [CupertinoActivityIndicator]；
/// - Material You 常规尺寸（`radius >= 12` 且未指定 `strokeWidth`）：使用 M3 Expressive [LoadingIndicator]；
/// - Material You 紧凑内联尺寸（如按钮/播放钮内部）：保持轻量 [CircularProgressIndicator]。
class AppActivityIndicator extends StatelessWidget {
  const AppActivityIndicator({
    super.key,
    this.radius = 12,
    this.strokeWidth,
    this.color,
  });

  final double radius;
  final double? strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return CupertinoActivityIndicator(radius: radius, color: color);
    }
    if (radius >= 12 && strokeWidth == null) {
      return LoadingIndicator(
        color: color,
        constraints: radius == 12
            ? null
            : BoxConstraints.tightFor(width: radius * 4, height: radius * 4),
      );
    }
    final indicator = CircularProgressIndicator(
      strokeWidth: strokeWidth ?? (radius <= 10 ? 2.0 : 4.0),
      color: color,
    );
    if (radius != 12) {
      return SizedBox.square(dimension: radius * 2, child: indicator);
    }
    return indicator;
  }
}
