import 'package:material_ui/material_ui.dart';

/// 封装与当前 [State] 绑定的单个 [PageStorage] 持久化槽位。
///
/// 统一处理 `initState` 首次恢复、`didUpdateWidget` 标识切换时的重置与重新读取，
/// 以及状态变更回写；当 `identifier` 为 `null` 时直接跳过 `PageStorage.maybeOf`
/// 的祖先树查找，避免不可展开项付出无谓开销。
class PageStorageSlot<T> {
  Object? _identifier;

  /// 初次挂载时绑定 [identifier] 并尝试从 [PageStorage] 读取持久化值。
  T? init(BuildContext context, Object? identifier) {
    _identifier = identifier;
    return _read(context, identifier);
  }

  /// 在 `didUpdateWidget` 中同步最新 [identifier]。
  ///
  /// 仅当 [identifier] 发生变化时调用 [onChanged]（参数为新标识对应的持久化值，
  /// 未命中或为 `null` 标识时传 `null`），并返回 `true`。
  bool sync(
    BuildContext context,
    Object? identifier, {
    required void Function(T? restored) onChanged,
  }) {
    if (_identifier == identifier) return false;
    _identifier = identifier;
    onChanged(_read(context, identifier));
    return true;
  }

  /// 将最新状态写入当前绑定的 [PageStorage] 槽位；未绑定标识时静默忽略。
  void write(BuildContext context, T? value) {
    final id = _identifier;
    if (id == null) return;
    PageStorage.maybeOf(context)?.writeState(context, value, identifier: id);
  }

  static T? _read<T>(BuildContext context, Object? identifier) {
    if (identifier == null) return null;
    final saved = PageStorage.maybeOf(context)
        ?.readState(context, identifier: identifier);
    return saved is T ? saved : null;
  }
}
