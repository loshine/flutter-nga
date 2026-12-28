import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/preferences.dart';

/// 打开搜索页，返回搜索后跳转到的地址列表。
Future<List<Uri>> _pumpSearch(
  WidgetTester tester, {
  int? fid,
  bool isApple = false,
}) async {
  final visited = <Uri>[];
  final router = GoRouter(
    initialLocation: '/host',
    routes: [
      GoRoute(path: '/host', builder: (_, _) => const Scaffold()),
      buildRoutes().firstWhere((r) => r.path == Routes.SEARCH),
      for (final path in [
        Routes.SEARCH_TOPIC_LIST,
        Routes.SEARCH_FORUM,
        Routes.USER,
      ])
        GoRoute(
          path: path,
          builder: (_, state) {
            if (visited.lastOrNull != state.uri) visited.add(state.uri);
            return const Scaffold();
          },
        ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      child: AppDesignStyleScope(
        style: isApple ? AppDesignStyle.apple : AppDesignStyle.material,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: ToastificationWrapper(
          child: MaterialApp.router(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: isApple,
            ),
            routerConfig: router,
          ),
        ),
      ),
    ),
  );
  router.push('${Routes.SEARCH}${fid == null ? '' : '?fid=$fid'}');
  await tester.pumpAndSettle();
  return visited;
}

Finder _chip(String text) => find.widgetWithText(InputChip, text);

void main() {
  testWidgets('没有记录时不显示，搜索后出现', (tester) async {
    setUpTestPreferences();
    final visited = await _pumpSearch(tester);
    expect(find.text('搜索记录'), findsNothing);

    // 空白关键词不记录
    await tester.enterText(find.byType(SearchBar), '  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('搜索记录'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    await tester.enterText(find.byType(SearchBar), ' 魔兽 ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(visited.single.queryParameters['content'], '0');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('搜索记录'), findsOneWidget);
    expect(_chip('魔兽'), findsOneWidget);
  });

  testWidgets('点击记录按当前选项搜索，并填入搜索框、移到最前', (tester) async {
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: ['wow', 'hs'],
      },
    );
    final visited = await _pumpSearch(tester, fid: -7);

    await tester.tap(find.text('包括正文'));
    await tester.pumpAndSettle();
    await tester.tap(_chip('hs'));
    await tester.pumpAndSettle();

    expect(visited.single.path, Routes.SEARCH_TOPIC_LIST);
    expect(visited.single.queryParameters, {
      'keyword': 'hs',
      'fid': '-7',
      'content': '1',
    });

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<SearchBar>(find.byType(SearchBar)).controller?.text,
      'hs',
    );
    expect(
      tester.getTopLeft(_chip('hs')).dx,
      lessThan(tester.getTopLeft(_chip('wow')).dx),
    );
  });

  testWidgets('记录随搜索类型切换，用户名与用户ID 分开', (tester) async {
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: ['topic'],
        PrefsKeys.searchHistoryForum: ['forum'],
        PrefsKeys.searchHistoryUserName: ['name'],
        PrefsKeys.searchHistoryUserId: ['123'],
      },
    );
    final visited = await _pumpSearch(tester);
    expect(_chip('topic'), findsOneWidget);

    for (final (tab, keyword) in [
      ('版块', 'forum'),
      ('用户', 'name'),
      ('用户ID', '123'),
    ]) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsOneWidget);
      expect(_chip(keyword), findsOneWidget);
    }

    await tester.tap(_chip('123'));
    await tester.pumpAndSettle();
    expect(visited.single.path, Routes.USER);
    expect(visited.single.queryParameters, {'uid': '123'});
  });

  testWidgets('删除单条不触发搜索，清空需要确认且只清当前类型', (tester) async {
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: ['a1', 'b2', 'c3'],
        PrefsKeys.searchHistoryForum: ['forum'],
      },
    );
    final visited = await _pumpSearch(tester);

    await tester.tap(
      find.descendant(of: _chip('b2'), matching: find.byTooltip('删除')),
    );
    await tester.pumpAndSettle();
    expect(_chip('b2'), findsNothing);
    expect(find.byType(InputChip), findsNWidgets(2));
    expect(visited, isEmpty);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsNWidgets(2));

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空').last);
    await tester.pumpAndSettle();
    expect(find.text('搜索记录'), findsNothing);

    await tester.tap(find.text('版块'));
    await tester.pumpAndSettle();
    expect(_chip('forum'), findsOneWidget);
  });

  testWidgets('Apple 风格手机布局使用 Inset Grouped 列表显示记录，超长关键词不溢出且支持单条删除', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: ['长' * 100, 'wow'],
      },
    );
    final visited = await _pumpSearch(tester, isApple: true);

    expect(find.byType(InputChip), findsNothing);
    expect(find.byIcon(CupertinoIcons.clock), findsNWidgets(2));
    expect(find.byKey(const ValueKey('wow')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(ValueKey('长' * 100))).width,
      lessThanOrEqualTo(390),
    );
    expect(tester.takeException(), isNull);

    // 行尾轻删仅移除单条记录，不触发搜索跳转
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('wow')),
        matching: find.byTooltip('删除'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('wow')), findsNothing);
    expect(find.byIcon(CupertinoIcons.clock), findsOneWidget);
    expect(visited, isEmpty);
  });

  testWidgets('桌面弹窗记录较多时可滚动到末尾', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: [
          for (var i = 0; i < 20; i++) 'keyword number $i',
        ],
      },
    );
    try {
      final visited = await _pumpSearch(tester, isApple: true);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
      expect(tester.takeException(), isNull);

      final last = find.byKey(const ValueKey('keyword number 19'));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(visited.single.queryParameters['keyword'], 'keyword number 19');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
