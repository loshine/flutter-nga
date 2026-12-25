import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 可用宽度不足 [minWidth] 时，[child] 仍按 [minWidth] 排版，再整体等比缩小。
///
/// 用于有固定尺寸部件的卡片：多层引用里或浮动旁边可能只剩一百多的宽度，直接排版
/// 会溢出。不用 `LayoutBuilder` 加 `FittedBox`：卡片可能在表格里，表格要查询自然
/// 尺寸。
class ShrinkToWidth extends SingleChildRenderObjectWidget {
  const ShrinkToWidth({
    super.key,
    required this.minWidth,
    required Widget super.child,
  });

  final double minWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShrinkToWidth(minWidth);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderShrinkToWidth).minWidth = minWidth;
  }
}

class _RenderShrinkToWidth extends RenderProxyBox {
  _RenderShrinkToWidth(this._minWidth);

  double _minWidth;
  set minWidth(double value) {
    if (value == _minWidth) return;
    _minWidth = value;
    markNeedsLayout();
  }

  var _scale = 1.0;

  double _scaleFor(double width) => min(1, width / _minWidth);

  /// 缩小时高度由内容决定，不受外面的限制。
  BoxConstraints _childConstraints(BoxConstraints constraints, double scale) =>
      scale < 1 ? BoxConstraints.tightFor(width: _minWidth) : constraints;

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsicHeight(
    width,
    (child, width) => child.getMinIntrinsicHeight(width),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsicHeight(
    width,
    (child, width) => child.getMaxIntrinsicHeight(width),
  );

  double _intrinsicHeight(
    double width,
    double Function(RenderBox child, double width) heightOf,
  ) {
    final child = this.child;
    if (child == null) return 0;
    final scale = _scaleFor(width);
    return heightOf(child, max(width, _minWidth)) * scale;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final scale = _scaleFor(constraints.maxWidth);
    return constraints.constrain(
      child.getDryLayout(_childConstraints(constraints, scale)) * scale,
    );
  }

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final scale = _scaleFor(constraints.maxWidth);
    final offset = child?.getDryBaseline(
      _childConstraints(constraints, scale),
      baseline,
    );
    return offset == null ? null : offset * scale;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final offset = super.computeDistanceToActualBaseline(baseline);
    return offset == null ? null : offset * _scale;
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    _scale = _scaleFor(constraints.maxWidth);
    child.layout(_childConstraints(constraints, _scale), parentUsesSize: true);
    size = constraints.constrain(child.size * _scale);
  }

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_scale == 1 || _scale <= 0) {
      layer = null;
      if (_scale == 1) super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_scale <= 0) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, position) =>
          super.hitTestChildren(result, position: position),
    );
  }

  @override
  bool paintsChild(RenderBox child) => _scale > 0;

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_scale > 0) {
      transform.multiply(_transform);
    } else {
      transform.setZero();
    }
  }
}
