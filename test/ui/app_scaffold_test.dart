import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/utils/app_snack_bar.dart';

void main() {
  testWidgets(
    'AppScaffold shows FloatingActionButton in Material and top-bar action in Apple',
    (tester) async {
      var tapped = 0;

      Widget buildApp(AppDesignStyle style) => AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          home: AppScaffold(
            title: const Text('测试页'),
            body: const Center(child: Text('内容')),
            primaryAction: AppPrimaryAction(
              tooltip: '发送',
              icon: const Icon(Icons.send),
              appleLabel: '发送',
              onPressed: () => tapped++,
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildApp(AppDesignStyle.material));
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.byType(AppTopBar), findsNothing);
      await tester.tap(find.byType(FloatingActionButton));
      expect(tapped, 1);

      await tester.pumpWidget(buildApp(AppDesignStyle.apple));
      await tester.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(AppTopBar), findsOneWidget);
      expect(find.byType(CupertinoButton), findsOneWidget);
      await tester.tap(find.text('发送'));
      expect(tapped, 2);
    },
  );

  testWidgets(
    'AppTopBar iOS back button and text primary action meet 44x44 touch target',
    (tester) async {
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AppScaffold(
                          title: const Text('详情'),
                          primaryAction: AppPrimaryAction(
                            tooltip: '完成',
                            icon: const Icon(Icons.check),
                            appleLabel: '完成',
                            onPressed: () {},
                          ),
                          body: const SizedBox.expand(),
                        ),
                      ),
                    );
                  },
                  child: const Text('进入'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('进入'));
      await tester.pumpAndSettle();

      final backButton = find.descendant(
        of: find.byTooltip('返回'),
        matching: find.byType(CupertinoButton),
      );
      final actionButton = find.descendant(
        of: find.byTooltip('完成'),
        matching: find.byType(CupertinoButton),
      );
      final backSize = tester.getSize(backButton);
      final actionSize = tester.getSize(actionButton);
      expect(backSize.width, greaterThanOrEqualTo(44));
      expect(backSize.height, greaterThanOrEqualTo(44));
      expect(actionSize.width, greaterThanOrEqualTo(44));
      expect(actionSize.height, greaterThanOrEqualTo(44));
    },
  );

  for (final initiallyVisible in [true, false]) {
    testWidgets(
      'Material FAB ${initiallyVisible ? '切换为隐藏后' : '初始隐藏时'}，撤销提示仍在屏幕内且可点击',
      (tester) async {
        late BuildContext bodyContext;
        var undone = 0;

        Widget buildApp({required bool fabVisible}) => MaterialApp(
          home: AppScaffold(
            title: const Text('收藏'),
            bottomNavigationBar: const SizedBox(height: 80),
            primaryAction: AppPrimaryAction(
              tooltip: '添加',
              icon: const Icon(Icons.add),
              visible: fabVisible,
              onPressed: () {},
            ),
            // 与首页「收藏」一致：列表页自带内层 Scaffold，提示由外层 Scaffold 展示。
            body: Scaffold(
              body: Builder(
                builder: (context) {
                  bodyContext = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildApp(fabVisible: initiallyVisible));
        await tester.pumpWidget(buildApp(fabVisible: false));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingActionButton), findsNothing);

        AppSnackBar.undo(
          bodyContext,
          message: '已移除书签',
          onUndo: () => undone++,
          onCommit: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('撤销').hitTestable(), findsOneWidget);
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(undone, 1);
      },
    );
  }
}
