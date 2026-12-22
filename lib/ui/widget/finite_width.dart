import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 可用宽度有限时不做任何事；宽度无限时（表格单元格按内容测量列宽）改用
/// [child] 的自然宽度排版。
///
/// 要占满整行的内容（`Expanded`、`CrossAxisAlignment.stretch`）放进表格前需要
/// 包一层，否则无限宽度会触发布局异常。
class FiniteWidth extends SingleChildRenderObjectWidget {
  const FiniteWidth({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFiniteWidth();
}

class _RenderFiniteWidth extends RenderProxyBox {
  BoxConstraints _finite(BoxConstraints constraints) {
    final child = this.child;
    if (child == null || constraints.hasBoundedWidth) return constraints;
    return constraints.tighten(
      width: child.getMaxIntrinsicWidth(constraints.maxHeight),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      super.computeDryLayout(_finite(constraints));

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => super.computeDryBaseline(_finite(constraints), baseline);

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_finite(constraints), parentUsesSize: true);
    size = child.size;
  }
}
