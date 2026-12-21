import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/nga_audio_card.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

void main() {
  testWidgets(
    'expanded reply attachments render images, inline audio cards, and file cards',
    (tester) async {
      final reply = Reply(
        pid: 1001,
        tid: 47983700,
        fid: 275,
        lou: 1,
        content: '[attach]./mon_202612/18/archive_hash.zip[/attach][flash=audio]./mon_202612/18/audio_hash.mp3[/flash]',
        commentList: const [],
        attachmentList: const [
          Attachment(
            attachUrl: 'mon_202612/18/pic.jpg',
            type: 'img',
            ext: 'jpg',
            size: 120,
          ),
          Attachment(
            attachUrl: 'mon_202612/18/audio_hash.mp3',
            type: 'audio',
            ext: 'mp3',
            urlUtf8OrgName: '%E6%B5%8B%E8%AF%95%E9%9F%B3%E9%A2%91%2emp3',
            size: 241,
          ),
          Attachment(
            attachUrl: 'mon_202612/18/archive_hash.zip',
            type: 'file',
            ext: 'zip',
            urlUtf8OrgName: '%E6%97%A5%E5%BF%97%E5%8C%85%2ezip',
            size: 256,
            dscp: '排查用',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeBuilder.buildLightTheme(Colors.brown),
            home: Scaffold(
              body: SingleChildScrollView(
                child: TopicReplyItemWidget(
                  reply: reply,
                  user: User(uid: 42, username: '测试用户'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('展开附件'), findsOneWidget);
      // 正文中的 [flash=audio] 渲染内联播放器且显示服务端文件名，[attach] 显示服务端文件名。
      expect(find.byType(NgaAudioCard), findsOneWidget);
      expect(find.text('audio_hash.mp3'), findsOneWidget);
      expect(
        find.textContaining('[archive_hash.zip]', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(find.text('展开附件'));
      await tester.pump();

      expect(find.text('收起附件'), findsOneWidget);
      expect(find.byType(CachedNetworkImage), findsOneWidget);
      // 展开附件中的音频走普通附件紧凑样式，不增加额外的 NgaAudioCard，且展示服务端文件名。
      expect(find.byType(NgaAudioCard), findsOneWidget);
      expect(find.text('audio_hash.mp3'), findsNWidgets(2));
      expect(find.text('(241 KB)'), findsOneWidget);
      expect(find.text('archive_hash.zip'), findsOneWidget);
      expect(find.text('(256 KB) 排查用'), findsOneWidget);

      // 音频播放器卡片 + 2 个展开附件卡片共有 3 个「更多操作」菜单按钮
      expect(find.byTooltip('更多操作'), findsNWidgets(3));
      await tester.tap(find.byTooltip('更多操作').last);
      await tester.pumpAndSettle();
      expect(find.text('下载'), findsOneWidget);
      expect(find.text('使用外部浏览器打开'), findsOneWidget);
    },
  );

  testWidgets(
    'preserves expanded attachments and revealed blocked floor state across ListView recycling',
    (tester) async {
      final replyWithAttachment = Reply(
        pid: 2001,
        tid: 47983700,
        fid: 275,
        lou: 1,
        content: '带附件的楼层正文',
        commentList: const [],
        attachmentList: const [
          Attachment(
            attachUrl: 'mon_202612/18/pic.jpg',
            type: 'img',
            ext: 'jpg',
            size: 120,
          ),
        ],
      );
      final blockedReply = Reply(
        pid: 2002,
        tid: 47983700,
        fid: 275,
        lou: 2,
        content: '被屏蔽楼层的真实正文',
        commentList: const [],
        attachmentList: const [],
      );

      final controller = await pumpRecyclableTestList(
        tester,
        height: 500,
        theme: ThemeBuilder.buildLightTheme(Colors.brown),
        wrapApp: (child) => ProviderScope(
          overrides: [currentLoginUidProvider.overrideWith((_) async => null)],
          child: child,
        ),
        leadingItems: [
          (_) => TopicReplyItemWidget(
            reply: replyWithAttachment,
            user: User(uid: 42, username: '附件作者'),
          ),
          (_) => TopicReplyItemWidget(
            reply: blockedReply,
            user: User(uid: 43, username: '被屏蔽作者'),
            blockMode: BlockMode.COLLAPSE,
          ),
        ],
      );

      // 展开 1 楼附件并点开 2 楼屏蔽折叠
      await tester.tap(find.text('展开附件'));
      await tester.pumpAndSettle();
      expect(find.text('收起附件'), findsOneWidget);

      await tester.tap(find.text('折叠的屏蔽内容，点击展开'));
      await tester.pumpAndSettle();
      expect(find.text('折叠的屏蔽内容，点击展开'), findsNothing);
      expect(
        find.textContaining('被屏蔽楼层的真实正文', findRichText: true),
        findsOneWidget,
      );

      // 滚到底部回收前两楼，再滚回顶部
      await recycleTestListToBottomAndBack(
        tester,
        controller,
        whileRecycled: () =>
            expect(find.byType(TopicReplyItemWidget), findsNothing),
      );

      expect(find.text('收起附件'), findsOneWidget);
      expect(find.text('折叠的屏蔽内容，点击展开'), findsNothing);
      expect(
        find.textContaining('被屏蔽楼层的真实正文', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'toggling attachments and macOS mouse hover do not rebuild NgaHtmlContentWidget',
    (tester) async {
      final reply = Reply(
        pid: 3001,
        tid: 47983700,
        fid: 275,
        lou: 1,
        content: '[table][tr][td]大表格单元格[/td][/tr][/table]',
        commentList: const [],
        attachmentList: const [
          Attachment(
            attachUrl: 'mon_202612/18/doc.zip',
            type: 'file',
            ext: 'zip',
            size: 128,
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              const InterfaceSettingsState(replyBottomActionsEnabled: false),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.buildLightTheme(Colors.brown),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: TopicReplyItemWidget(
                    reply: reply,
                    user: User(uid: 42, username: '测试用户'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var htmlContentRebuilds = 0;
      final previousHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is NgaHtmlContentWidget) {
          htmlContentRebuilds++;
        }
        previousHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previousHook);

      // 1) 展开和收起附件只局部重建附件区，正文 NgaHtmlContentWidget 不应重建
      await tester.tap(find.text('展开附件'));
      await tester.pumpAndSettle();
      expect(find.text('收起附件'), findsOneWidget);
      expect(htmlContentRebuilds, 0);

      await tester.tap(find.text('收起附件'));
      await tester.pumpAndSettle();
      expect(find.text('展开附件'), findsOneWidget);
      expect(htmlContentRebuilds, 0);

      // 2) macOS 鼠标移入 / 移出楼层只更新悬停按钮，正文 NgaHtmlContentWidget 不应重建
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byType(TopicReplyItemWidget)));
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(1000, 1000));
      await tester.pumpAndSettle();

      expect(htmlContentRebuilds, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
