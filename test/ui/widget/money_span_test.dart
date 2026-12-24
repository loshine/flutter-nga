import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/money_span.dart';

/// 按读屏内容还原金额，如 `21金币 24银币`。
String _describe(InlineSpan span) => span
    .toPlainText(includeSemanticsLabels: false, includePlaceholders: false)
    .replaceAll('\u2060', '');

List<String> _coins(InlineSpan span) {
  final labels = <String>[];
  span.visitChildren((child) {
    if (child is WidgetSpan) {
      final semantics = (child.child as Padding).child! as Semantics;
      labels.add(semantics.properties.label!);
    }
    return true;
  });
  return labels;
}

void main() {
  void expectMoney(
    int money,
    String text,
    List<String> coins, {
    bool compact = false,
  }) {
    final span = moneySpan(money, compact: compact);
    expect(_describe(span), text, reason: '$money');
    expect(_coins(span), coins, reason: '$money');
  }

  test('完整显示金银铜并省略为 0 的单位', () {
    expectMoney(212453, '21 24 53', ['金币', '银币', '铜币']);
    expectMoney(100, '1', ['银币']);
    expectMoney(10005, '1 5', ['金币', '铜币']);
    expectMoney(0, '0', ['铜币']);
    expectMoney(-150, '-1 50', ['银币', '铜币']);
  });

  test('精简显示与网页版一致：有金币不显示铜币，满 100 金不显示银币', () {
    expectMoney(212453, '21 24', ['金币', '银币'], compact: true);
    expectMoney(999999, '99 99', ['金币', '银币'], compact: true);
    expectMoney(1002453, '100', ['金币'], compact: true);
    expectMoney(2453, '24 53', ['银币', '铜币'], compact: true);
    expectMoney(0, '0', ['铜币'], compact: true);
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
