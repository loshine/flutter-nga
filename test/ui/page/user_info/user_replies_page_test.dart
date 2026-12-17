import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_nga/ui/page/user_info/user_replies_page.dart';
import 'package:flutter_nga/ui/page/user_info/user_reply_list_item_widget.dart';
import 'package:flutter_nga/utils/route.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _FakeUserRepliesRepository implements TopicRepository {
  _FakeUserRepliesRepository({
    required this.repliesData,
    this.locatedByPid = const {},
  });

  final TopicListData repliesData;
  final Map<int, LocatedReplyTarget?> locatedByPid;
  final List<int> locatedPids = [];
  final List<int?> singleReplyPids = [];

  @override
  Future<TopicListData> getUserReplies(int authorid, int page) async =>
      repliesData;

  @override
  Future<LocatedReplyTarget?> locateReplyPage(int pid) async {
    locatedPids.add(pid);
    return locatedByPid[pid];
  }

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) async {
    singleReplyPids.add(pid);
    return TopicDetailData(
      userList: {'42': User(uid: 42, username: '测试用户')},
      replyList: {
        '0': Reply.fromJson({
          'tid': 100,
          'fid': -7,
          'pid': pid ?? 0,
          'lou': 0,
          'authorid': 42,
          'content': '单条回复页内容#$pid',
          'postdate': '12:00',
        }),
      },
      groupList: const {},
      medalList: const {},
      reputationList: const {},
      rows: 1,
      currentRows: 1,
      replyPageRows: 20,
      topic: const Topic(tid: 100, fid: -7, subject: '测试原帖'),
      hotReplies: const [],
    );
  }

  @override
  Future<Set<int>> getHistoryTopicIds() async => const {};

  @override
  Future<int> insertTopicHistory(TopicHistory history) async => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticTopicSinglePageNotifier extends TopicSinglePageNotifier {
  _StaticTopicSinglePageNotifier(super.key, this.builder);

  final TopicSinglePageState Function(TopicSinglePageKey key) builder;

  @override
  Future<TopicSinglePageState> refresh() async {
    return state = builder(key);
  }
}

TopicListData _buildRepliesFixture() {
  return TopicListData(
    forum: const ForumInfo(),
    rows: 3,
    currentRows: 3,
    topicRows: 35,
    rRows: 20,
    topicList: {
      // 故意乱序，验证按回复时间倒序排序
      '0': const Topic(
        tid: 100,
        fid: -7,
        subject: '较早的回复所在主题',
        replies: 15,
        postDate: 1700000000,
        reply: TopicReply(100, 5001, 42, 0, 1700000100, '', '较早发布的回复内容'),
      ),
      '1': const Topic(
        tid: 100,
        fid: -7,
        subject: '同一主题的第二条回复',
        replies: 15,
        postDate: 1700000000,
        reply: TopicReply(
          100,
          5002,
          42,
          0,
          1700000900,
          '回复小标题',
          '最新回复正文[img]./mon_202612/15/pic.jpg[/img]',
        ),
      ),
      '2': const Topic(
        tid: 200,
        fid: -7,
        subject: '没有附带回复正文的主题',
        replies: 3,
        postDate: 1700000050,
      ),
    },
  );
}

