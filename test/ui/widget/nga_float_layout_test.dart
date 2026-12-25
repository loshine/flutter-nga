import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_nga/ui/widget/nga_float_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// 面积固定的方块：越窄越高，模拟一段文字。
class _Text extends StatelessWidget {
  const _Text(this.id, {required this.area});

  final String id;
  final double area;

  @override
  Widget build(BuildContext context) =>
      CustomSingleChildLayout(key: ValueKey(id), delegate: _AreaDelegate(area));
}

class _AreaDelegate extends SingleChildLayoutDelegate {
  const _AreaDelegate(this.area);

  final double area;

  @override
  Size getSize(BoxConstraints constraints) {
    // 查询自然宽度时没有宽度限制，按排成 20 高的一行计算。
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : area / 20;
    return Size(width, area / width);
  }

  @override
  bool shouldRelayout(_AreaDelegate oldDelegate) => oldDelegate.area != area;
}

Widget _box(String id, double width, double height) =>
    SizedBox(key: ValueKey(id), width: width, height: height);

Widget _float(NgaFloatSide side, String id, double width, double height) =>
    NgaFloat(side: side, child: _box(id, width, height));

void main() {
  Future<Rect Function(String id)> pump(
    WidgetTester tester,
    List<Widget> children, {
    double width = 400,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: Wrap(children: [NgaFloatLayout(children: children)]),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    return (String id) => tester.getRect(find.byKey(ValueKey<String>(id)));
  }

  // 浮动与旁边内容之间留 8 的间距。
  testWidgets('左右浮动同行，内容排在中间，超出浮动高度后恢复整行', (tester) async {
    final rect = await pump(tester, [
      _float(NgaFloatSide.left, 'left', 100, 60),
      _float(NgaFloatSide.right, 'right', 80, 40),
      const _Text('beside', area: 204 * 40),
      const _Text('second', area: 292 * 20),
      const _Text('below', area: 400 * 30),
    ]);
    expect(rect('left'), const Rect.fromLTWH(0, 0, 100, 60));
    expect(rect('right'), const Rect.fromLTWH(320, 0, 80, 40));
    expect(rect('beside'), const Rect.fromLTWH(108, 0, 204, 40));
    // 右浮动已经结束，只避开左浮动。
    expect(rect('second'), const Rect.fromLTWH(108, 40, 292, 20));
    expect(rect('below'), const Rect.fromLTWH(0, 60, 400, 30));
    expect(tester.getSize(find.byType(NgaFloatLayout)), const Size(400, 90));
  });

  testWidgets('一行放不下的浮动移到下一行', (tester) async {
    final rect = await pump(tester, [
      _float(NgaFloatSide.left, 'a', 250, 50),
      _float(NgaFloatSide.right, 'b', 200, 50),
    ]);
    expect(rect('a').topLeft, Offset.zero);
    expect(rect('b'), const Rect.fromLTWH(200, 50, 200, 50));
    expect(tester.getSize(find.byType(NgaFloatLayout)).height, 100);
  });

  testWidgets('旁边太窄时内容移到浮动下方，很窄的内容仍留在旁边', (tester) async {
    final rect = await pump(tester, [
      _float(NgaFloatSide.left, 'image', 330, 50),
      _box('short', 40, 20),
      _box('long', 300, 20),
    ]);
    expect(rect('short').topLeft, const Offset(338, 0));
    expect(rect('long').topLeft, const Offset(0, 50));
  });

  testWidgets('长文字比浮动高很多时，整段排在浮动下方', (tester) async {
    final rect = await pump(tester, [
      _float(NgaFloatSide.left, 'image', 200, 50),
      const _Text('long', area: 400 * 200),
    ]);
    expect(rect('long'), const Rect.fromLTWH(0, 50, 400, 200));
  });

  testWidgets('内容往下会碰到另一个浮动时，下移或收窄', (tester) async {
    // 第一个浮动旁边的内容比它高，而第二个浮动排在下面：两者之间没有空隙，下移。
    var rect = await pump(tester, [
      _float(NgaFloatSide.left, 'left', 250, 50),
      _float(NgaFloatSide.right, 'right', 200, 50),
      _box('content', 150, 80),
    ]);
    expect(rect('right').top, 50);
    expect(rect('content'), const Rect.fromLTWH(0, 50, 150, 80));

    // 剩下的空隙够宽，收窄后仍从原来的高度开始排。
    rect = await pump(tester, [
      _float(NgaFloatSide.left, 'left', 100, 200),
      _float(NgaFloatSide.right, 'top', 150, 40),
      _float(NgaFloatSide.right, 'next', 170, 40),
      const _Text('text', area: 114 * 60),
    ]);
    expect(rect('next').top, 40);
    expect(rect('text'), const Rect.fromLTRB(108, 0, 222, 60));
  });

  testWidgets('各种尺寸的浮动都不会盖住内容', (tester) async {
    final random = Random(1);
    double size(int min, int max) =>
        (min + random.nextInt(max - min)).toDouble();
    for (var round = 0; round < 200; round++) {
      final floatCount = 1 + random.nextInt(5);
      final rect = await pump(tester, [
        for (var i = 0; i < floatCount; i++)
          _float(
            NgaFloatSide.values[random.nextInt(2)],
            'float$i',
            size(30, 300),
            size(20, 150),
          ),
        for (var i = 0; i < 3; i++) _Text('text$i', area: size(20, 400) * 100),
      ]);
      for (var i = 0; i < 3; i++) {
        for (var j = 0; j < floatCount; j++) {
          final float = rect('float$j');
          final overlap = rect('text$i').intersect(
            Rect.fromLTRB(
              float.left - 8,
              float.top,
              float.right + 8,
              float.bottom,
            ),
          );
          expect(
            overlap.width > 0.01 && overlap.height > 0.01,
            isFalse,
            reason: '第 $round 轮 text$i 与 float$j 重叠 $overlap',
          );
        }
      }
    }
  });
}
