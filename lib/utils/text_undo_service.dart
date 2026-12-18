import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 封装 Android 原生回派的撤销与重做快捷键桥接。
///
/// 在 Flutter 3.50（含 `flutter/flutter#185292`）中，`fcitx5-android` 等输入法
/// 通过 `sendCombinationKeyEvents` 发送 `Ctrl+Z` / `Ctrl+Shift+Z` 时，引擎侧会因
/// 修饰键按下未置 `metaState` 且设备为 `VIRTUAL_KEYBOARD` 而丢失 `Ctrl` 状态，
/// 最终由 `KeyboardManager` 将保留完整 `metaState` 的原始 `KeyEvent` 回派给
/// `MainActivity`。本服务接收原生兜底通知并向当前聚焦输入框派发
/// [UndoTextIntent] / [RedoTextIntent]。
abstract final class TextUndoService {
  static const MethodChannel channel = MethodChannel(
    'io.github.loshine.flutternga/text_undo',
  );

  static bool _attached = false;

  /// 当前宿主是否为真实 Android 平台（排除 Web）。
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 注册原生撤销/重做桥接监听。
  static void attach() {
    if (!isAndroid || _attached) return;
    _attached = true;
    channel.setMethodCallHandler(_handleMethodCall);
  }

  /// 解绑原生撤销/重做桥接监听。
  static void detach() {
    if (!_attached) return;
    _attached = false;
    channel.setMethodCallHandler(null);
  }

  static Future<void> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'undo':
        dispatchToPrimaryFocus(UndoDirection.undo);
      case 'redo':
        dispatchToPrimaryFocus(UndoDirection.redo);
    }
  }

  /// 向当前主焦点所在的 [Actions] 树派发撤销或重做意图。
  ///
  /// 当前无聚焦控件或焦点不在可编辑输入框内时安全无操作。
  @visibleForTesting
  static void dispatchToPrimaryFocus(UndoDirection direction) {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null || !focusContext.mounted) return;
    final intent = switch (direction) {
      UndoDirection.undo => const UndoTextIntent(
        SelectionChangedCause.keyboard,
      ),
      UndoDirection.redo => const RedoTextIntent(
        SelectionChangedCause.keyboard,
      ),
    };
    Actions.maybeInvoke<Intent>(focusContext, intent);
  }
}
