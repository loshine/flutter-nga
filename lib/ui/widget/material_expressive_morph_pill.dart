import 'dart:math' as math;

import 'package:flutter/rendering.dart'
    show OverflowBoxFit, RenderAligningShiftedBox;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/motion.dart';

/// Material 3 Expressive 悬浮胶囊：内容切换时外形保持连续，用弹簧变宽变窄。
///
/// - 宽度由 Spatial 弹簧驱动（可回弹），中途反向时沿用当前宽度和速度；
/// - 内容按 [child] 的 key 区分，切换时旧内容先淡出、新内容再淡入，颜色和透明度
///   使用无过冲的 Effects 曲线；key 相同时只更新内容并过渡宽度；
/// - 系统开启减弱动态效果时直接切换。
class MaterialExpressiveMorphPill extends StatelessWidget {
  const MaterialExpressiveMorphPill({
    super.key,
    this.surfaceKey,
    required this.color,
    required this.side,
    required this.elevation,
    required this.shadowColor,
    required this.maxContentWidth,
    required this.child,
  });

  final Key? surfaceKey;
  final Color color;
  final BorderSide side;
  final double elevation;
  final Color shadowColor;

  /// 内容的最大宽度。父级约束比它宽时，多出的部分留给弹簧过冲。
  final double maxContentWidth;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: Motion.resolveDuration(
        context,
        Motion.expressiveDefaultEffectsDuration,
      ),
      curve: Motion.expressiveDefaultEffectsCurve,
      builder: (context, animatedColor, child) => Material(
        key: surfaceKey,
        color: animatedColor,
        surfaceTintColor: Colors.transparent,
        elevation: elevation,
        shadowColor: shadowColor,
        shape: StadiumBorder(side: side),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
      child: _SpringSizeBox(
        animate: !Motion.isReducedMotion(context),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxContentWidth),
          child: AnimatedSwitcher(
            duration: Motion.resolveDuration(
              context,
              Motion.expressiveDefaultEffectsDuration,
            ),
            switchInCurve: const Interval(
              0.35,
              1,
              curve: Motion.expressiveDefaultEffectsCurve,
            ),
            // 退出时动画从 1 走到 0，因此在前 35% 的时间内淡出完毕。
            switchOutCurve: const Interval(0.65, 1),
            layoutBuilder: _layoutContents,
            child: child,
          ),
        ),
      ),
    );
  }

  /// 只由当前内容决定尺寸；退出中的内容保持原宽度居中，由胶囊裁剪。
  Widget _layoutContents(Widget? currentChild, List<Widget> previousChildren) {
    // 两种状态的组件结构相同，内容转为退出时不会重建内部状态。
    Widget layer(Widget child, {required bool exiting}) {
      final inset = exiting ? 0.0 : null;
      return Positioned(
        key: child.key,
        left: inset,
        top: inset,
        right: inset,
        bottom: inset,
        child: IgnorePointer(
          ignoring: exiting,
          child: OverflowBox(
            fit: exiting ? OverflowBoxFit.max : OverflowBoxFit.deferToChild,
            minWidth: 0,
            maxWidth: maxContentWidth,
            minHeight: 0,
            maxHeight: exiting ? double.infinity : null,
            child: child,
          ),
        ),
      );
    }

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        for (final previous in previousChildren) layer(previous, exiting: true),
        if (currentChild != null) layer(currentChild, exiting: false),
      ],
    );
  }
}

/// 子组件尺寸变化时，自身宽度以弹簧过渡到新尺寸，高度随宽度的进度变化。
class _SpringSizeBox extends StatefulWidget {
  const _SpringSizeBox({required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  State<_SpringSizeBox> createState() => _SpringSizeBoxState();
}

class _SpringSizeBoxState extends State<_SpringSizeBox>
    with SingleTickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => _SpringSizeRenderWidget(
    vsync: this,
    animate: widget.animate,
    child: widget.child,
  );
}

class _SpringSizeRenderWidget extends SingleChildRenderObjectWidget {
  const _SpringSizeRenderWidget({
    required this.vsync,
    required this.animate,
    required super.child,
  });

  final TickerProvider vsync;
  final bool animate;

  @override
  _RenderSpringSize createRenderObject(BuildContext context) =>
      _RenderSpringSize(vsync: vsync, animate: animate);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSpringSize renderObject,
  ) {
    renderObject.animate = animate;
  }
}

class _RenderSpringSize extends RenderAligningShiftedBox {
  _RenderSpringSize({required TickerProvider vsync, required this.animate})
    : super(alignment: Alignment.center, textDirection: null) {
    _width = AnimationController.unbounded(vsync: vsync)
      ..addListener(_onTick)
      ..addStatusListener(_onStatusChanged);
  }

  bool animate;

  late final AnimationController _width;
  Size? _target;
  double _beginWidth = 0;
  double _beginHeight = 0;
  double _laidOutWidth = 0;

  void _onTick() {
    // 布局过程中改写控制器时宽度已同步，不能再次标记布局。
    if (_width.value != _laidOutWidth) markNeedsLayout();
  }

  void _onStatusChanged(AnimationStatus status) {
    final target = _target;
    if (status == AnimationStatus.completed &&
        target != null &&
        _width.value != target.width) {
      // 弹簧停在容差范围内，对齐到准确宽度。
      _width.value = target.width;
    }
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    final target = child.size;
    final previousTarget = _target;
    _target = target;

    if (previousTarget == null || !animate) {
      _jumpTo(target);
    } else if (target != previousTarget ||
        (!_width.isAnimating && _width.value != target.width)) {
      if (target.width == _width.value) {
        _jumpTo(target);
      } else {
        _springTo(target);
      }
    }

    _laidOutWidth = _width.value;
    final distance = target.width - _beginWidth;
    final progress = distance == 0
        ? 1.0
        : ((_laidOutWidth - _beginWidth) / distance).clamp(0.0, 1.0);
    size = constraints.constrain(
      Size(
        math.max(0, _laidOutWidth),
        _beginHeight + (target.height - _beginHeight) * progress,
      ),
    );
    alignChild();
  }

  void _jumpTo(Size target) {
    _beginWidth = target.width;
    _beginHeight = target.height;
    _laidOutWidth = target.width;
    _width.value = target.width;
  }

  void _springTo(Size target) {
    _beginWidth = _width.value;
    _beginHeight = size.height;
    _laidOutWidth = _width.value;
    _width.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastSpatial,
        start: _width.value,
        end: target.width,
        velocity: _width.velocity,
        tolerance: const Tolerance(distance: 0.1, velocity: 1),
      ),
    );
  }

  @override
  void detach() {
    _width.stop();
    super.detach();
  }

  @override
  void dispose() {
    _width.dispose();
    super.dispose();
  }
}
