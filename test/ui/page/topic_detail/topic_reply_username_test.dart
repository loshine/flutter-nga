import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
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

  testWidgets(
    'P2-2: macOS floor quick actions reveal on keyboard focus and header tap without ExcludeFocus',
    (tester) async {
      final user = User(uid: 123, username: '测试用户');
      final reply = Reply(
        content: 'macOS 楼层测试内容',
        tid: 100,
        pid: 200,
        lou: 1,
        authorId: 123,
        postDate: '2026-12-28 12:00',
        commentList: [],
        attachmentList: [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            interfaceSettingsProvider.overrideWith(
              _HeaderQuickActionsInterfaceSettingsNotifier.new,
            ),
          ],
          child: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: true,
                isMacDesktop: true,
              ).copyWith(platform: TargetPlatform.macOS),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: TopicReplyItemWidget(
                    reply: reply,
                    topicTid: 100,
                    user: user,
                    medalList: const [],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      double quickActionsOpacity() => tester
          .widget<AnimatedOpacity>(
            find.byKey(const ValueKey('mac_floor_quick_actions_opacity')),
          )
          .opacity;

      // 初始未悬停/未聚焦时隐藏，但仍允许键盘焦点遍历
      expect(quickActionsOpacity(), 0.0);

      // 1. 键盘焦点移入「引用」按钮时立即显露
      final quoteIconElement = tester.element(
        find.descendant(of: find.byTooltip('引用'), matching: find.byType(Icon)),
      );
      Focus.of(quoteIconElement).requestFocus();
      await tester.pumpAndSettle();
      expect(quickActionsOpacity(), 1.0);

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(quickActionsOpacity(), 0.0);

      // 2. 轻触楼层头部空白区域时短暂显露，超时后自动隐藏
      final usernameRect = tester.getRect(find.byType(UsernameText));
      await tester.tapAt(
        Offset(usernameRect.right + 40, usernameRect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(quickActionsOpacity(), 1.0);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(quickActionsOpacity(), 0.0);
    },
  );
}

class _HeaderQuickActionsInterfaceSettingsNotifier
    extends InterfaceSettingsNotifier {
  @override
  InterfaceSettingsState build() =>
      const InterfaceSettingsState(replyBottomActionsEnabled: false);
}
