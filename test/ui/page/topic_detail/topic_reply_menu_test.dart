import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/time_display.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  _FakeBlocklistNotifier(this.initialUsers);

  final List<String> initialUsers;
  final added = <String>[];
  int loadCalls = 0;

  @override
  BlocklistSettingsState build() =>
      BlocklistSettingsState(blockUserList: initialUsers);

  @override
  Future<void> load() async => loadCalls++;

  @override
  Future<String> addUser(String user) async {
    added.add(user);
    state = state.copyWith(blockUserList: [...state.blockUserList, user]);
    return '操作成功';
  }
}

class _Harness {
  _Harness(this.tester, {List<String> blockedUsers = const ['已屏蔽']})
    : notifier = _FakeBlocklistNotifier(blockedUsers);

  final WidgetTester tester;
  final _FakeBlocklistNotifier notifier;
  String? clipboard;
  Uri? lastRoute;
  Object? lastExtra;

  Future<void> pump({
    String content = '正文',
    String? subject,
    User? user,
    int? tid = 1,
    int? fid = 7,
    int? pid = 2,
    int? topicTid,
    int? topicFid,
    int? filterAuthorId,
    int lou = 3,
    int? currentLoginUid,
    Reply? commentSource,
    bool replyBottomActionsEnabled = true,
    TimeDisplayConfig timeDisplayConfig = TimeDisplayConfig.defaults,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    Widget capture(BuildContext context, GoRouterState state) {
      lastRoute = state.uri;
      lastExtra = state.extra;
      return const Scaffold(body: Text('目标页'));
    }

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: SingleChildScrollView(
              child: TopicReplyItemWidget(
                reply: Reply(
                  content: content,
                  subject: subject,
                  tid: tid,
                  fid: fid,
                  pid: pid,
                  lou: lou,
                  authorId: user?.uid ?? 123,
                  postDate: '2026-07-26 12:00',
                  commentList: [],
                  attachmentList: [],
                ),
                topicTid: topicTid,
                topicFid: topicFid,
                filterAuthorId: filterAuthorId,
                user: user ?? User(uid: 123, username: '测试用户'),
                commentSource: commentSource,
                medalList: const [],
              ),
            ),
          ),
        ),
        for (final path in [
          Routes.TOPIC_DETAIL,
          Routes.PHOTO_PREVIEW,
          Routes.USER,
          Routes.TOPIC_PUBLISH,
        ])
          GoRoute(path: path, builder: capture),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          blocklistSettingsProvider.overrideWith(() => notifier),
          currentLoginUidProvider.overrideWith((_) async => currentLoginUid),
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              InterfaceSettingsState(
                replyBottomActionsEnabled: replyBottomActionsEnabled,
                timeDisplayConfig: timeDisplayConfig,
              ),
            ),
          ),
        ],
        child: ToastificationWrapper(
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> selectMenu(String label) async {
    await tester.tap(find.byTooltip('楼层操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> cleanUp() => cleanUpToasts(tester);
}

void main() {
  setUp(NgaContentParser.clearCache);

  testWidgets('menu button has a 48dp touch target', (tester) async {
    final h = _Harness(tester);
    await h.pump();
    final size = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.more_horiz),
        matching: find.byType(IconButton),
      ),
    );
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await h.cleanUp();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('copy content puts plain text on the clipboard', (tester) async {
    final h = _Harness(tester);
    await h.pump(content: '[b]第一行[/b]<br/>[color=red]第二行[/color]');
    await h.selectMenu('复制内容');
    expect(h.clipboard, '第一行\n第二行');
    await h.cleanUp();
  });

  testWidgets('copy link uses the floor pid url', (tester) async {
    final h = _Harness(tester);
    await h.pump(pid: 456);
    await h.selectMenu('复制楼层链接');
    expect(h.clipboard, endsWith('/read.php?pid=456'));
    expect(h.clipboard, startsWith('https://'));
    await h.cleanUp();
  });

  testWidgets('view user opens the user page by uid', (tester) async {
    final h = _Harness(tester);
    await h.pump();
    await h.selectMenu('查看用户');
    expect(h.lastRoute?.path, Routes.USER);
    expect(h.lastRoute?.queryParameters['uid'], '123');
    await h.cleanUp();
  });

  testWidgets('blocking a user asks for confirmation first', (tester) async {
    final h = _Harness(tester);
    await h.pump();

    await h.selectMenu('屏蔽该用户');
    expect(find.textContaining('确定屏蔽「测试用户」'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(h.notifier.added, isEmpty);

    await h.selectMenu('屏蔽该用户');
    await tester.tap(find.widgetWithText(FilledButton, '屏蔽'));
    await tester.pumpAndSettle();
    expect(h.notifier.loadCalls, 1);
    expect(h.notifier.added, ['测试用户']);
    await h.cleanUp();
  });

  for (final entry in ['测试用户', '123', '123/测试用户']) {
    testWidgets('名单里已有「$entry」时不重复屏蔽', (tester) async {
      final h = _Harness(tester, blockedUsers: [entry]);
      await h.pump();

      await h.selectMenu('屏蔽该用户');
      await tester.tap(find.widgetWithText(FilledButton, '屏蔽'));
      await tester.pumpAndSettle();
      expect(h.notifier.loadCalls, 1);
      expect(h.notifier.added, isEmpty);
      await h.cleanUp();
    });
  }

  testWidgets('anonymous users have no view / block actions', (tester) async {
    final h = _Harness(tester);
    await h.pump(user: User(uid: -1, username: '#anony_0123456789abcdef'));
    await tester.tap(find.byTooltip('楼层操作'));
    await tester.pumpAndSettle();
    expect(find.text('复制内容'), findsOneWidget);
    expect(find.text('编辑'), findsNothing);
    expect(find.text('查看用户'), findsNothing);
    expect(find.text('屏蔽该用户'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await h.cleanUp();
  });

  group('quote / reply / edit menu actions', () {
    testWidgets(
      'quote navigates with action=quote and pid without raw <br/> extra',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(content: '第一行<br/>第二行', pid: 456);
        await h.selectMenu('引用');

        expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
        expect(h.lastRoute?.queryParameters, {
          'action': 'quote',
          'tid': '1',
          'fid': '7',
          'pid': '456',
        });
        expect(h.lastExtra, isNull);
        await h.cleanUp();
      },
    );

    testWidgets('reply on main floor omits pid', (tester) async {
      final h = _Harness(tester);
      await h.pump(pid: 0, lou: 0);
      await h.selectMenu('回复');

      expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
      expect(h.lastRoute?.queryParameters, {
        'action': 'reply',
        'tid': '1',
        'fid': '7',
      });
      await h.cleanUp();
    });

    testWidgets(
      'shows edit only for own non-comment floor and routes to modify',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(pid: 456, currentLoginUid: 123);

        await h.selectMenu('编辑');
        expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
        expect(h.lastRoute?.queryParameters, {
          'action': 'modify',
          'tid': '1',
          'fid': '7',
          'pid': '456',
        });
        await h.cleanUp();
      },
    );

    testWidgets('shows edit for own main floor (pid=0) and omits pid', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(pid: 0, lou: 0, currentLoginUid: 123);
      await h.selectMenu('编辑');

      expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
      expect(h.lastRoute?.queryParameters, {
        'action': 'modify',
        'tid': '1',
        'fid': '7',
      });
      await h.cleanUp();
    });

    testWidgets(
      'hides edit for other users, guests, and comment placeholders',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(currentLoginUid: 999);
        await tester.tap(find.byTooltip('楼层操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();

        await h.pump(
          currentLoginUid: 123,
          commentSource: Reply(
            content: '评论内容',
            tid: 1,
            fid: 7,
            pid: 2,
            authorId: 123,
            commentList: [],
            attachmentList: [],
          ),
        );
        await tester.tap(find.byTooltip('楼层操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await h.cleanUp();
      },
    );

    testWidgets(
      'hides edit and quote on non-main floor without valid pid to avoid editing main floor',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(pid: null, lou: 3, currentLoginUid: 123);
        await tester.tap(find.byTooltip('楼层操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        expect(find.text('引用'), findsNothing);
        expect(find.text('回复'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await h.cleanUp();
      },
    );

    testWidgets(
      'hides edit on unresolved comment placeholder even when commentSource is null',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(
          content: '',
          subject: '对主题发表了一条评论',
          pid: 456,
          lou: 3,
          currentLoginUid: 123,
          commentSource: null,
        );
        await tester.tap(find.byTooltip('楼层操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await h.cleanUp();
      },
    );

    testWidgets(
      'hides edit and quote on author-filtered floor with lou=0 and missing pid',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(
          pid: null,
          lou: 0,
          filterAuthorId: 123,
          currentLoginUid: 123,
        );
        await tester.tap(find.byTooltip('楼层操作'));
        await tester.pumpAndSettle();
        expect(find.text('编辑'), findsNothing);
        expect(find.text('引用'), findsNothing);
        expect(find.text('回复'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        await h.cleanUp();
      },
    );

    testWidgets('falls back to topicTid and topicFid when reply omits them', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(
        tid: null,
        fid: null,
        topicTid: 88,
        topicFid: -7,
        pid: 456,
        lou: 3,
        currentLoginUid: 123,
      );
      await h.selectMenu('编辑');

      expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
      expect(h.lastRoute?.queryParameters, {
        'action': 'modify',
        'tid': '88',
        'fid': '-7',
        'pid': '456',
      });
      await h.cleanUp();
    });
  });

  group('selectable content keeps tap gestures', () {
    testWidgets(
      'long press shows the selection toolbar with 引用回复 and opens publish page',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(
          content: '一段可以选择复制的正文内容',
          tid: 88,
          fid: -7,
          pid: 456,
          lou: 3,
        );
        expect(find.byType(SelectionArea), findsOneWidget);

        await tester.longPress(
          find.textContaining('一段可以选择', findRichText: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('引用回复'), findsOneWidget);

        await tester.tap(find.text('引用回复'));
        await tester.pumpAndSettle();

        expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
        expect(h.lastRoute?.queryParameters, {
          'action': 'quote',
          'tid': '88',
          'fid': '-7',
          'pid': '456',
        });
        final extra = h.lastExtra as String?;
        expect(extra, isNotNull);
        expect(
          extra,
          startsWith(
            '[quote][pid=456,88,1]Reply[/pid] [b]Post by [uid=123]测试用户[/uid] (2026-07-26 12:00):[/b]\n\n',
          ),
        );
        expect(extra, endsWith('[/quote]\n'));
        await h.cleanUp();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'floor title is selected and copied separately from the content',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(
          subject: '标题 &amp; 可以复制',
          content: '这里是正文内容',
          tid: 88,
          pid: 456,
        );

        await tester.longPress(find.text('标题 & 可以复制'));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('引用回复'), findsNothing);

        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(h.clipboard, '标题 & 可以复制');
        await h.cleanUp();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('links still navigate', (tester) async {
      final h = _Harness(tester);
      await h.pump(
        content: '[url=https://bbs.nga.cn/read.php?tid=999]站内帖子[/url]',
      );
      // RichText 撑满整行，点中心会落在文字右侧的空白处，改点文字起始位置。
      final link = find.textContaining('站内帖子', findRichText: true);
      await tester.tapAt(tester.getTopLeft(link) + const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(h.lastRoute?.path, Routes.TOPIC_DETAIL);
      expect(h.lastRoute?.queryParameters['tid'], '999');
      await h.cleanUp();
    });

    testWidgets('images still open the preview', (tester) async {
      final h = _Harness(tester);
      await h.pump(content: '[img]https://img.nga.cn/attachments/a.jpg[/img]');
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.hint == '查看大图',
        ),
      );
      await tester.pumpAndSettle();
      expect(h.lastRoute?.path, Routes.PHOTO_PREVIEW);
      await h.cleanUp();
    });

    testWidgets('collapse blocks still toggle', (tester) async {
      final h = _Harness(tester);
      await h.pump(content: '[collapse=剧透]隐藏内容[/collapse]');
      await tester.tap(find.text('剧透'));
      await tester.pumpAndSettle();
      expect(find.textContaining('隐藏内容', findRichText: true), findsOneWidget);
      await h.cleanUp();
    });
  });

  group('floor bottom actions and classic layout toggle', () {
    testWidgets(
      'default layout puts postDate in header and consolidates reply/more in bottom bar',
      (tester) async {
        final h = _Harness(tester);
        await h.pump(tid: 88, fid: -7, pid: 456, lou: 3);

        final expectedDate = formatReplyPostDate(
          fallbackText: '2026-07-26 12:00',
        );
        final nameY = tester.getCenter(find.byType(UsernameText)).dy;
        final dateY = tester.getCenter(find.text(expectedDate)).dy;
        final likeY = tester.getCenter(find.byTooltip('点赞')).dy;
        final moreY = tester.getCenter(find.byTooltip('楼层操作')).dy;
        expect((dateY - nameY).abs(), lessThan(6));
        expect(likeY, greaterThan(dateY));
        expect((moreY - likeY).abs(), lessThan(6));

        // 顶部不再重复显示菜单按钮，全楼仅底栏一个「楼层操作」。
        expect(find.byTooltip('楼层操作'), findsOneWidget);
        expect(find.byIcon(Icons.more_vert), findsNothing);
        expect(find.byIcon(Icons.more_horiz), findsOneWidget);
        expect(find.byTooltip('回复此楼'), findsOneWidget);

        await tester.tap(find.byTooltip('回复此楼'));
        await tester.pumpAndSettle();
        expect(h.lastRoute?.path, Routes.TOPIC_PUBLISH);
        expect(h.lastRoute?.queryParameters, {
          'action': 'reply',
          'tid': '88',
          'fid': '-7',
          'pid': '456',
        });
        await h.cleanUp();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('classic layout restores top menu button and bottom postDate', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(replyBottomActionsEnabled: false);

      final expectedDate = formatReplyPostDate(
        fallbackText: '2026-07-26 12:00',
      );
      final nameY = tester.getCenter(find.byType(UsernameText)).dy;
      final likeY = tester.getCenter(find.byTooltip('点赞')).dy;
      final dateY = tester.getCenter(find.text(expectedDate)).dy;
      final moreY = tester.getCenter(find.byTooltip('楼层操作')).dy;
      expect((dateY - likeY).abs(), lessThan(6));
      expect((moreY - nameY).abs(), lessThan(8));
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
      expect(find.byIcon(Icons.more_horiz), findsNothing);
      expect(find.byTooltip('回复此楼'), findsNothing);
      await h.cleanUp();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('reply postDate respects timeDisplayConfig settings', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(
        timeDisplayConfig: const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeSlash,
          showCurrentYear: true,
        ),
      );
      expect(find.text('2026/07/26 12:00'), findsOneWidget);
      await h.cleanUp();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    test(
      'buildPartialQuoteUbb formats reply, main floor, and anonymous author',
      () {
        final replyQuote = buildPartialQuoteUbb(
          selectedText: '  选中片段  ',
          tid: 100,
          pid: 200,
          isMainFloor: false,
          uid: 300,
          username: '导游',
          postDate: '2026-12-13 21:45',
        );
        expect(
          replyQuote,
          '[quote][pid=200,100,1]Reply[/pid] [b]Post by [uid=300]导游[/uid] (2026-12-13 21:45):[/b]\n\n选中片段[/quote]\n',
        );
        expect(NgaContentParser.parse(replyQuote), contains('<nga_quote'));

        final mainQuote = buildPartialQuoteUbb(
          selectedText: '主楼节选',
          tid: 100,
          pid: 0,
          isMainFloor: true,
          uid: 300,
          username: '楼主',
          postDate: '2026-12-13 21:45',
        );
        expect(
          mainQuote,
          '[quote][tid=100]Topic[/tid] [b]Post by [uid=300]楼主[/uid] (2026-12-13 21:45):[/b]\n\n主楼节选[/quote]\n',
        );

        final anonyQuote = buildPartialQuoteUbb(
          selectedText: '匿名片段',
          tid: 100,
          pid: 201,
          isMainFloor: false,
          uid: -1,
          username: '#anony_0123456789abcdef0123456789abcdef',
          postDate: '2026-12-13 21:45',
        );
        expect(anonyQuote, isNot(contains('[uid=')));
        expect(anonyQuote, isNot(contains('#anony_')));
      },
    );
  });
}
