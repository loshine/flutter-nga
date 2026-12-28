import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActionSheet;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/notification/notification_item_widget.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    NgaNotification notification, {
    ValueChanged<NoHintTarget>? onNoHint,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationItemWidget(
            notification: notification,
            onNoHint: onNoHint,
          ),
        ),
      ),
    );
  }

  testWidgets('显示来源用户、动作与主题标题', (tester) async {
    await pump(
      tester,
      const NgaNotification(
        type: NgaNotification.TYPE_REPLY_TOPIC,
        fromUid: 1,
        fromUsername: 'alice',
        text: '测试主题',
        aboutId: 100,
        aboutId2: 7,
      ),
    );

    expect(find.textContaining('alice'), findsOneWidget);
    expect(find.textContaining('回复了你的主题'), findsOneWidget);
    expect(find.text('测试主题'), findsOneWidget);
  });

  testWidgets('长按可以不再提示此主题', (tester) async {
    NoHintTarget? received;
    await pump(
      tester,
      const NgaNotification(
        type: NgaNotification.TYPE_REPLY_TOPIC,
        fromUid: 1,
        fromUsername: 'alice',
        text: '测试主题',
        aboutId: 100,
      ),
      onNoHint: (target) => received = target,
    );

    await tester.longPress(find.byType(NotificationItemWidget));
    await tester.pumpAndSettle();
    expect(find.text('查看 alice 的主页'), findsOneWidget);

    await tester.tap(find.text('不再提示此主题的回复或评论'));
    await tester.pumpAndSettle();
    expect(received, (tid: 100, pid: 0));
  });

  testWidgets('Apple 风格下长按弹出 CupertinoActionSheet', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    NoHintTarget? received;
    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.apple,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          home: Scaffold(
            body: NotificationItemWidget(
              notification: const NgaNotification(
                type: NgaNotification.TYPE_REPLY_TOPIC,
                fromUid: 1,
                fromUsername: 'alice',
                text: '测试主题',
                aboutId: 100,
              ),
              onNoHint: (target) => received = target,
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(NotificationItemWidget));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoActionSheet), findsOneWidget);
    await tester.tap(find.text('不再提示此主题的回复或评论'));
    await tester.pumpAndSettle();
    expect(received, (tid: 100, pid: 0));
  });

  testWidgets('Material 非分段回退态未选中时 Ripple 通栏铺满，分段卡片内铺满整个卡片', (tester) async {
    const notification = NgaNotification(
      type: NgaNotification.TYPE_REPLY_TOPIC,
      fromUid: 1,
      fromUsername: 'alice',
      text: '测试主题',
      aboutId: 100,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: NotificationItemWidget(notification: notification),
          ),
        ),
      ),
    );

    final fallbackRect = tester.getRect(
      find.descendant(
        of: find.byType(NotificationItemWidget),
        matching: find.byType(InkWell),
      ),
    );
    expect(fallbackRect.width, 390);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: NotificationItemWidget(
              notification: notification,
              segmentIndex: 0,
              segmentCount: 1,
            ),
          ),
        ),
      ),
    );

    final cardRect = tester.getRect(
      find.descendant(
        of: find.byType(NotificationItemWidget),
        matching: find.byType(Material),
      ),
    );
    final segmentedInkRect = tester.getRect(
      find.descendant(
        of: find.byType(NotificationItemWidget),
        matching: find.byType(InkWell),
      ),
    );
    expect(segmentedInkRect, cardRect);
  });
}
