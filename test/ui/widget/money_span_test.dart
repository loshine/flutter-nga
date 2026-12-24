import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/money_span.dart';

/// 按读屏内容还原金额，如 `21金币 24银币`。
String _describe(InlineSpan span) {
  final buffer = StringBuffer();
  span.visitChildren((child) {
    if (child is TextSpan) {
      buffer.write(child.text?.replaceAll('\u2060', '') ?? '');
    } else if (child is WidgetSpan) {
      final semantics = (child.child as Padding).child! as Semantics;
      buffer.write(semantics.properties.label);
    }
    return true;
  });
  return buffer.toString();
}

void main() {
  test('完整显示金银铜并省略为 0 的单位', () {
    expect(_describe(moneySpan(212453)), '21金币 24银币 53铜币');
    expect(_describe(moneySpan(100)), '1银币');
    expect(_describe(moneySpan(10005)), '1金币 5铜币');
    expect(_describe(moneySpan(0)), '0铜币');
    expect(_describe(moneySpan(-150)), '-1银币 50铜币');
  });

  test('精简显示与网页版一致：有金币不显示铜币，满 100 金不显示银币', () {
    String compact(int money) => _describe(moneySpan(money, compact: true));
    expect(compact(212453), '21金币 24银币');
    expect(compact(999999), '99金币 99银币');
    expect(compact(1002453), '100金币');
    expect(compact(2453), '24银币 53铜币');
    expect(compact(0), '0铜币');
  });

  testWidgets('三种币的 SVG 资源都能加载', (tester) async {
    for (final coin in Coin.values) {
      final info = await tester.runAsync(
        () => vg.loadPicture(SvgAssetLoader(coin.asset), null),
      );
      expect(info!.size, const Size.square(24), reason: coin.asset);
      info.picture.dispose();
    }
  });

  testWidgets('读屏读出数量与币名', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: Text.rich(moneySpan(212453)))),
    );
    expect(find.bySemanticsLabel(RegExp('金币')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('铜币')), findsOneWidget);
    handle.dispose();
  });
}
