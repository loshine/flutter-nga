import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/forum_group/forum_category_page.dart';
import 'package:flutter_nga/ui/widget/forum_grid_item_widget.dart';

void main() {
  Future<void> pumpPage(
    WidgetTester tester,
    ForumCategory category, {
    TextScaler? textScaler,
    AppDesignStyle style = AppDesignStyle.material,
  }) async {
    Widget home = Scaffold(body: ForumCategoryPage(category: category));
    if (textScaler != null) {
      home = MediaQuery(
        data: MediaQueryData(textScaler: textScaler),
        child: home,
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(home: home),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tapping a group header collapses and expands its forums', (
    tester,
  ) async {
    await pumpPage(
      tester,
      const ForumCategory('other', '网事杂谈', [
        ForumGroup('网事杂谈', [Forum(-7, '大漩涡')]),
        ForumGroup('IT软硬件', [Forum(334, '硬件配置')]),
      ]),
    );

    expect(find.text('大漩涡'), findsOneWidget);
    expect(find.text('硬件配置'), findsOneWidget);

    await tester.tap(find.text('网事杂谈'));
    await tester.pumpAndSettle();
    expect(find.text('大漩涡'), findsNothing);
    expect(find.text('硬件配置'), findsOneWidget);

    await tester.tap(find.text('网事杂谈'));
    await tester.pumpAndSettle();
    expect(find.text('大漩涡'), findsOneWidget);
  });

  testWidgets('a single-group category has no collapsible header', (
    tester,
  ) async {
    await pumpPage(
      tester,
      const ForumCategory('trad', '传统游戏', [
        ForumGroup('传统游戏', [Forum(1, '炉石传说')]),
      ]),
    );

    expect(find.text('传统游戏'), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    expect(find.text('炉石传说'), findsOneWidget);
  });

  testWidgets('wide viewport adapts grid columns beyond 3', (tester) async {
    tester.view.physicalSize = const Size(960, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpPage(
      tester,
      const ForumCategory('trad', '传统游戏', [
        ForumGroup('传统游戏', [
          Forum(1, '版块1'),
          Forum(2, '版块2'),
          Forum(3, '版块3'),
          Forum(4, '版块4'),
        ]),
      ]),
    );

    final firstTop = tester.getTopLeft(find.text('版块1')).dy;
    final fourthTop = tester.getTopLeft(find.text('版块4')).dy;
    expect(fourthTop, equals(firstTop));
  });

  for (final width in [320.0, 360.0, 393.0, 411.0, 440.0]) {
    testWidgets('mobile viewport (${width.toInt()}dp) stays 3 columns', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpPage(
        tester,
        const ForumCategory('trad', '传统游戏', [
          ForumGroup('传统游戏', [
            Forum(1, '版块1'),
            Forum(2, '版块2'),
            Forum(3, '版块3'),
            Forum(4, '版块4'),
          ]),
        ]),
      );

      final firstTop = tester.getTopLeft(find.text('版块1')).dy;
      final thirdTop = tester.getTopLeft(find.text('版块3')).dy;
      final fourthTop = tester.getTopLeft(find.text('版块4')).dy;
      expect(thirdTop, equals(firstTop));
      expect(fourthTop, greaterThan(firstTop));
    });
  }

  testWidgets('long forum names wrap up to 2 lines without misaligning icons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpPage(
      tester,
      const ForumCategory('trad', '传统游戏', [
        ForumGroup('传统游戏', [
          Forum(1, '漩涡书院'),
          Forum(2, '英雄联盟 Let\'s Gank'),
          Forum(3, '消费电子 IT新闻'),
        ]),
      ]),
    );

    final longText = tester.widget<Text>(find.text('英雄联盟 Let\'s Gank'));
    expect(longText.maxLines, 2);

    // 同行短名称与两行长名称的版块名顶边（及上方图标）保持水平对齐。
    final shortTop = tester.getTopLeft(find.text('漩涡书院')).dy;
    final longTop = tester.getTopLeft(find.text('英雄联盟 Let\'s Gank')).dy;
    expect(longTop, equals(shortTop));
    expect(tester.takeException(), isNull);
  });

  testWidgets('large system text scale does not overflow 2-line forum names', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpPage(
      tester,
      const ForumCategory('trad', '传统游戏', [
        ForumGroup('传统游戏', [
          Forum(1, '一只IT喵的自我修养'),
          Forum(2, '英雄联盟 Let\'s Gank'),
          Forum(3, '消费电子 IT新闻'),
        ]),
      ]),
      textScaler: const TextScaler.linear(1.5),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple 宽屏卡片按行自适应高度：纯单行无多余底白、单双行混排图标对齐且等高', (tester) async {
    tester.view.physicalSize = const Size(960, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const category = ForumCategory('trad', '传统游戏', [
      ForumGroup('纯单行组', [Forum(1, '漩涡书院'), Forum(2, '晴风村')]),
      ForumGroup('混排组', [Forum(3, '篮球'), Forum(4, '一只超级长的测试版块名称确保换行到第二行')]),
    ]);

    await pumpPage(tester, category, style: AppDesignStyle.apple);

    final singleCardRect = tester.getRect(
      find.ancestor(
        of: find.text('漩涡书院'),
        matching: find.byType(ForumGridItemWidget),
      ),
    );
    final singleTextRect = tester.getRect(find.text('漩涡书院'));
    expect(singleCardRect.height, lessThanOrEqualTo(86));
    expect(
      singleCardRect.bottom - singleTextRect.bottom,
      lessThanOrEqualTo(12),
    );

    final mixedShortCard = tester.getRect(
      find.ancestor(
        of: find.text('篮球'),
        matching: find.byType(ForumGridItemWidget),
      ),
    );
    final mixedLongCard = tester.getRect(
      find.ancestor(
        of: find.text('一只超级长的测试版块名称确保换行到第二行'),
        matching: find.byType(ForumGridItemWidget),
      ),
    );
    expect(mixedShortCard.height, equals(mixedLongCard.height));
    expect(mixedLongCard.height, greaterThan(singleCardRect.height));
    expect(
      tester.getTopLeft(find.text('篮球')).dy,
      equals(tester.getTopLeft(find.text('一只超级长的测试版块名称确保换行到第二行')).dy),
    );
    expect(tester.takeException(), isNull);

    await pumpPage(
      tester,
      category,
      style: AppDesignStyle.apple,
      textScaler: const TextScaler.linear(3.1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple 手机紧凑网格按行自适应高度：纯单行收紧且混排图标对齐，AX5 零溢出', (tester) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const category = ForumCategory('trad', '传统游戏', [
      ForumGroup('传统游戏', [
        Forum(1, '漩涡书院'),
        Forum(2, '晴风村'),
        Forum(3, '音乐影视'),
        Forum(4, '篮球'),
        Forum(5, '英雄联盟 Let\'s Gank'),
        Forum(6, '生命之杯'),
      ]),
    ]);

    await pumpPage(tester, category, style: AppDesignStyle.apple);
    final row1Item = tester.getRect(
      find.ancestor(
        of: find.text('漩涡书院'),
        matching: find.byType(ForumGridItemWidget),
      ),
    );
    expect(row1Item.height, lessThanOrEqualTo(86));
    expect(
      tester.getTopLeft(find.text('篮球')).dy,
      equals(tester.getTopLeft(find.text('英雄联盟 Let\'s Gank')).dy),
    );
    expect(tester.takeException(), isNull);

    await pumpPage(
      tester,
      category,
      style: AppDesignStyle.apple,
      textScaler: const TextScaler.linear(3.1),
    );
    expect(tester.takeException(), isNull);
  });
}
