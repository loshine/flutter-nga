import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/ui/page/forum_group/forum_category_page.dart';

void main() {
  Future<void> pumpPage(WidgetTester tester, ForumCategory category) {
    return tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: ForumCategoryPage(category: category)),
        ),
      ),
    );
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
}
