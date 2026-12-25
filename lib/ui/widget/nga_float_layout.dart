import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// `[l]` / `[r]` 的浮动方向。
enum NgaFloatSide { left, right }

/// 标记 [NgaFloatLayout] 里浮动的子组件，其余子组件按顺序从上往下排。
class NgaFloat extends ParentDataWidget<NgaFloatParentData> {
  const NgaFloat({super.key, required this.side, required super.child});

  final NgaFloatSide side;

  @override
  void applyParentData(RenderObject renderObject) {
    final parentData = renderObject.parentData! as NgaFloatParentData;
    if (parentData.side == side) return;
    parentData.side = side;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => NgaFloatLayout;
}

class NgaFloatParentData extends ContainerBoxParentData<RenderBox> {
  NgaFloatSide? side;
}

/// 引用框、折叠框的底色和边线。
///
/// 网页版的浮动只让文字避开，框本身仍占满整行、垫在浮动下面。[spansFloats] 为 true
/// 时按所在 [NgaFloatLayout] 的整行宽度绘制，不受 [child] 被浮动挤窄的影响；为
/// false 时等同于 [DecoratedBox]。
class NgaFloatBackdrop extends SingleChildRenderObjectWidget {
  const NgaFloatBackdrop({
    super.key,
    required this.decoration,
    this.spansFloats = true,
    required Widget super.child,
  });

  final BoxDecoration decoration;
  final bool spansFloats;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderNgaFloatBackdrop(
        decoration: decoration,
        spansFloats: spansFloats,
        configuration: createLocalImageConfiguration(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderNgaFloatBackdrop renderObject,
  ) => renderObject
    ..decoration = decoration
    ..spansFloats = spansFloats
    ..configuration = createLocalImageConfiguration(context);
}

class RenderNgaFloatBackdrop extends RenderDecoratedBox {
  RenderNgaFloatBackdrop({
    required super.decoration,
    required this._spansFloats,
    super.configuration,
  });

  bool _spansFloats;
  set spansFloats(bool value) {
    if (value == _spansFloats) return;
    _spansFloats = value;
    markNeedsPaint();
  }

  /// 整行相对自身的左边缘和宽度。
  (double, double) get _span {
    if (_spansFloats) {
      for (var node = parent; node != null; node = node.parent) {
        if (node is _RenderNgaFloatLayout) {
          final origin = localToGlobal(Offset.zero, ancestor: node);
          return (-origin.dx, node.size.width);
        }
      }
    }
    return (0, size.width);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final (left, width) = _span;
    final painter = decoration.createBoxPainter(markNeedsPaint);
    painter.paint(
      context.canvas,
      offset.translate(left, 0),
      configuration.copyWith(size: Size(width, size.height)),
    );
    painter.dispose();
    final child = this.child;
    if (child != null) context.paintChild(child, offset);
  }
}

/// 图文环绕：浮动的子组件靠左 / 靠右，其余内容排在旁边，超出浮动高度后恢复整行
/// 宽度。
///
/// Flutter 的文字不能绕排，所以每个子组件整体选择排在浮动旁边或下方：旁边放不下，
/// 或窄列比放到下方更高时，移到浮动下面。
class NgaFloatLayout extends MultiChildRenderObjectWidget {
  const NgaFloatLayout({super.key, required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNgaFloatLayout();
}

class _RenderNgaFloatLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, NgaFloatParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, NgaFloatParentData> {
  /// 浮动旁边至少要留出的宽度，约一行六七个字；内容本身更窄时不受限制。
  static const _minBesideWidth = 112.0;

  /// 内容往下碰到另一个浮动时，换位置重新测量的次数上限；用完后直接排到所有
  /// 浮动下方，避免浮动很多时反复测量。
  static const _maxBesideAttempts = 3;

  /// 浮动与旁边内容之间的间距；浮动之间不留。
  static const _spacing = 8.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! NgaFloatParentData) {
      child.parentData = NgaFloatParentData();
    }
  }

  static NgaFloatParentData _dataOf(RenderBox child) =>
      child.parentData! as NgaFloatParentData;