void main() {
  testWidgets('展示回复正文、按回复时间倒序且图片降级为链接占位，点击携带 pid 跳转', (tester) async {
    Uri? navigatedUri;
    final repo = _FakeUserRepliesRepository(
      repliesData: _buildRepliesFixture(),
    );

    final router = GoRouter(
      initialLocation: '/replies',
      routes: [
        GoRoute(
          path: '/replies',
          builder: (_, _) => const UserRepliesPage(uid: 42, username: '测试用户'),
        ),
        GoRoute(
          path: Routes.TOPIC_DETAIL,
          builder: (_, state) {
            navigatedUri = state.uri;
            return const Scaffold(body: Text('已进入帖子详情'));
          },
        ),
      ],
    );

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settleFrames(tester);

    // 回复正文与回复小标题均展示，图片在 noImg 模式下不加载网络 Image 而是显示 [图片]
    expect(find.textContaining('最新回复正文', findRichText: true), findsOneWidget);
    expect(find.textContaining('回复小标题', findRichText: true), findsOneWidget);
    expect(find.textContaining('[图片]', findRichText: true), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(
      find.textContaining('较早发布的回复内容', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('没有附带回复正文的主题', findRichText: true),
      findsOneWidget,
    );

    // 按回复时间倒序：最新回复(5002)排在较早回复(5001)前面
    final latestTop = tester
        .getTopLeft(find.textContaining('最新回复正文', findRichText: true))
        .dy;
    final earlierTop = tester
        .getTopLeft(find.textContaining('较早发布的回复内容', findRichText: true))
        .dy;
    expect(latestTop, lessThan(earlierTop));

    // 点击回复内容区：跳转到 /topic_detail 并携带 tid 与 pid
    await tester.tap(
      find.ancestor(
        of: find.textContaining('最新回复正文', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_preview')),
      ),
    );
    await tester.pumpAndSettle();
    expect(navigatedUri?.path, Routes.TOPIC_DETAIL);
    expect(navigatedUri?.queryParameters['tid'], '100');
    expect(navigatedUri?.queryParameters['pid'], '5002');
  });

  testWidgets('点击原帖标题直接进入主题首页（不带 pid），对齐网页端交互', (tester) async {
    Uri? navigatedUri;
    final repo = _FakeUserRepliesRepository(
      repliesData: _buildRepliesFixture(),
    );

    final router = GoRouter(
      initialLocation: '/replies',
      routes: [
        GoRoute(
          path: '/replies',
          builder: (_, _) => const UserRepliesPage(uid: 42, username: '测试用户'),
        ),
        GoRoute(
          path: Routes.TOPIC_DETAIL,
          builder: (_, state) {
            navigatedUri = state.uri;
            return const Scaffold(body: Text('已进入帖子首页'));
          },
        ),
      ],
    );

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settleFrames(tester);

    // 点击第一条回复上方的原帖标题区 -> 跳转主题首页（无 pid）
    await tester.tap(
      find.ancestor(
        of: find.textContaining('同一主题的第二条回复', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_topic_title')),
      ),
    );
    await tester.pumpAndSettle();

    expect(navigatedUri?.path, Routes.TOPIC_DETAIL);
    expect(navigatedUri?.queryParameters['tid'], '100');
    expect(navigatedUri?.queryParameters.containsKey('pid'), isFalse);
  });

  testWidgets('缺失 __P 的条目回退仅展示原帖标题，点击跳转不带 pid', (tester) async {
    Uri? navigatedUri;
    final repo = _FakeUserRepliesRepository(
      repliesData: const TopicListData(
        forum: ForumInfo(),
        rows: 1,
        currentRows: 1,
        topicRows: 35,
        rRows: 20,
        topicList: {
          '0': Topic(
            tid: 300,
            fid: -7,
            subject: '纯主题兜底条目',
            replies: 8,
            postDate: 1700000000,
          ),
        },
      ),
    );

    final router = GoRouter(
      initialLocation: '/replies',
      routes: [
        GoRoute(
          path: '/replies',
          builder: (_, _) => const UserRepliesPage(uid: 42, username: '测试用户'),
        ),
        GoRoute(
          path: Routes.TOPIC_DETAIL,
          builder: (_, state) {
            navigatedUri = state.uri;
            return const Scaffold(body: Text('已进入帖子详情'));
          },
        ),
      ],
    );

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settleFrames(tester);

    await tester.tap(find.byType(UserReplyListItemWidget));
    await tester.pumpAndSettle();

    expect(navigatedUri?.path, Routes.TOPIC_DETAIL);
    expect(navigatedUri?.queryParameters['tid'], '300');
    expect(navigatedUri?.queryParameters.containsKey('pid'), isFalse);
  });

  testWidgets('大屏双栏下同帖不同回复独立高亮并分别定位到对应页码', (tester) async {
    final repo = _FakeUserRepliesRepository(
      repliesData: _buildRepliesFixture(),
      locatedByPid: const {
        5002: (tid: 100, page: 4),
        5001: (tid: 100, page: 2),
      },
    );

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicRepositoryProvider.overrideWithValue(repo),
          topicSinglePageProvider.overrideWith2(
            (key) => _StaticTopicSinglePageNotifier(
              key,
              (k) => TopicSinglePageState(
                page: k.page,
                maxPage: 5,
                maxFloor: 100,
                topic: const Topic(tid: 100, subject: '测试原帖'),
                replyList: [
                  Reply.fromJson({
                    'tid': 100,
                    'pid': k.page == 4 ? 5002 : 5001,
                    'lou': k.page * 20,
                    'content': '详情第${k.page}页目标楼层',
                    'postdate': '12:00',
                  }),
                ],
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: UserRepliesPage(uid: 42, username: '测试用户'),
        ),
      ),
    );
    await settleFrames(tester);

    // 点击同帖第一条回复内容区(pid=5002) -> 定位到第 4 页
    await tester.tap(
      find.ancestor(
        of: find.textContaining('最新回复正文', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_preview')),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.locatedPids, [5002]);
    expect(
      find.textContaining('详情第4页目标楼层', findRichText: true),
      findsOneWidget,
    );

    // 切到同帖另一条回复内容区(pid=5001) -> 重新定位到第 2 页，仅高亮新选中项
    await tester.tap(
      find.ancestor(
        of: find.textContaining('较早发布的回复内容', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_preview')),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.locatedPids, [5002, 5001]);
    expect(
      find.textContaining('详情第2页目标楼层', findRichText: true),
      findsOneWidget,
    );

    final items = tester
        .widgetList<UserReplyListItemWidget>(
          find.byType(UserReplyListItemWidget),
        )
        .toList();
    expect(items.where((w) => w.selected), hasLength(1));
    expect(items.singleWhere((w) => w.selected).topic.reply?.pid, 5001);

    // 点击同帖原帖标题区 -> 切回主题首页（第 1 页），不触发 locateReplyPage
    await tester.tap(
      find.ancestor(
        of: find.textContaining('同一主题的第二条回复', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_topic_title')),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.locatedPids, [5002, 5001]);
    expect(
      find.textContaining('详情第1页目标楼层', findRichText: true),
      findsOneWidget,
    );

    // 推进高亮淡出计时器，避免遗留 pending timer
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('多行引用与长回复内容自然撑开完整展示，不进行最大高度裁剪', (tester) async {
    final longReplyContent = [
      '[quote][pid=5000,100,1]Reply[/pid] [b]Post by [uid=42]测试用户[/uid] (2026-12-13 20:07):[/b]',
      'Line1_Reg67',
      'Line2_Emoji',
      'Line3_End[/quote]',
      'QuoteReply_Line1',
      'QuoteReply_Line2',
      'Edited_Line3',
    ].join('<br/>');

    final repo = _FakeUserRepliesRepository(
      repliesData: TopicListData(
        forum: const ForumInfo(),
        rows: 1,
        currentRows: 1,
        topicRows: 35,
        rRows: 20,
        topicList: {
          '0': Topic(
            tid: 100,
            fid: -7,
            subject: '测试一下回帖',
            replies: 6,
            postDate: 1700000000,
            reply: TopicReply(
              100,
              5003,
              42,
              0,
              1700001000,
              '',
              longReplyContent,
            ),
          ),
        },
      ),
    );

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(
          home: UserRepliesPage(uid: 42, username: '测试用户'),
        ),
      ),
    );
    await settleFrames(tester);

    final itemFinder = find.byType(UserReplyListItemWidget);
    final lastLineFinder = find.textContaining(
      'Edited_Line3',
      findRichText: true,
    );
    expect(lastLineFinder, findsOneWidget);
    expect(
      find.descendant(of: itemFinder, matching: find.byType(OverflowBox)),
      findsNothing,
    );

    final itemRect = tester.getRect(itemFinder);
    final lastLineRect = tester.getRect(lastLineFinder);
    expect(lastLineRect.bottom, lessThanOrEqualTo(itemRect.bottom));
    expect(itemRect.height, greaterThan(148.0));
  });

  testWidgets('单条回复模式下单栏点击回复带 onlyPost=1，点标题仍进主题首页', (tester) async {
    Uri? navigatedUri;
    final repo = _FakeUserRepliesRepository(
      repliesData: _buildRepliesFixture(),
    );

    final router = GoRouter(
      initialLocation: '/replies',
      routes: [
        GoRoute(
          path: '/replies',
          builder: (_, _) => const UserRepliesPage(uid: 42, username: '测试用户'),
        ),
        GoRoute(
          path: Routes.TOPIC_DETAIL,
          builder: (_, state) {
            navigatedUri = state.uri;
            return const Scaffold(body: Text('目标详情页'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    container.read(interfaceSettingsProvider.notifier).state =
        const InterfaceSettingsState(replyOpenMode: ReplyOpenMode.singleReply);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settleFrames(tester);

    // 点回复区 -> 带 onlyPost=1
    await tester.tap(
      find.ancestor(
        of: find.textContaining('最新回复正文', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_preview')),
      ),
    );
    await tester.pumpAndSettle();
    expect(navigatedUri?.path, Routes.TOPIC_DETAIL);
    expect(navigatedUri?.queryParameters['tid'], '100');
    expect(navigatedUri?.queryParameters['pid'], '5002');
    expect(navigatedUri?.queryParameters['onlyPost'], '1');

    // 返回列表后点标题 -> 仍直接进主题首页，不带 pid 或 onlyPost
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.textContaining('同一主题的第二条回复', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_topic_title')),
      ),
    );
    await tester.pumpAndSettle();
    expect(navigatedUri?.path, Routes.TOPIC_DETAIL);
    expect(navigatedUri?.queryParameters['tid'], '100');
    expect(navigatedUri?.queryParameters.containsKey('pid'), isFalse);
    expect(navigatedUri?.queryParameters.containsKey('onlyPost'), isFalse);
  });

  testWidgets('单条回复模式下双栏先展示单条回复，点击进入主题原地定位完整原帖', (tester) async {
    final repo = _FakeUserRepliesRepository(
      repliesData: _buildRepliesFixture(),
      locatedByPid: const {5002: (tid: 100, page: 4)},
    );

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        topicRepositoryProvider.overrideWithValue(repo),
        topicSinglePageProvider.overrideWith2(
          (key) => _StaticTopicSinglePageNotifier(
            key,
            (k) => TopicSinglePageState(
              page: k.page,
              maxPage: 5,
              maxFloor: 100,
              topic: const Topic(tid: 100, subject: '测试原帖'),
              replyList: [
                Reply.fromJson({
                  'tid': 100,
                  'pid': 5002,
                  'lou': k.page * 20,
                  'content': '原帖第${k.page}页完整楼层',
                  'postdate': '12:00',
                }),
              ],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(interfaceSettingsProvider.notifier).state =
        const InterfaceSettingsState(replyOpenMode: ReplyOpenMode.singleReply);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: UserRepliesPage(uid: 42, username: '测试用户'),
        ),
      ),
    );
    await settleFrames(tester);

    // 点击回复内容区 -> 右侧以 onlyPost 模式展示单条回复，不触发 locateReplyPage
    await tester.tap(
      find.ancestor(
        of: find.textContaining('最新回复正文', findRichText: true),
        matching: find.byKey(const ValueKey('user_reply_preview')),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.singleReplyPids, [5002]);
    expect(repo.locatedPids, isEmpty);
    expect(
      find.textContaining('单条回复页内容#5002', findRichText: true),
      findsOneWidget,
    );

    // 点击右侧「进入主题」 -> 原地触发 locateReplyPage 并展示第 4 页完整楼层
    await tester.tap(find.byKey(const ValueKey('topic_only_post_enter_topic')));
    await tester.pumpAndSettle();
    expect(repo.locatedPids, [5002]);
    expect(
      find.textContaining('原帖第4页完整楼层', findRichText: true),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  });
}
