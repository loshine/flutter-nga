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

Future<TextEditingController> _pumpFocusedTextField(
  WidgetTester tester, {
  Map<ShortcutActivator, Intent>? shortcuts,
}) async {
  final controller = TextEditingController();
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      shortcuts: shortcuts,
      home: Scaffold(body: TextField(controller: controller)),
    ),
  );

  await tester.tap(find.byType(TextField));
  // 等待初始空值写入撤销栈（UndoHistory 节流窗口为 500ms）
  await tester.pump(const Duration(milliseconds: 600));
  return controller;
}

Future<void> _sendCtrlKey(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  tearDown(TextUndoService.detach);

  testWidgets(
    'Android 通道收到 undo / redo 时作用于当前聚焦的 TextField',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      TextUndoService.attach();
      final controller = await _pumpFocusedTextField(tester);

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
      final controller = await _pumpFocusedTextField(tester);

      await tester.enterText(find.byType(TextField), '内容');
      await tester.pump(const Duration(milliseconds: 600));

      await _sendNativeUndoCall('undo');
      await tester.pump();

      expect(controller.text, '内容');
    },
  );

  testWidgets(
    '非 macOS 平台通过 buildAppShortcuts 支持 Ctrl+Y 重做并缓存映射',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final shortcuts = TextUndoService.buildAppShortcuts();
      expect(shortcuts, isNotNull);
      expect(identical(TextUndoService.buildAppShortcuts(), shortcuts), isTrue);

      final controller = await _pumpFocusedTextField(
        tester,
        shortcuts: shortcuts,
      );

      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump(const Duration(milliseconds: 600));

      await _sendCtrlKey(tester, LogicalKeyboardKey.keyZ);
      expect(controller.text, '');

      await _sendCtrlKey(tester, LogicalKeyboardKey.keyY);
      expect(controller.text, 'hello');
    },
  );

  testWidgets(
    'macOS 平台 buildAppShortcuts 返回 null 不覆盖默认快捷键',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      expect(TextUndoService.buildAppShortcuts(), isNull);
    },
  );
}