  Iterable<RenderBox> get _children sync* {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      yield child;
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => _children.fold(
    0,
    (width, child) =>
        math.max(width, child.getMinIntrinsicWidth(double.infinity)),
  );

  @override
  double computeMaxIntrinsicWidth(double height) {
    var floats = 0.0;
    var flow = 0.0;
    final sides = <NgaFloatSide>{};
    for (final child in _children) {
      final width = child.getMaxIntrinsicWidth(double.infinity);
      final side = _dataOf(child).side;
      if (side == null) {
        flow = math.max(flow, width);
      } else {
        floats += width.ceilToDouble();
        sides.add(side);
      }
    }
    return floats + (flow > 0 ? flow + sides.length * _spacing : 0);
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _arrange(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    double? result;
    _arrange(
      constraints,
      ChildLayoutHelper.dryLayoutChild,
      onPlaced: (child, offset, childConstraints) {
        if (result != null) return;
        final distance = child.getDryBaseline(childConstraints, baseline);
        if (distance != null) result = offset.dy + distance;
      },
    );
    return result;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void performLayout() {
    size = _arrange(
      constraints,
      ChildLayoutHelper.layoutChild,
      onPlaced: (child, offset, _) => _dataOf(child).offset = offset,
    );
  }

  Size _arrange(
    BoxConstraints constraints,
    ChildLayouter layoutChild, {
    void Function(RenderBox child, Offset offset, BoxConstraints constraints)?
    onPlaced,
  }) {
    final maxWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : getMaxIntrinsicWidth(double.infinity);
    final floats = <(NgaFloatSide, Rect)>[];
    var floatsTop = 0.0;
    var floatsBottom = 0.0;
    var y = 0.0;

    // 从 top 往下 height 高的范围内，左右浮动之间的空隙；bottom 为其中最先结束的
    // 浮动的底边，没有浮动时为 null。spacing 为与两侧浮动保持的间距。
    ({double left, double right, double? bottom}) gapAt(
      double top, {
      double height = 0,
      double spacing = _spacing,
    }) {
      var left = 0.0;
      var right = maxWidth;
      double? bottom;
      for (final (side, rect) in floats) {
        if (rect.bottom <= top) continue;
        if (rect.top > top && rect.top >= top + height) continue;
        if (side == NgaFloatSide.left) {
          left = math.max(left, rect.right + spacing);
        } else {
          right = math.min(right, rect.left - spacing);
        }
        bottom = math.min(bottom ?? rect.bottom, rect.bottom);
      }
      return (left: left, right: right, bottom: bottom);
    }

    for (final child in _children) {
      final side = _dataOf(child).side;
      if (side != null) {
        final childConstraints = BoxConstraints(
          maxWidth: math.min(
            maxWidth,
            child.getMaxIntrinsicWidth(double.infinity).ceilToDouble(),
          ),
        );
        final childSize = layoutChild(child, childConstraints);
        var top = math.max(y, floatsTop);
        var gap = gapAt(top, spacing: 0);
        while (gap.bottom != null && gap.right - gap.left < childSize.width) {
          top = gap.bottom!;
          gap = gapAt(top, spacing: 0);
        }
        final offset = Offset(
          side == NgaFloatSide.left ? gap.left : gap.right - childSize.width,
          top,
        );
        floats.add((side, offset & childSize));
        floatsTop = top;
        floatsBottom = math.max(floatsBottom, top + childSize.height);
        onPlaced?.call(child, offset, childConstraints);
        continue;
      }

      final fullConstraints = BoxConstraints(maxWidth: maxWidth);
      var top = y;
      var gap = gapAt(top);
      double besideWidth() => math.max(0, gap.right - gap.left);
      void skipNarrowGaps() {
        while (gap.bottom != null &&
            besideWidth() < _minBesideWidth &&
            child.getMaxIntrinsicWidth(double.infinity) > besideWidth()) {
          top = gap.bottom!;
          gap = gapAt(top);
        }
      }

      skipNarrowGaps();
      var childConstraints = BoxConstraints(maxWidth: besideWidth());
      var childSize = layoutChild(child, childConstraints);
      for (var attempt = 1; ; attempt++) {
        // 放不进同一行的浮动会排到下面，内容往下碰到它时收窄，太窄就再下移。
        final spanned = gapAt(top, height: childSize.height);
        if (spanned.left <= gap.left && spanned.right >= gap.right) break;
        if (attempt < _maxBesideAttempts) {
          gap = spanned;
          skipNarrowGaps();
        } else {
          top = floatsBottom;
          gap = gapAt(top);
        }
        childConstraints = BoxConstraints(maxWidth: besideWidth());
        childSize = layoutChild(child, childConstraints);
      }
      var left = gap.left;
      if (gap.bottom != null && top + childSize.height > floatsBottom) {
        final below = layoutChild(child, fullConstraints);
        if (floatsBottom + below.height < top + childSize.height) {
          top = floatsBottom;
          left = 0;
          childConstraints = fullConstraints;
          childSize = below;
        } else {
          // 上面按整行宽度量过一次，换回旁边的宽度。
          childSize = layoutChild(child, childConstraints);
        }
      }
      onPlaced?.call(child, Offset(left, top), childConstraints);
      y = top + childSize.height;
    }

    return constraints.constrain(Size(maxWidth, math.max(y, floatsBottom)));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  /// 浮动最后画，盖在引用框、折叠框的底色和边线上面。
  @override
  void paint(PaintingContext context, Offset offset) {
    for (final floating in [false, true]) {
      for (final child in _children) {
        final data = _dataOf(child);
        if ((data.side != null) == floating) {
          context.paintChild(child, data.offset + offset);
        }
      }
    }
  }
}
