import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_comment_item_widget.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets(
    'reply and comment headers use M3E w700 on Material and w600 on Apple',
    (tester) async {
      final user = User(uid: 123, username: '测试用户');
      final reply = Reply(
        content: '回复内容',
        tid: 1,
        pid: 2,
        authorId: 123,
        postDate: '2026-07-26 12:00',
        commentList: [],
        attachmentList: [],
      );

      for (final (style, expectedWeight) in [
        (AppDesignStyle.material, FontWeight.w700),
        (AppDesignStyle.apple, FontWeight.w600),
      ]) {
        final theme = ThemeBuilder.applyDesignStyle(
          ThemeBuilder.buildLightTheme(Colors.brown),
          isAppleStyle: style == AppDesignStyle.apple,
        );

        await tester.pumpWidget(
          ProviderScope(
            child: AppDesignStyleScope(
              style: style,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: Column(
                      children: [
                        TopicReplyItemWidget(
                          reply: reply,
                          user: user,
                          medalList: const [],
                        ),
                        TopicReplyCommentItemWidget(reply, user),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final usernames = tester
            .widgetList<UsernameText>(find.byType(UsernameText))
            .toList();
        expect(usernames, hasLength(2));
        for (final username in usernames) {
          expect(
            username.style?.fontWeight,
            expectedWeight,
            reason: '$style username fontWeight',
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );
}
