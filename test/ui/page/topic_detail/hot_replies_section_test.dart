import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/ui/page/topic_detail/hot_replies_section.dart';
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
}
