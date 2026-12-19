import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

Widget _buildRefreshApp({
  required EasyRefreshController controller,
  FutureOr<void> Function()? onRefresh,
  FutureOr<void> Function()? onLoad,
  Header? header,
  Footer? footer,
  int itemCount = 20,
}) {
  return MaterialApp(
    theme: ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown),
      isAppleStyle: false,
    ),
    home: Scaffold(
      body: EasyRefresh(
        controller: controller,
        header: header ?? const M3ExpressiveRefreshHeader(),
        footer: footer ?? const M3ExpressiveLoadFooter(),
        onRefresh: onRefresh,
        onLoad: onLoad,
        child: ListView.builder(
          itemCount: itemCount,
          itemBuilder: (_, index) => ListTile(title: Text('Item $index')),
        ),
      ),
    ),
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxPumps = 40,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var i = 0; i < maxPumps && !condition(); i++) {
    await tester.pump(step);
  }
}

void main() {
  testWidgets(
    'M3ExpressiveRefreshHeader renders determinate progress on pull and indeterminate while refreshing',
    (tester) async {
      var refreshStarted = false;
      final refreshCompleter = Completer<void>();
      final controller = EasyRefreshController(controlFinishRefresh: true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildRefreshApp(
          controller: controller,
          onRefresh: () {
            refreshStarted = true;
            return refreshCompleter.future;
          },
        ),
      );

      // 初始空闲态不渲染指示器
      expect(find.byType(LoadingIndicator), findsNothing);

      // 下拉未松手：显示定态 LoadingIndicator.contained（value 位于 0..1）
      final gesture = await tester.startGesture(const Offset(200, 120));
      await gesture.moveBy(const Offset(0, 60));
      await tester.pump();

      final dragFinder = find.byType(LoadingIndicator);
      expect(dragFinder, findsOneWidget);
      final dragIndicator = tester.widget<LoadingIndicator>(dragFinder);
      expect(dragIndicator.value, isNotNull);
      expect(dragIndicator.value!, inInclusiveRange(0.0, 1.0));

      // 继续下拉超过 triggerOffset 并释放，等待进入刷新中不定态（value == null）
      await gesture.moveBy(const Offset(0, 140));
      await tester.pump();
      await gesture.up();
      await _pumpUntil(tester, () => refreshStarted);
      expect(refreshStarted, isTrue);

      final refreshingFinder = find.byType(LoadingIndicator);
      expect(refreshingFinder, findsOneWidget);
      expect(tester.widget<LoadingIndicator>(refreshingFinder).value, isNull);

      // 完成刷新后回弹收起，无残留异常或悬空定时器
      refreshCompleter.complete();
      controller.finishRefresh(IndicatorResult.success);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.byType(LoadingIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'M3ExpressiveLoadFooter renders compact LoadingIndicator while loading and noMore message when finished',
    (tester) async {
      var loadStarted = false;
      final loadCompleter = Completer<void>();
      final controller = EasyRefreshController(controlFinishLoad: true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildRefreshApp(
          controller: controller,
          footer: const M3ExpressiveLoadFooter(infiniteOffset: null),
          onLoad: () {
            loadStarted = true;
            return loadCompleter.future;
          },
          itemCount: 3,
        ),
      );

      // 触发上拉加载并等待真正进入 processing 态
      unawaited(controller.callLoad());
      await _pumpUntil(tester, () => loadStarted);
      expect(loadStarted, isTrue);

      final loadingFinder = find.byType(LoadingIndicator);
      expect(loadingFinder, findsOneWidget);
      final indicator = tester.widget<LoadingIndicator>(loadingFinder);
      expect(indicator.value, isNull);
      expect(
        indicator.constraints,
        const BoxConstraints.tightFor(width: 24, height: 24),
      );
      expect(find.text('正在加载…'), findsOneWidget);

      // 结束加载并标记没有更多数据
      loadCompleter.complete();
      controller.finishLoad(IndicatorResult.noMore);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // 再次上拉应展示「已经到底了」且不触发加载圈
      final gesture = await tester.startGesture(const Offset(200, 400));
      await gesture.moveBy(const Offset(0, -120));
      await tester.pump();
      expect(find.text('已经到底了'), findsOneWidget);
      expect(find.byType(LoadingIndicator), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'M3ExpressiveLoadFooter supports avoidFloatingBottomBar and explicit bottomClearance',
    (tester) async {
      const autoFooter = M3ExpressiveLoadFooter(avoidFloatingBottomBar: true);
      expect(autoFooter.safeArea, isFalse);

      const defaultFooter = M3ExpressiveLoadFooter();
      expect(defaultFooter.safeArea, isTrue);

      var loadStarted = false;
      final loadCompleter = Completer<void>();
      final controller = EasyRefreshController(controlFinishLoad: true);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildRefreshApp(
          controller: controller,
          footer: const M3ExpressiveLoadFooter(
            infiniteOffset: null,
            safeArea: false,
            bottomClearance: 72,
          ),
          onLoad: () {
            loadStarted = true;
            return loadCompleter.future;
          },
          itemCount: 3,
        ),
      );

      unawaited(controller.callLoad());
      await _pumpUntil(tester, () => loadStarted);
      expect(loadStarted, isTrue);

      final paddedFooter = find.byWidgetPredicate(
        (widget) =>
            widget is Padding &&
            widget.padding == const EdgeInsets.only(bottom: 72),
      );
      expect(paddedFooter, findsOneWidget);

      loadCompleter.complete();
      controller.finishLoad(IndicatorResult.success);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    },
  );
}
