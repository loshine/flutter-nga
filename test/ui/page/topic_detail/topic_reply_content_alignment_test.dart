import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';

void main() {
  testWidgets('short floor content is left aligned', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                TopicReplyItemWidget(
                  reply: Reply(
                    content: '短正文',
                    tid: 1,
                    pid: 2,
                    authorId: 123,
                    postDate: '2026-11-17 12:00',
                    commentList: [],
                    attachmentList: [],
                  ),
                  user: User(uid: 123, username: '测试用户'),
                  medalList: const [],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final content = tester.getRect(find.byType(NgaHtmlContentWidget));
    expect(content.left, 0);
    expect(content.width, screenWidth);
    final text = tester.getRect(
      find.textContaining('短正文', findRichText: true).first,
    );
    expect(text.left, 16);
  });

  testWidgets('wide table scrolls edge-to-edge with inner horizontal padding', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                TopicReplyItemWidget(
                  reply: Reply(
                    content:
                        '正文开头\n'
                        '[align=center][b]表格标题[/b]\n'
                        '[table][tr th][td]大类[/td][td]子类代码与名称[/td][td]特征说明[/td][/tr]'
                        '[tr][td]BIO[/td][td]ST 建筑[/td][td]房屋、设施内部等可封锁出入口的结构[/td][/tr][/table][/align]\n'
                        '[quote]引用正文[table][tr][td]嵌套表格[/td][/tr][/table][/quote]\n'
                        '正文结尾',
                    tid: 1,
                    pid: 2,
                    authorId: 123,
                    postDate: '2026-11-17 12:00',
                    commentList: [],
                    attachmentList: [],
                  ),
                  user: User(uid: 123, username: '测试用户'),
                  medalList: const [],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final scrollViews = find
        .byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        )
        .evaluate()
        .toList();
    expect(scrollViews, hasLength(2));

    // 顶层表格：横向滚动视口铺满全宽，16dp 留白在滚动内容内部。
    final topTableScroll = scrollViews.first.widget as SingleChildScrollView;
    final topTableRect = tester.getRect(find.byWidget(topTableScroll));
    expect(topTableRect.left, 0);
    expect(topTableRect.right, 390);
    expect(topTableScroll.padding, const EdgeInsets.symmetric(horizontal: 16));

    // 嵌套在引用里的表格不突破引用容器。
    final nestedTableRect = tester.getRect(
      find.byWidget(scrollViews.last.widget),
    );
    expect(nestedTableRect.left, greaterThan(16));

    // 其余正文仍保持左右 16dp 边距。
    expect(
      tester
          .getRect(find.textContaining('正文开头', findRichText: true).first)
          .left,
      16,
    );
    expect(
      tester
          .getRect(find.textContaining('正文结尾', findRichText: true).first)
          .left,
      16,
    );
  });

  testWidgets('empty floor content skips mounting NgaHtmlContentWidget', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                TopicReplyItemWidget(
                  reply: Reply(
                    content: '',
                    tid: 1,
                    pid: 2,
                    authorId: 123,
                    postDate: '2026-11-17 12:00',
                    commentList: const [],
                    attachmentList: const [],
                  ),
                  user: User(uid: 123, username: '测试用户'),
                  medalList: const [],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(NgaHtmlContentWidget), findsNothing);
    expect(find.byType(SelectionArea), findsNothing);
  });
}
