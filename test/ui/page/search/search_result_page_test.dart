import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/repository/forum_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/search/search_forum_page.dart';
import 'package:flutter_nga/ui/widget/simple_scroll_behavior.dart';
import 'package:flutter_nga/utils/route.dart';

import '../../../test_utils/preferences.dart';

class _FakeTopicRepository implements TopicRepository {
  final List<({String keyword, int? fid, bool content, int? page})> calls = [];
  final Map<String, Completer<TopicListData>> pendingByKeyword = {};

  @override
  Future<Set<int>> getHistoryTopicIds() async => const {};

  @override
  Future<TopicListData> searchTopic(
    String keyword,
    int? fid,
    bool content,
    int? page,
  ) {
    calls.add((keyword: keyword, fid: fid, content: content, page: page));
    final pending = pendingByKeyword.remove(keyword);
    if (pending != null) {
      return pending.future;
    }
    return Future.value(_resultFor(keyword));
  }

  static TopicListData _resultFor(String keyword) {
    return TopicListData(
      forum: const ForumInfo(),
      rows: 1,
      currentRows: 1,
      topicRows: 1,
      rRows: 1,
      topicList: {
        '0': Topic(
          tid: keyword.hashCode.abs() + 1,
          subject: '主题结果:$keyword',
          author: '测试作者',
          postDate: 1700000000,
          lastPost: 1700000000,
          replies: 3,
        ),
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeForumRepository implements ForumRepository {
  final List<String> calls = [];
  final Map<String, Completer<List<Forum>>> pendingByKeyword = {};
  final Map<String, List<Forum>> resultsByKeyword = {};

  @override
  Future<List<Forum>> getForumByName(String keyword) {
    calls.add(keyword);
    final pending = pendingByKeyword.remove(keyword);
    if (pending != null) {
      return pending.future;
    }
    final custom = resultsByKeyword[keyword];
    if (custom != null) {
      return Future.value(custom);
    }
    return Future.value([Forum(keyword.hashCode.abs() + 1, '版块结果:$keyword')]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<GoRouter> _pumpRouterApp(
  WidgetTester tester, {
  required List<Override> overrides,
  required String initialLocation,
  required List<RouteBase> routes,
  TargetPlatform platform = TargetPlatform.android,
  Size surfaceSize = const Size(400, 800),
}) async {
  final isApple = platform == TargetPlatform.iOS;
  final previousHeaderBuilder = EasyRefresh.defaultHeaderBuilder;
  final previousFooterBuilder = EasyRefresh.defaultFooterBuilder;
  debugDefaultTargetPlatformOverride = platform;
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    EasyRefresh.defaultHeaderBuilder = previousHeaderBuilder;
    EasyRefresh.defaultFooterBuilder = previousFooterBuilder;
    debugDefaultTargetPlatformOverride = null;
    tester.view.reset();
  });

  EasyRefresh.defaultHeaderBuilder = isApple
      ? () => const CupertinoHeader()
      : () => const MaterialHeader(triggerOffset: 50);
  EasyRefresh.defaultFooterBuilder = isApple
      ? () => const CupertinoFooter()
      : () => const ClassicFooter();

  final router = GoRouter(initialLocation: initialLocation, routes: routes);
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: AppDesignStyleScope(
        style: isApple ? AppDesignStyle.apple : AppDesignStyle.material,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => ScrollConfiguration(
            behavior: SimpleScrollBehavior(isAppleStyle: isApple),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<GoRouter> _pumpSearchApp(
  WidgetTester tester, {
  required List<Override> overrides,
  TargetPlatform platform = TargetPlatform.android,
}) async {
  final router = await _pumpRouterApp(
    tester,
    overrides: overrides,
    initialLocation: '/host',
    platform: platform,
    routes: [
      GoRoute(
        path: '/host',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () => Routes.navigateTo(context, Routes.SEARCH),
            child: const Text('打开搜索'),
          ),
        ),
      ),
      ...buildRoutes(),
    ],
  );

  await tester.tap(find.text('打开搜索'));
  await tester.pumpAndSettle();
  return router;
}

Future<void> _submitSearch(
  WidgetTester tester,
  String keyword, {
  Finder? submitButton,
  bool submitWithKeyboard = false,
  int closeAtFrame = 1,
  bool settle = true,
}) async {
  tester.view.viewInsets = const FakeViewPadding(bottom: 300);
  await tester.pump();
  await tester.enterText(find.byType(EditableText).first, keyword);
  await tester.pump();
  if (submitWithKeyboard) {
    await tester.testTextInput.receiveAction(TextInputAction.search);
  } else {
    await tester.tap(submitButton ?? find.byIcon(Icons.search));
  }

  const keyboardCloseFrames = 10;
  final endFrame = closeAtFrame + keyboardCloseFrames;
  for (var i = 0; i <= endFrame; i++) {
    if (i >= closeAtFrame) {
      final t = ((i - closeAtFrame) / keyboardCloseFrames).clamp(0.0, 1.0);
      tester.view.viewInsets = FakeViewPadding(bottom: 300 * (1 - t));
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // 挂起请求时刷新指示器会持续旋转，仅推进少量帧完成路由切换即可。
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }
}

void main() {
  setUp(setUpTestPreferences);

  testWidgets('Android MaterialHeader 下从搜索页跳转且软键盘收起时，首次与连续搜索均自动刷新且不串用旧结果', (
    tester,
  ) async {
    final fakeTopicRepo = _FakeTopicRepository();
    final router = await _pumpSearchApp(
      tester,
      overrides: [topicRepositoryProvider.overrideWithValue(fakeTopicRepo)],
    );

    // 第一次搜索 "123"：软键盘展开后点击搜索，跳转过程中键盘立即收起
    await _submitSearch(tester, '123', closeAtFrame: 1);

    expect(fakeTopicRepo.calls.map((c) => c.keyword), ['123']);
    expect(find.text('搜索: 123'), findsOneWidget);
    expect(find.text('主题结果:123'), findsOneWidget);

    // 返回搜索页，搜索 "456"，让请求先挂起以验证不会露出上一次 "123" 的旧结果
    router.pop();
    await tester.pumpAndSettle();

    final secondSearchCompleter = Completer<TopicListData>();
    fakeTopicRepo.pendingByKeyword['456'] = secondSearchCompleter;

    await _submitSearch(tester, '456', closeAtFrame: 2, settle: false);

    expect(fakeTopicRepo.calls.map((c) => c.keyword), ['123', '456']);
    expect(find.text('搜索: 456'), findsOneWidget);
    expect(find.text('主题结果:123'), findsNothing);

    secondSearchCompleter.complete(_FakeTopicRepository._resultFor('456'));
    await tester.pumpAndSettle();

    expect(find.text('主题结果:456'), findsOneWidget);
    expect(find.text('主题结果:123'), findsNothing);

    // 返回后再次搜索 "123"，autoDispose 释放旧状态并重新发起搜索
    router.pop();
    await tester.pumpAndSettle();

    await _submitSearch(tester, '123', closeAtFrame: 0);

    expect(fakeTopicRepo.calls.map((c) => c.keyword), ['123', '456', '123']);
    expect(find.text('主题结果:123'), findsOneWidget);
  });

  testWidgets('搜索版块在软键盘收起与连续切换关键词时自动刷新且不展示旧结果', (tester) async {
    final fakeForumRepo = _FakeForumRepository();
    final router = await _pumpSearchApp(
      tester,
      overrides: [forumRepositoryProvider.overrideWithValue(fakeForumRepo)],
    );

    // 切换到「版块」搜索
    await tester.tap(find.text('版块'));
    await tester.pumpAndSettle();

    await _submitSearch(tester, '魔兽', closeAtFrame: 1);

    expect(fakeForumRepo.calls, ['魔兽']);
    expect(find.text('版块结果:魔兽'), findsOneWidget);

    // 返回后搜索第二个关键词，挂起时不应看到旧版块结果
    router.pop();
    await tester.pumpAndSettle();

    final pending = Completer<List<Forum>>();
    fakeForumRepo.pendingByKeyword['晴风'] = pending;

    await _submitSearch(tester, '晴风', closeAtFrame: 2, settle: false);

    expect(fakeForumRepo.calls, ['魔兽', '晴风']);
    expect(find.text('版块结果:魔兽'), findsNothing);

    pending.complete([Forum(2, '版块结果:晴风')]);
    await tester.pumpAndSettle();
    expect(find.text('版块结果:晴风'), findsOneWidget);
  });

  testWidgets('iOS CupertinoHeader 下连续搜索正常刷新', (tester) async {
    final fakeTopicRepo = _FakeTopicRepository();
    await _pumpSearchApp(
      tester,
      platform: TargetPlatform.iOS,
      overrides: [topicRepositoryProvider.overrideWithValue(fakeTopicRepo)],
    );

    await _submitSearch(
      tester,
      '123',
      submitWithKeyboard: true,
      closeAtFrame: 1,
    );

    expect(fakeTopicRepo.calls.map((c) => c.keyword), ['123']);
    expect(find.text('主题结果:123'), findsOneWidget);
  });

  testWidgets('搜索版块点击普通版块与合集（stid）时均透传对应的 type 参数', (tester) async {
    final fakeForumRepo = _FakeForumRepository()
      ..resultsByKeyword['跑团'] = const [
        Forum(784, '二次元跑团综合', type: 0),
        Forum(27472488, '地下城(多人安科/TRPG区)', type: 1),
      ];
    final navigatedParams = <Map<String, String>>[];

    final router = await _pumpRouterApp(
      tester,
      overrides: [forumRepositoryProvider.overrideWithValue(fakeForumRepo)],
      initialLocation: '/search_forum',
      surfaceSize: const Size(900, 700),
      routes: [
        GoRoute(
          path: '/search_forum',
          builder: (_, _) => const SearchForumPage('跑团'),
        ),
        GoRoute(
          path: Routes.FORUM_DETAIL,
          builder: (_, state) {
            navigatedParams.add(
              Map<String, String>.from(state.uri.queryParameters),
            );
            return Scaffold(
              body: Text(
                '目标:${state.uri.queryParameters['fid']}:${state.uri.queryParameters['type']}',
              ),
            );
          },
        ),
      ],
    );

    await tester.tap(find.text('地下城(多人安科/TRPG区)'));
    await tester.pumpAndSettle();
    expect(find.text('目标:27472488:1'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('二次元跑团综合'));
    await tester.pumpAndSettle();
    expect(find.text('目标:784:0'), findsOneWidget);

    expect(navigatedParams, [
      {'fid': '27472488', 'name': '地下城(多人安科/TRPG区)', 'type': '1'},
      {'fid': '784', 'name': '二次元跑团综合', 'type': '0'},
    ]);
  });

  testWidgets('搜索版块列表在窄屏下展示版块真实图标 URL', (tester) async {
    final fakeForumRepo = _FakeForumRepository()
      ..resultsByKeyword['魔兽'] = const [
        Forum(7, '艾泽拉斯议事厅', type: 0),
        Forum(27472488, '测试合集', type: 1, iconId: 80),
      ];

    await _pumpRouterApp(
      tester,
      overrides: [forumRepositoryProvider.overrideWithValue(fakeForumRepo)],
      initialLocation: '/search_forum',
      surfaceSize: const Size(390, 844),
      routes: [
        GoRoute(
          path: '/search_forum',
          builder: (_, _) => const SearchForumPage('魔兽'),
        ),
      ],
    );

    final images = tester
        .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
        .map((widget) => widget.imageUrl)
        .toList();
    expect(images, [
      const Forum(7, '艾泽拉斯议事厅', type: 0).getIconUrl(),
      const Forum(27472488, '测试合集', type: 1, iconId: 80).getIconUrl(),
    ]);
  });
}
