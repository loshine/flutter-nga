import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/hot_replies_section.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_single_page.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';

void main() {
  testWidgets('shows original link when pid exists without floor number', (
    tester,
  ) async {
    final reply = Reply(
      content: '热点回复内容',
      tid: 1,
      pid: 123,
      commentList: [],
      attachmentList: [],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HotRepliesSection(
              replies: [reply],
              userList: [User(uid: 1, username: '热点用户')],
            ),
          ),
        ),
      ),
    );

    final originalLink = find.text('[原帖]');
    expect(originalLink, findsOneWidget);
    expect(
      find.ancestor(of: originalLink, matching: find.byType(GestureDetector)),
      findsOneWidget,
    );
    expect(find.byType(UsernameText), findsOneWidget);
  });

  testWidgets('带引用的长热点回复可展开和收起，折叠时正文不溢出', (tester) async {
    final reply = Reply(
      content: '[quote]被引用的原文[/quote]\n${'长回复正文' * 50}',
      tid: 1,
      pid: 123,
      commentList: [],
      attachmentList: [],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: HotRepliesSection(replies: [reply], userList: const []),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final section = find.byType(HotRepliesSection);
    final collapsedHeight = tester.getSize(section).height;

    await tester.tap(find.text('展开全部'));
    await tester.pumpAndSettle();
    expect(tester.getSize(section).height, greaterThan(collapsedHeight));

    await tester.ensureVisible(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(section).height, collapsedHeight);
    expect(find.text('展开全部'), findsOneWidget);
  });

  testWidgets('异步热评平滑出现时不重建 0 楼（保留已展开折叠块状态）', (tester) async {
    final hotCompleter = Completer<TopicDetailData>();
    final repo = _FakeHotReplyTopicRepository(
      mainDetail: TopicDetailData(
        userList: {'1': User(uid: 1, username: '楼主')},
        replyList: {
          '0': Reply(
            content: '主楼导语[collapse=隐藏段落]已展开内容[/collapse]',
            tid: 101,
            fid: 7,
            pid: 0,
            lou: 0,
            commentList: const [],
            attachmentList: const [],
          ),
        },
        groupList: const {},
        medalList: const {},
        reputationList: const {},
        rows: 1,
        currentRows: 1,
        replyPageRows: 20,
        topic: const Topic(tid: 101, fid: 7, subject: '热评测试帖'),
        hotReplies: const [501],
      ),
      hotFuture: hotCompleter.future,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicRepositoryProvider.overrideWithValue(repo),
          currentLoginUidProvider.overrideWith((_) async => null),
        ],
        child: const MaterialApp(
          home: Scaffold(body: TopicSinglePage(tid: 101, page: 1)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 0 楼已立即展示且热评尚未到达；展开 0 楼内的折叠块。
    expect(find.byType(HotRepliesSection), findsNothing);
    final listWidth = tester.getSize(find.byType(ListView)).width;
    final emptySlotSize = tester.getSize(
      find.byKey(const ValueKey('hot_replies_empty')),
    );
    expect(emptySlotSize.width, listWidth);
    expect(emptySlotSize.height, 0);

    await tester.tap(find.text('点击展开:隐藏段落'));
    await tester.pumpAndSettle();
    expect(find.text('点击收起:隐藏段落'), findsOneWidget);

    // 热评异步返回并平滑展开：动画中段宽度保持满宽（纯纵向展开），且 0 楼折叠块仍保持展开态。
    hotCompleter.complete(
      TopicDetailData(
        userList: {'2': User(uid: 2, username: '热评用户')},
        replyList: {
          '0': Reply(
            content: '一条热门回复',
            tid: 101,
            fid: 7,
            pid: 501,
            lou: 3,
            authorId: 2,
            commentList: const [],
            attachmentList: const [],
          ),
        },
        groupList: const {},
        medalList: const {},
        reputationList: const {},
        rows: 1,
        currentRows: 1,
        replyPageRows: 20,
        topic: const Topic(tid: 101, fid: 7, subject: '热评测试帖'),
        hotReplies: const [],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(AnimatedSize).last).width, listWidth);
    await tester.pumpAndSettle();

    expect(find.byType(HotRepliesSection), findsOneWidget);
    expect(find.text('热点回复'), findsOneWidget);
    expect(find.text('点击收起:隐藏段落'), findsOneWidget);
  });

  testWidgets('长热评展开状态在 ListView 回收再滚回后得以保留', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final bucket = PageStorageBucket();
    final longHotReply = Reply(
      content: '这是一段很长的热评正文' * 40,
      tid: 202,
      pid: 601,
      lou: 5,
      commentList: const [],
      attachmentList: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: PageStorage(
              bucket: bucket,
              child: SizedBox(
                width: 360,
                height: 400,
                child: ListView.builder(
                  controller: controller,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                  itemCount: 30,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return HotRepliesSection(
                        replies: [longHotReply],
                        userList: [User(uid: 1, username: '热评作者')],
                      );
                    }
                    return SizedBox(height: 200, child: Text('占位楼层 $index'));
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('展开全部'), findsOneWidget);
    await tester.tap(find.text('展开全部'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);

    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byType(HotRepliesSection), findsNothing);

    controller.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    expect(find.text('展开全部'), findsNothing);
  });
}

class _FakeHotReplyTopicRepository implements TopicRepository {
  _FakeHotReplyTopicRepository({
    required this.mainDetail,
    required this.hotFuture,
  });

  final TopicDetailData mainDetail;
  final Future<TopicDetailData> hotFuture;

  @override
  Future<TopicDetailData> getTopicDetail(
    int tid,
    int page,
    int? authorid,
  ) async => mainDetail;

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) => hotFuture;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
