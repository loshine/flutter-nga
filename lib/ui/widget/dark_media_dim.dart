import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/theme_provider.dart';

/// 根据不透明度构造黑色半透明遮罩颜色。
Color resolveDarkMediaDimColor(double opacity) =>
    Colors.black.withValues(alpha: clampDarkMediaDimOpacity(opacity));

/// 控制深色模式下是否对图片与视频叠加暗化遮罩及暗化程度的作用域。
///
/// 由 `MyApp` 根部注入，覆盖所有页面、弹窗、大图预览与视频全屏路由；
/// 独立组件测试未包裹该作用域时默认开启且使用 [kDefaultDarkMediaDimOpacity]。
class DarkMediaDimScope extends InheritedWidget {
  const DarkMediaDimScope({
    super.key,
    required this.enabled,
    this.opacity = kDefaultDarkMediaDimOpacity,
    required super.child,
  });

  final bool enabled;
  final double opacity;

  /// 返回当前上下文应叠加的暗化遮罩色；浅色模式或已关闭时返回 `null`。
  static Color? overlayColorOf(BuildContext context) {
    if (Theme.maybeBrightnessOf(context) != Brightness.dark) return null;
    final scope = context
        .dependOnInheritedWidgetOfExactType<DarkMediaDimScope>();
    if (scope != null && !scope.enabled) return null;
    return resolveDarkMediaDimColor(
      scope?.opacity ?? kDefaultDarkMediaDimOpacity,
    );
  }

  @override
  bool updateShouldNotify(DarkMediaDimScope oldWidget) =>
      enabled != oldWidget.enabled || opacity != oldWidget.opacity;
}

/// 在深色模式且开启开关时，通过前景 [DecoratedBox] 为单个图片或视频画面叠加暗化遮罩。
///
/// 使用 [DecorationPosition.foreground] 不引入额外布局约束（可安全放进表格与缩放视图），
/// 也不拦截点击、双指缩放等手势；浅色模式或关闭开关时直接返回原组件零额外节点。
class DarkMediaDimmer extends StatelessWidget {
  const DarkMediaDimmer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = DarkMediaDimScope.overlayColorOf(context);
    if (color == null) {
      return child;
    }
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(color: color),
      child: child,
    );
  }
}

/// 用于 [Stack] 叠层槽位（如 `ChewieController.overlay`）的暗化遮罩层，
/// 仅在深色模式且开启开关时渲染，使用 [IgnorePointer] 透传所有播放手势。
class DarkMediaDimOverlay extends StatelessWidget {
  const DarkMediaDimOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final color = DarkMediaDimScope.overlayColorOf(context);
    if (color == null) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: SizedBox.expand(child: ColoredBox(color: color)),
    );
  }
}
