import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/app_snack_bar.dart';
import 'package:flutter_nga/utils/app_toast.dart';

/// 展示撤销提示条的回调签名。
typedef UndoSnackBarTrigger = void Function(
  BuildContext hostContext, {
  required String message,
  required VoidCallback onUndo,
  required Future<void> Function() onCommit,
});

/// 管理「乐观删除 + 撤销提示条」的生命周期：
/// - 页面卸载时关闭提示条，并调用 [commitAll] 提交全部待删条目；
/// - App 进入 `paused` / `hidden` 状态时关闭当前提示条，触发其 `onCommit` 结算；
/// - 提交失败时统一通过 [AppToast.error] 提示。
UndoSnackBarTrigger useUndoSnackBar({
  required bool Function() hasPending,
  required Future<Object?> Function() commitAll,
  required List<Object?> keys,
}) {
  final activeUndo = useRef<UndoSnackBarHandle?>(null);

  useEffect(() {
    return () {
      if (!hasPending()) return;
      activeUndo.value?.dismiss();
      activeUndo.value = null;
      commitAll().then((err) {
        if (err != null) AppToast.error(err);
      });
    };
  }, keys);

  useOnAppLifecycleStateChange((_, lifecycle) {
    if ((lifecycle == AppLifecycleState.paused ||
            lifecycle == AppLifecycleState.hidden) &&
        hasPending()) {
      activeUndo.value?.dismiss();
      activeUndo.value = null;
    }
  });

  return (
    BuildContext hostContext, {
    required String message,
    required VoidCallback onUndo,
    required Future<void> Function() onCommit,
  }) {
    activeUndo.value = AppSnackBar.undo(
      hostContext,
      message: message,
      onUndo: onUndo,
      onCommit: () {
        onCommit().catchError((err) {
          AppToast.error(err);
        });
      },
    );
  };
}
