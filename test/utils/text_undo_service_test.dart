import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/text_undo_service.dart';

Future<void> _sendNativeUndoCall(String method) async {
  const codec = StandardMethodCodec();
  final data = codec.encodeMethodCall(MethodCall(method));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(TextUndoService.channel.name, data, (_) {});
}

void main() {
  tearDown(TextUndoService.detach);

  testWidgets(
    'Android 通道收到 undo / redo 时作用于当前聚焦的 TextField',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      TextUndoService.attach();

      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TextField(controller: controller)),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();
      // 等待初始空值写入撤销栈（UndoHistory 节流窗口为 500ms）
      await tester.pump(const Duration(milliseconds: 600));

      await tester.enterText(find.byType(TextField), '第一段');
      await tester.pump(const Duration(milliseconds: 600));

      await tester.enterText(find.byType(TextField), '第一段第二段');
      await tester.pump(const Duration(milliseconds: 600));
      expect(controller.text, '第一段第二段');

      await _sendNativeUndoCall('undo');
      await tester.pump();
      expect(controller.text, '第一段');

      await _sendNativeUndoCall('undo');
      await tester.pump();
      expect(controller.text, '');

      await _sendNativeUndoCall('redo');
      await tester.pump();
      expect(controller.text, '第一段');

      await _sendNativeUndoCall('redo');
      await tester.pump();
      expect(controller.text, '第一段第二段');
    },
  );

  testWidgets(
    '无焦点或焦点不在输入框内时收到 undo / redo 安全无操作',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      TextUndoService.attach();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ElevatedButton(onPressed: () {}, child: const Text('按钮')),
          ),
        ),
      );

      await _sendNativeUndoCall('undo');
      await _sendNativeUndoCall('redo');
      await tester.pump();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '非 Android 平台 attach 不注册原生回调',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      TextUndoService.attach();

      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TextField(controller: controller)),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(find.byType(TextField), '内容');
      await tester.pump(const Duration(milliseconds: 600));

      await _sendNativeUndoCall('undo');
      await tester.pump();

      expect(controller.text, '内容');
    },
  );

  testWidgets(
    '非 macOS 平台通过 Ctrl+Y 可触发重做',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          shortcuts: {
            ...WidgetsApp.defaultShortcuts,
            const SingleActivator(LogicalKeyboardKey.keyY, control: true):
                const RedoTextIntent(SelectionChangedCause.keyboard),
          },
          home: Scaffold(body: TextField(controller: controller)),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump(const Duration(milliseconds: 600));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controller.text, '');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyY);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyY);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controller.text, 'hello');
    },
  );
}
