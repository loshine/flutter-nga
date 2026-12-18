import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive 形态变形图标按钮（如播放圆形 ↔ 暂停圆角方形）。
///
/// 通过外层动态 [ClipRRect] 在动画每一帧同步裁剪背景色与内层 [Material]/[InkWell]，
/// 避免 `InkWell.borderRadius` 在 `onTapDown` 时固化旧形状、导致点击变形后水波纹仍停留在点击前形状。
class MaterialExpressiveMorphButton extends StatelessWidget {
  const MaterialExpressiveMorphButton({
    super.key,
    required this.size,
    required this.borderRadius,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.child,
    this.onTap,
    this.tooltip,
    this.boxShadow,
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
    this.surfaceKey,
  });

  final double size;
  final double borderRadius;
  final Color backgroundColor;
  final Color foregroundColor;
  final Widget child;
  final VoidCallback? onTap;
  final String? tooltip;
  final List<BoxShadow>? boxShadow;
  final Duration duration;
  final Curve curve;
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final overlayColor = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return foregroundColor.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.focused)) {
        return foregroundColor.withValues(alpha: 0.10);
      }
      if (states.contains(WidgetState.hovered)) {
        return foregroundColor.withValues(alpha: 0.08);
      }
      return null;
    });

    // 不在 InkWell 上设置固定 borderRadius/customBorder，让水波纹铺满矩形并完全由外层动态 ClipRRect 裁剪。
    final interactiveChild = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        overlayColor: overlayColor,
        child: SizedBox.square(
          dimension: size,
          child: Center(child: child),
        ),
      ),
    );

    final button = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: borderRadius),
      duration: duration,
      curve: curve,
      builder: (context, animatedRadius, builtChild) {
        final currentRadius = BorderRadius.circular(animatedRadius);
        Widget clipped = ClipRRect(
          key: surfaceKey,
          borderRadius: currentRadius,
          child: AnimatedContainer(
            duration: duration,
            curve: curve,
            width: size,
            height: size,
            color: backgroundColor,
            child: builtChild,
          ),
        );
        if (boxShadow != null && boxShadow!.isNotEmpty) {
          clipped = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: currentRadius,
              boxShadow: boxShadow,
            ),
            child: clipped,
          );
        }
        return clipped;
      },
      child: interactiveChild,
    );

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
