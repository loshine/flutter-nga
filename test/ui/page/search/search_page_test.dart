import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoButton, CupertinoIcons, CupertinoSearchTextField;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/search/search_page.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/preferences.dart';

Future<void> _pumpSearchHost(WidgetTester tester, {int? fid}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeBuilder.buildLightTheme(Colors.brown),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => SearchPage(fid: fid)),
              ),
              child: const Text('打开搜索'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(setUpTestPreferences);

  testWidgets('搜索页使用 M3 SearchBar（自动聚焦、无双搜索图标、留足左右边距）与 SegmentedButton', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: const SearchPage(fid: -7),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final searchBar = find.byType(SearchBar);
    expect(searchBar, findsOneWidget);
    // 独立展示时左右边距均与下方卡片对齐（16dp），高度符合 M3 56dp 规范
    final rect = tester.getRect(searchBar);
    expect(rect.left, greaterThanOrEqualTo(Dimen.spacingL));
    expect(rect.height, greaterThanOrEqualTo(56));
    expect(
      tester.getSize(find.byType(Scaffold)).width - rect.right,
      greaterThanOrEqualTo(Dimen.spacingL),
    );
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.scrolledUnderElevation, 0);
    final verticalScroll = ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 500,
        pixels: 120,
        viewportDimension: 400,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      ),
      context: tester.element(find.byType(AppBar)),
      depth: 0,
    );
    expect(appBar.notificationPredicate(verticalScroll), isFalse);

    // 只有一个搜索图标按钮，无冗余重复图标
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.byType(SegmentedButton<int>), findsNWidgets(2));
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);

    // 切换到「版块」显示简明说明
    await tester.tap(find.text('版块'));
    await tester.pumpAndSettle();
    expect(find.textContaining('按关键词匹配 NGA 版块名称'), findsOneWidget);

    // 切换到「用户」显示用户名/用户ID 分段按钮
    await tester.tap(find.text('用户'));
    await tester.pumpAndSettle();
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('用户ID'), findsOneWidget);
  });

  testWidgets('带返回按钮进入搜索页时，搜索框与返回按钮之间有间隔', (tester) async {
    await _pumpSearchHost(tester, fid: -7);

    await tester.tap(find.text('打开搜索'));
    await tester.pumpAndSettle();

    final backRect = tester.getRect(find.byType(BackButton));
    final barRect = tester.getRect(find.byType(SearchBar));
    expect(
      barRect.left - backRect.right,
      greaterThanOrEqualTo(Dimen.spacingXS),
    );
  });

  testWidgets('桌面端宽屏以 Spotlight 居中弹窗打开搜索页，且跨断点不丢失输入', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });

    final searchRoute = buildRoutes().firstWhere(
      (r) => r.path == Routes.SEARCH,
    );
    final router = GoRouter(
      initialLocation: '/host',
      routes: [
        GoRoute(
          path: '/host',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('${Routes.SEARCH}?fid=-7'),
              child: const Text('打开搜索弹窗'),
            ),
          ),
        ),
        searchRoute,
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 52,
          child: MaterialApp.router(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: true,
              isMacDesktop: true,
            ),
            routerConfig: router,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开搜索弹窗'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.text('当前版块'), findsOneWidget);
    expect(find.text('包括正文'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '魔兽世界');
    await tester.pump();

    // 拖动窗口宽度跨过 600pt，已输入关键词保持不丢
    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    expect(find.text('魔兽世界'), findsOneWidget);

    // 切换搜索类型
    await tester.tap(find.text('用户'));
    await tester.pumpAndSettle();
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('用户ID'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsNothing);
  });

  testWidgets('关闭并重新打开搜索页时，空输入框不残留清除按钮', (tester) async {
    await _pumpSearchHost(tester);

    await tester.tap(find.text('打开搜索'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);

    await tester.enterText(find.byType(SearchBar), '魔兽世界');
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开搜索'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('P2-4: iOS 搜索页顶栏右侧显示「取消」关闭动作且无冗余返回与「搜索」按钮', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: true,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      fullscreenDialog: true,
                      builder: (_) => const SearchPage(fid: -7),
                    ),
                  ),
                  child: const Text('打开搜索'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开搜索'));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoSearchTextField), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.back), findsNothing);
    expect(find.widgetWithText(TextButton, '搜索'), findsNothing);

    final cancelButton = find.widgetWithText(CupertinoButton, '取消');
    expect(cancelButton, findsOneWidget);
    final cancelSize = tester.getSize(cancelButton);
    expect(cancelSize.width, greaterThanOrEqualTo(44));
    expect(cancelSize.height, greaterThanOrEqualTo(44));

    await tester.tap(cancelButton);
    await tester.pumpAndSettle();
    expect(find.byType(SearchPage), findsNothing);
  });
}
