import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/motion.dart';

/// Material 3 Expressive 形态变形图标按钮（如播放圆形 ↔ 暂停圆角方形）。
///
/// - 几何形变（圆角）使用 M3E Spatial 弹簧物理驱动（带自然弹性回弹）；
/// - 色彩过渡独立使用无过冲的 Effects 曲线，避免颜色随空间弹簧过冲；
/// - 尊重系统减弱动态效果（Reduced Motion），开启时即时切换；
/// - 通过外层动态 [ClipRRect] 在动画每一帧同步裁剪背景色与内层 [Material]/[InkWell]，
///   避免 `InkWell.borderRadius` 在 `onTapDown` 时固化旧形状、导致点击变形后水波纹仍停留在点击前形状。
class MaterialExpressiveMorphButton extends StatefulWidget {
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
    this.spatialSpring = Motion.expressiveFastSpatial,
    this.effectsDuration = Motion.expressiveFastEffectsDuration,
    this.effectsCurve = Motion.expressiveFastEffectsCurve,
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
  final SpringDescription spatialSpring;
  final Duration effectsDuration;
  final Curve effectsCurve;
  final Key? surfaceKey;

  @override
  State<MaterialExpressiveMorphButton> createState() =>
      _MaterialExpressiveMorphButtonState();
}

class _MaterialExpressiveMorphButtonState
    extends State<MaterialExpressiveMorphButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _radiusController;

  @override
  void initState() {
    super.initState();
    _radiusController = AnimationController.unbounded(
      vsync: this,
      value: widget.borderRadius,
    )..addStatusListener(_handleAnimationStatus);
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _radiusController.value != widget.borderRadius) {
      _radiusController.value = widget.borderRadius;
    }
  }

  @override
  void didUpdateWidget(covariant MaterialExpressiveMorphButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.borderRadius != oldWidget.borderRadius) {
      if (Motion.isReducedMotion(context)) {
        _radiusController.value = widget.borderRadius;
      } else {
        _radiusController.animateWith(
          Motion.createSpringSimulation(
            widget.spatialSpring,
            start: _radiusController.value,
            end: widget.borderRadius,
            velocity: _radiusController.velocity,
            // borderRadius 以逻辑像素为单位，0.05px 已低于亚像素可见阈值，结算后由状态监听精确对齐目标值。
            tolerance: const Tolerance(distance: 0.05, velocity: 0.5),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _radiusController
      ..removeStatusListener(_handleAnimationStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectsDuration = Motion.resolveDuration(
      context,
      widget.effectsDuration,
    );
    final overlayColor = WidgetStateProperty.resolveWith<Color?>((states) {
      if (states.contains(WidgetState.pressed)) {
        return widget.foregroundColor.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.focused)) {
        return widget.foregroundColor.withValues(alpha: 0.10);
      }
      if (states.contains(WidgetState.hovered)) {
        return widget.foregroundColor.withValues(alpha: 0.08);
      }
      return null;
    });

    // 不在 InkWell 上设置固定 borderRadius/customBorder，让水波纹铺满矩形并完全由外层动态 ClipRRect 裁剪。
    final interactiveChild = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onTap,
        overlayColor: overlayColor,
        child: SizedBox.square(
          dimension: widget.size,
          child: Center(child: widget.child),
        ),
      ),
    );

    final animatedSurface = AnimatedContainer(
      duration: effectsDuration,
      curve: widget.effectsCurve,
      width: widget.size,
      height: widget.size,
      color: widget.backgroundColor,
      child: interactiveChild,
    );

    final button = AnimatedBuilder(
      animation: _radiusController,
      builder: (context, builtChild) {
        final animatedRadius = _radiusController.value.clamp(
          0.0,
          widget.size / 2,
        );
        final currentRadius = BorderRadius.circular(animatedRadius);
        Widget clipped = ClipRRect(
          key: widget.surfaceKey,
          borderRadius: currentRadius,
          child: builtChild,
        );
        if (widget.boxShadow != null && widget.boxShadow!.isNotEmpty) {
          clipped = DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: currentRadius,
              boxShadow: widget.boxShadow,
            ),
            child: clipped,
          );
        }
        return clipped;
      },
      child: animatedSurface,
    );

    if (widget.tooltip == null) return button;
    return Tooltip(message: widget.tooltip!, child: button);
  }
}
