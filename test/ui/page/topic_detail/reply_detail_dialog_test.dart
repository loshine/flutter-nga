import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets('renders quoted reply content in a dialog', (tester) async {
    const content =
        '[quote][pid=123,456,1]Reply[/pid] [b]Post by [uid=789]测试用户[/uid] '
        '(2026-07-20 12:00):[/b]\n\n被引用的原文[/quote]\n回复正文';
    final reply = Reply(
      content: content,
      tid: 456,
      pid: 124,
      postDate: '2026-07-20 12:01',
      commentList: [],
      attachmentList: [],
    );
    final state = TopicReplyState(
      replyList: [reply],
      userList: [User(uid: 1, username: '回复用户')],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicReplyProvider(124)
              .overrideWith(() => _FakeTopicReplyNotifier(124, state)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ReplyDetailDialog(pid: 124)),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('被引用的原文', findRichText: true), findsOneWidget);
    expect(find.textContaining('回复正文', findRichText: true), findsOneWidget);
    expect(find.byType(UsernameText), findsOneWidget);
  });

  testWidgets('short reply content is left aligned', (tester) async {
    final reply = Reply(
      content: '短正文',
      tid: 456,
      pid: 125,
      postDate: '2026-11-17 12:00',
      commentList: [],
      attachmentList: [],
    );
    final state = TopicReplyState(
      replyList: [reply],
      userList: [User(uid: 1, username: '回复用户')],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicReplyProvider(125)
              .overrideWith(() => _FakeTopicReplyNotifier(125, state)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ReplyDetailDialog(pid: 125)),
        ),
      ),
    );
    await tester.pump();

    final contentFinder = find.byType(NgaHtmlContentWidget);
    final column = tester.getRect(
      find.ancestor(of: contentFinder, matching: find.byType(Column)).first,
    );
    final content = tester.getRect(contentFinder);
    expect(content.left, column.left);
    expect(content.right, column.right);
    final text = tester.getRect(
      find.textContaining('短正文', findRichText: true).first,
    );
    expect(text.left, column.left + 16);
  });

  testWidgets(
    'wide table in reply dialog scrolls edge-to-edge with inner padding',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final reply = Reply(
        content: '回复开头\n[table][tr][td]列一[/td][td]列二[/td][td]很长很长的一段表格说明内容用来触发横向滚动[/td][/tr][/table]',
        tid: 456,
        pid: 129,
        postDate: '2026-12-19 22:00',
        commentList: [],
        attachmentList: [],
      );
      final state = TopicReplyState(
        replyList: [reply],
        userList: [User(uid: 1, username: '回复用户')],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            topicReplyProvider(129)
                .overrideWith(() => _FakeTopicReplyNotifier(129, state)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: ReplyDetailDialog(pid: 129)),
          ),
        ),
      );
      await tester.pump();

      final contentFinder = find.byType(NgaHtmlContentWidget);
      final column = tester.getRect(
        find.ancestor(of: contentFinder, matching: find.byType(Column)).first,
      );
      final tableScrollFinder = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      final tableScroll = tester.widget<SingleChildScrollView>(
        tableScrollFinder,
      );
      final tableRect = tester.getRect(tableScrollFinder);
      expect(tableRect.left, column.left);
      expect(tableRect.right, column.right);
      expect(tableScroll.padding, const EdgeInsets.symmetric(horizontal: 16));
      expect(
        tester
            .getRect(find.textContaining('回复开头', findRichText: true).first)
            .left,
        column.left + 16,
      );
    },
  );

  testWidgets('shows retry view when loading reply fails', (tester) async {
    const errorState = TopicReplyState(hasLoaded: true, error: 'network error');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicReplyProvider(126)
              .overrideWith(() => _FakeTopicReplyNotifier(126, errorState)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ReplyDetailDialog(pid: 126)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('加载回复失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('主题链接后面的 T 按钮弹窗显示主楼', (tester) async {
    final state = TopicReplyState(
      replyList: [
        Reply(
          content: '主楼正文',
          subject: '主题标题',
          tid: 456,
          pid: 0,
          postDate: '2026-12-25 09:00',
          commentList: [],
          attachmentList: [],
        ),
      ],
      userList: [User(uid: 1, username: '楼主')],
      hasLoaded: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicMainPostProvider(456)
              .overrideWith(() => _FakeTopicReplyNotifier(null, state)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: NgaHtmlContentWidget(
              content: '[headline][tid=456]头条[/tid][/headline]',
            ),
          ),
        ),
      ),
    );
    final link = tester.getRect(
      find.textContaining('头条', findRichText: true).first,
    );
    final button = tester.getRect(find.text('T'));
    expect(button.top, greaterThanOrEqualTo(link.top));
    expect(button.bottom, lessThanOrEqualTo(link.bottom));

    await tester.tap(find.text('T'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('主题标题'), findsOneWidget);
    expect(find.textContaining('主楼正文', findRichText: true), findsOneWidget);
    expect(find.text('进入主题'), findsOneWidget);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('主题标题'), findsNothing);
  });

  testWidgets('matches reply author by authorId instead of userList[0]', (
    tester,
  ) async {
    final reply = Reply(
      content: '楼层正文',
      tid: 456,
      pid: 127,
      authorId: 2,
      postDate: '2026-11-26 00:00',
      commentList: [],
      attachmentList: [],
    );
    final state = TopicReplyState(
      replyList: [reply],
      userList: [
        User(uid: 1, username: '路人甲'),
        User(uid: 2, username: '真实作者'),
      ],
      hasLoaded: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topicReplyProvider(127)
              .overrideWith(() => _FakeTopicReplyNotifier(127, state)),
        ],
        child: const MaterialApp(
          home: Scaffold(body: ReplyDetailDialog(pid: 127)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('真实作者'), findsOneWidget);
    expect(find.text('路人甲'), findsNothing);
  });

  testWidgets(
    'Material narrow 320dp dialog keeps 48dp reaction targets without date row overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final reply = Reply(
        content: '窄屏弹窗正文',
        tid: 456,
        pid: 128,
        authorId: 1,
        score: 13,
        postDate: '2021-07-20 12:00',
        commentList: [],
        attachmentList: [],
      );
      final state = TopicReplyState(
        replyList: [reply],
        userList: [User(uid: 1, username: '回复用户')],
        hasLoaded: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            topicReplyProvider(128)
                .overrideWith(() => _FakeTopicReplyNotifier(128, state)),
          ],
          child: AppDesignStyleScope(
            style: AppDesignStyle.material,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: false,
              ),
              home: const Scaffold(body: ReplyDetailDialog(pid: 128)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('13'), findsOneWidget);
      expect(find.text('2021-07-20 12:00'), findsOneWidget);
      expect(tester.getSize(find.byTooltip('赞')), const Size(48, 48));
      expect(tester.getSize(find.byTooltip('踩')), const Size(48, 48));
    },
  );

  testWidgets(
    'Apple ReplyDetailDialog uses high-opacity native sheet surface without LiquidGlassSurface',
    (tester) async {
      final reply = Reply(
        content: 'Apple 风格高对比长文正文',
        tid: 456,
        pid: 130,
        authorId: 1,
        postDate: '2026-12-28 10:00',
        commentList: [],
        attachmentList: [],
      );
      final state = TopicReplyState(
        replyList: [reply],
        userList: [User(uid: 1, username: '回复用户')],
        hasLoaded: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            topicReplyProvider(130)
                .overrideWith(() => _FakeTopicReplyNotifier(130, state)),
          ],
          child: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: true,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: true,
              ),
              home: const Scaffold(body: ReplyDetailDialog(pid: 130)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LiquidGlassSurface), findsNothing);
      final surfaceBox = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('apple_reply_detail_sheet_surface')),
      );
      final decoration = surfaceBox.decoration as BoxDecoration;
      expect(decoration.color?.a, 1.0);
      expect((decoration.border! as Border).top.width, 0.5);
    },
  );
}

class _FakeTopicReplyNotifier extends TopicReplyNotifier {
  _FakeTopicReplyNotifier(super.pid, this.initialState);

  final TopicReplyState initialState;

  @override
  TopicReplyState build() => initialState;

  @override
  Future<TopicReplyState> load() async => state;
}
