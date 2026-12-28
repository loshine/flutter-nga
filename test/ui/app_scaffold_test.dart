import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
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

  testWidgets(
    'AppScaffold extendBodyBehindAppBar injects top inset and transitions Scroll Edge divider on Apple only',
    (tester) async {
      late double observedTopPadding;

      Widget buildApp(AppDesignStyle style, {bool highContrast = false}) {
        return AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MediaQuery(
            data: MediaQueryData(
              size: const Size(390, 844),
              highContrast: highContrast,
            ),
            child: MaterialApp(
              theme: ThemeData(platform: TargetPlatform.iOS),
              home: AppScaffold(
                title: const Text('滚动页'),
                extendBodyBehindAppBar: true,
                body: Builder(
                  builder: (context) {
                    observedTopPadding = MediaQuery.paddingOf(context).top;
                    return ListView.builder(
                      padding: EdgeInsets.only(top: observedTopPadding),
                      itemCount: 30,
                      itemBuilder: (_, i) =>
                          SizedBox(height: 56, child: Text('条目 $i')),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }

      // Material 分支不受 extendBodyBehindAppBar 影响，保持零侵入
      await tester.pumpWidget(buildApp(AppDesignStyle.material));
      final materialScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(materialScaffold.extendBodyBehindAppBar, isFalse);

      // Apple 分支启用穿透并注入 AppTopBar 高度，静止态隐藏 0.5pt 底边线
      await tester.pumpWidget(buildApp(AppDesignStyle.apple));
      final appleScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(appleScaffold.extendBodyBehindAppBar, isTrue);
      expect(observedTopPadding, greaterThanOrEqualTo(48));

      double topBarDividerOpacity() {
        final animated = tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('app_top_bar_scroll_edge_divider')),
        );
        return animated.opacity;
      }

      expect(topBarDividerOpacity(), 0.0);

      // 列表向下滚入顶栏下方后，底边线淡入
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(topBarDividerOpacity(), 1.0);

      // 滚回顶部后再次隐藏底边线
      await tester.drag(find.byType(ListView), const Offset(0, 260));
      await tester.pumpAndSettle();
      expect(topBarDividerOpacity(), 0.0);

      // 高对比度无障碍模式下静止态仍保持边框可见
      await tester.pumpWidget(
        buildApp(AppDesignStyle.apple, highContrast: true),
      );
      await tester.pumpAndSettle();
      expect(topBarDividerOpacity(), 1.0);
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

  testWidgets('Apple AppTopBar 与底部分段栏在 AX5 超大辅助字体下零溢出并限制缩放上限', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.apple,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(3.1)),
            child: child!,
          ),
          home: AppScaffold(
            title: const Text('漩涡书院'),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: AppSegmentedControl<int>(
                  segments: const [
                    AppSegment(value: 0, label: '最新'),
                    AppSegment(value: 1, label: '精华'),
                    AppSegment(value: 2, label: '子版'),
                  ],
                  selected: 0,
                  onChanged: (_) {},
                ),
              ),
            ),
            body: const Center(child: Text('正文内容')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final titleScale = MediaQuery.textScalerOf(
      tester.element(find.text('漩涡书院')),
    ).scale(17);
    expect(titleScale, closeTo(17 * 1.30, 0.01));

    final segmentScale = MediaQuery.textScalerOf(
      tester.element(find.text('最新')),
    ).scale(13);
    expect(segmentScale, closeTo(13 * 1.20, 0.01));

    // 正文不受顶栏缩放上限限制，仍完整响应 AX5 缩放
    final bodyScale = MediaQuery.textScalerOf(tester.element(find.text('正文内容')))
        .scale(17);
    expect(bodyScale, closeTo(17 * 3.1, 0.01));
  });
}
