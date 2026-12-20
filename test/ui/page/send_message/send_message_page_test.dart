import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoAlertDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/message/send_message_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/send_message/send_message_page.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _RecordingMessageRepository extends Fake implements MessageRepository {
  int? sentMid;
  List<String>? sentTo;
  String? sentSubject;
  String? sentContent;
  bool? sentIsolate;

  @override
  Future<void> sendMessage(
    int? mid,
    List<String> sendTo,
    String subject,
    String content, {
    bool isolate = false,
  }) async {
    sentMid = mid;
    sentTo = List<String>.from(sendTo);
    sentSubject = subject;
    sentContent = content;
    sentIsolate = isolate;
  }
}

void main() {
  testWidgets('小屏打开键盘且有收信人时，表单可滚动到内容输入框', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    // 软键盘占去下半屏
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SendMessagePage(mid: 0)),
      ),
    );
    await tester.pump();

    container
        .read(sendMessageProvider((mid: 0, initialTo: null)).notifier)
        .add('收信人甲 收信人乙 收信人丙 收信人丁');
    await tester.pump();

    expect(tester.takeException(), isNull);
    final content = find.byKey(const ValueKey('send_message_content'));
    await tester.scrollUntilVisible(
      content,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.getSize(content).height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple 风格输入草稿后点击取消会弹出放弃确认弹窗', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: true,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        fullscreenDialog: true,
                        builder: (_) => const SendMessagePage(mid: 0),
                      ),
                    ),
                    child: const Text('写私信'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('写私信'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('send_message_content')),
      '一段未发送的草稿',
    );
    await tester.pump();

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.text('放弃编辑？'), findsOneWidget);
  });

  testWidgets('离开并重新打开写私信页时，收信人与隔离开关自动重置无首帧残留', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    Future<void> pumpHome(Widget home) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: home),
      ),
    );

    await pumpHome(const SendMessagePage(mid: 0));
    await tester.pump();

    final notifier = container.read(
      sendMessageProvider((mid: 0, initialTo: null)).notifier,
    );
    notifier.add('旧收信人');
    notifier.setIsolate(true);
    await tester.pump();
    expect(find.text('旧收信人'), findsOneWidget);

    // 卸载页面触发 autoDispose
    await pumpHome(const SizedBox.shrink());
    await tester.pump();

    // 重新进入首帧即为空态
    await pumpHome(const SendMessagePage(mid: 0));
    final freshState = container.read(
      sendMessageProvider((mid: 0, initialTo: null)),
    );
    expect(find.text('旧收信人'), findsNothing);
    expect(freshState.contacts, isEmpty);
    expect(freshState.isolate, isFalse);
  });

  Future<void> openSendMessagePage(
    WidgetTester tester, {
    required String initialTo,
    MessageRepository? repository,
    bool wrapToast = false,
  }) async {
    final Widget app = MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => SendMessagePage(mid: 0, initialTo: initialTo),
                ),
              ),
              child: const Text('打开写私信'),
            ),
          ),
        ),
      ),
    );
    final Widget root = ProviderScope(
      overrides: [
        if (repository != null)
          messageRepositoryProvider.overrideWithValue(repository),
      ],
      child: app,
    );
    await tester.pumpWidget(
      wrapToast ? ToastificationWrapper(child: root) : root,
    );
    await tester.tap(find.text('打开写私信'));
    await tester.pumpAndSettle();
  }

  testWidgets('携带 initialTo 进入时首帧预填 UID，未改动直接退出不弹放弃确认框', (tester) async {
    await openSendMessagePage(tester, initialTo: '123456');

    expect(find.widgetWithText(InputChip, '123456'), findsOneWidget);

    // 未做任何编辑直接返回，不应弹出放弃确认弹窗
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('放弃编辑？'), findsNothing);
    expect(find.text('打开写私信'), findsOneWidget);
  });

  testWidgets('携带 initialTo 后删除预填收信人再退出会弹出放弃确认框', (tester) async {
    await openSendMessagePage(tester, initialTo: '123456');

    await tester.tap(find.byTooltip('移除'));
    await tester.pump();
    expect(find.widgetWithText(InputChip, '123456'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('放弃编辑？'), findsOneWidget);
  });

  testWidgets('携带 initialTo 填写标题与内容发送时提交预填 UID', (tester) async {
    final repo = _RecordingMessageRepository();
    await openSendMessagePage(
      tester,
      initialTo: '654321',
      repository: repo,
      wrapToast: true,
    );

    await tester.enterText(find.byType(TextField).first, '打个招呼');
    await tester.enterText(
      find.byKey(const ValueKey('send_message_content')),
      '你好，从用户页发来一条短消息',
    );
    await tester.pump();

    try {
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      expect(repo.sentMid, 0);
      expect(repo.sentTo, ['654321']);
      expect(repo.sentSubject, '打个招呼');
      expect(repo.sentContent, '你好，从用户页发来一条短消息');
      expect(repo.sentIsolate, isFalse);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  test('sendMessageProvider 初始收信人在新建模式去重、回复模式忽略，并准确追踪变更', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    const newKey = (mid: 0, initialTo: ' 1001, 1002 1001 ');
    final newSub = container.listen(sendMessageProvider(newKey), (_, _) {});
    addTearDown(newSub.close);
    expect(newSub.read().contacts, ['1001', '1002']);
    expect(newSub.read().hasContactsChanged, isFalse);

    container.read(sendMessageProvider(newKey).notifier).remove('1002');
    expect(newSub.read().hasContactsChanged, isTrue);

    container.read(sendMessageProvider(newKey).notifier).add('1002');
    expect(newSub.read().hasContactsChanged, isFalse);

    expect(
      container
          .read(sendMessageProvider((mid: null, initialTo: '1001')))
          .contacts,
      ['1001'],
    );
    expect(
      container
          .read(sendMessageProvider((mid: 88, initialTo: '1001')))
          .contacts,
      isEmpty,
    );
    expect(
      container.read(sendMessageProvider((mid: 0, initialTo: '   '))).contacts,
      isEmpty,
    );
  });

  testWidgets('Material 移动端使用顶栏 IconButton.filled 发送且回复模式标题与正文保持间距', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: SendMessagePage(mid: 88))),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FloatingActionButton), findsNothing);
    final sendFinder = find.byTooltip('发送');
    expect(sendFinder, findsOneWidget);
    final sendButton = tester.widget<IconButton>(
      find.ancestor(of: sendFinder, matching: find.byType(IconButton)).first,
    );
    expect(sendButton.style?.fixedSize?.resolve({}), const Size.square(42));
    expect(sendButton.style?.tapTargetSize, MaterialTapTargetSize.padded);

    final subjectFinder = find.byType(TextField).first;
    final contentFinder = find.byKey(const ValueKey('send_message_content'));
    final subjectRect = tester.getRect(subjectFinder);
    final contentRect = tester.getRect(contentFinder);
    expect(contentRect.top - subjectRect.bottom, greaterThanOrEqualTo(12));

    final contentField = tester.widget<TextField>(contentFinder);
    expect(contentField.decoration?.border, isNot(InputBorder.none));
  });
}
