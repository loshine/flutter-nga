import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_item.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/post_items_bar.dart';

void main() {
  Future<void> pumpBar(WidgetTester tester, List<PostItem> items) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: PostItemsBar(items))));

  testWidgets('shows at most five known items in order', (tester) async {
    await pumpBar(
      tester,
      PostItem.listFromJson({
        '20': 1,
        '17': 1,
        '13': 7,
        '10': 4,
        '14': 4,
        '15': 1,
        '27': 9,
      }),
    );
    final counts = tester.widgetList<Text>(find.byType(Text));
    expect(counts.map((text) => text.data), ['7×', '4×', '4×', '1×', '1×']);
    final urls = tester.widgetList<CachedNetworkImage>(
      find.byType(CachedNetworkImage),
    );
    expect(urls.map((image) => image.imageUrl.split('/').last), [
      '5_13.png',
      '5_14.png',
      '5_10.png',
      '5_20.png',
      '5_17.png',
    ]);
  });

  test('hidden items alone take no space', () {
    expect(PostItemsBar.hasVisible(const []), isFalse);
    expect(PostItemsBar.hasVisible(const [PostItem(27, 1)]), isFalse);
    expect(PostItemsBar.hasVisible(const [PostItem(14, 1)]), isTrue);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('floor lays out items on a narrow screen at ${scale}x', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Reply reply({List<Reply> comments = const []}) => Reply(
        content: '内容',
        tid: 1,
        pid: 2,
        lou: 1234,
        authorId: 1,
        commentList: comments,
        attachmentList: [],
        items: PostItem.listFromWebArg('13,7,14,4,10,4,20,1,17,1,15,1'),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: TopicReplyItemWidget(
                  reply: reply(comments: [reply()]),
                  user: User(uid: 1, username: '测试用户'),
                  usersByUid: {1: User(uid: 1, username: '测试用户')},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      // 楼层和贴条各显示一组，靠右对齐。
      expect(find.byType(PostItemsBar), findsNWidgets(2));
      expect(
        tester.getRect(find.byType(PostItemsBar).first).right,
        closeTo(320 - 16, 0.01),
      );
    });
  }
}
