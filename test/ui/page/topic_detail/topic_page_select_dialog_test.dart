import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoSlider, CupertinoSlidingSegmentedControl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_page_select_dialog.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets('单页帖子安全渲染且禁用滑块', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeBuilder.buildLightTheme(Colors.brown),
        home: const Scaffold(
          body: TopicPageSelectDialog(currentPage: 1, maxPage: 1, maxFloor: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull);
  });

  testWidgets('支持数字直输、步进按钮与楼层模式切换', (tester) async {
    (bool, int)? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeBuilder.buildLightTheme(Colors.brown),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => TopicPageSelectDialog.show(
                  context,
                  currentPage: 2,
                  maxPage: 100,
                  maxFloor: 2000,
                  pageSelectedCallback: (isPage, target) {
                    result = (isPage, target);
                  },
                ),
                child: const Text('跳转'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();

    // 切换到楼层模式
    await tester.tap(find.text('楼层'));
    await tester.pumpAndSettle();

    // 直接输入高楼层并步进 +1
    await tester.enterText(
      find.byKey(const ValueKey('page_jump_input')),
      '1280',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('增加'));
    await tester.pump();

    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    expect(result, (false, 1281));
  });

  testWidgets('Apple 风格使用 CupertinoSlider 与 CupertinoSlidingSegmentedControl', (
    tester,
  ) async {
    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.apple,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: ThemeBuilder.applyDesignStyle(
            ThemeBuilder.buildLightTheme(Colors.brown),
            isAppleStyle: true,
          ),
          home: const Scaffold(
            body: TopicPageSelectDialog(
              currentPage: 2,
              maxPage: 20,
              maxFloor: 400,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoSlider), findsOneWidget);
    expect(find.byType(CupertinoSlidingSegmentedControl<bool>), findsOneWidget);
    // P2-1: Apple Sheet 顶栏采用 Leading「取消」+ Trailing「确认」
    final cancelTop = tester.getTopLeft(
      find.byKey(const ValueKey('apple_sheet_cancel')),
    );
    final confirmTop = tester.getTopLeft(
      find.byKey(const ValueKey('apple_sheet_confirm')),
    );
    final sliderTop = tester.getTopLeft(find.byType(CupertinoSlider));
    expect(cancelTop.dx, lessThan(confirmTop.dx));
    expect(cancelTop.dy, lessThan(sliderTop.dy));
    expect(confirmTop.dy, lessThan(sliderTop.dy));
  });

  testWidgets('maxFloor 为 null 时隐藏楼层切换并仅支持页码跳转', (tester) async {
    (bool, int)? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeBuilder.buildLightTheme(Colors.brown),
        home: Scaffold(
          body: TopicPageSelectDialog(
            currentPage: 1,
            maxPage: 5,
            maxFloor: null,
            pageSelectedCallback: (isPage, target) {
              result = (isPage, target);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('楼层'), findsNothing);
    expect(find.text('页码'), findsNothing);
    await tester.tap(find.byTooltip('增加'));
    await tester.pump();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(result, (true, 2));
  });
}
