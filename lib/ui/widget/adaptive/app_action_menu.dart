import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        showCupertinoModalPopup;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';

/// 跨平台操作菜单项描述。
class AppMenuAction<T> {
  const AppMenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
}

/// 平台原生上下文/动作菜单：
/// - iPhone（紧凑屏 Apple 触控）或无锚点位置：弹出标准 [CupertinoActionSheet]，破坏性操作置顶；
/// - iPad 宽屏（`width >= 600`）带锚点位置：弹出就近锚定菜单，避免操作远离点击点；
/// - macOS / 桌面（带鼠标右键位置 [globalPosition]）：弹出紧凑右键菜单；
/// - Material You：弹出标准位置菜单。
Future<T?> showAppActionMenu<T>({
  required BuildContext context,
  required List<AppMenuAction<T>> actions,
  String? title,
  Offset? globalPosition,
}) async {
  if (actions.isEmpty) return null;

  final isApple = context.isAppleStyle;
  final isMac = context.isMacDesktopAppleStyle;
  final isWideAppleTouch =
      isApple &&
      !isMac &&
      MediaQuery.sizeOf(context).width >= 600 &&
      globalPosition != null;

  // iPhone / 紧凑屏 Apple 或无锚点位置弹出标准底部 CupertinoActionSheet，
  // 按 Apple HIG（action-sheets.md）将破坏性操作置于顶部醒目位置。
  if (isApple && !isMac && !isWideAppleTouch) {
    final orderedActions = [
      ...actions.where((a) => a.destructive),
      ...actions.where((a) => !a.destructive),
    ];
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: title != null ? Text(title) : null,
        actions: [
          for (final action in orderedActions)
            CupertinoActionSheetAction(
              isDestructiveAction: action.destructive,
              onPressed: () => Navigator.of(sheetContext).pop(action.value),
              child: Text(action.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: const Text('取消'),
        ),
      ),
    );
  }

  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
  final anchor =
      globalPosition ?? Offset(overlaySize.width / 2, overlaySize.height / 2);

  final colorScheme = Theme.of(context).colorScheme;
  final itemHeight = isMac ? 32.0 : (isWideAppleTouch ? 44.0 : 48.0);
  final fontSize = isMac ? 13.0 : (isWideAppleTouch ? 15.0 : 14.0);

  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(anchor.dx, anchor.dy, 1, 1),
      Offset.zero & overlaySize,
    ),
    items: [
      for (final action in actions)
        PopupMenuItem<T>(
          value: action.value,
          height: itemHeight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (action.icon != null) ...[
                Icon(
                  action.icon,
                  size: isMac ? 15 : 18,
                  color: action.destructive
                      ? colorScheme.error
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  action.label,
                  style: TextStyle(
                    fontSize: fontSize,
                    color: action.destructive
                        ? colorScheme.error
                        : colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// 跨平台「更多操作」菜单按钮：
/// - Material You：保持原生 [PopupMenuButton]；
/// - Apple 风格：以按钮自身 [RenderBox] 为锚点弹出 [showAppActionMenu]。
class AppMoreMenuButton<T> extends StatefulWidget {
  const AppMoreMenuButton({
    super.key,
    this.actions = const [],
    this.actionsBuilder,
    required this.onSelected,
    this.tooltip = '更多操作',
    this.icon,
    this.title,
    this.titleBuilder,
  });

  final List<AppMenuAction<T>> actions;

  /// 仅在弹出菜单时按需构建菜单项列表，避免列表行每次 build 重复分配。
  final List<AppMenuAction<T>> Function()? actionsBuilder;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final Widget? icon;
  final String? title;

  /// 仅在需要展示菜单标题时（如 iOS ActionSheet）延迟求值，避免列表项每次 build 重复计算。
  final String? Function()? titleBuilder;

  @override
  State<AppMoreMenuButton<T>> createState() => AppMoreMenuButtonState<T>();
}

class AppMoreMenuButtonState<T> extends State<AppMoreMenuButton<T>> {
  final _popupKey = GlobalKey<PopupMenuButtonState<T>>();
  bool _menuOpen = false;

  List<AppMenuAction<T>> _resolveActions() =>
      widget.actionsBuilder?.call() ?? widget.actions;

  /// 以当前按钮为锚点弹出菜单（供列表项长按等场景复用）。
  Future<void> showMenu() async {
    if (!mounted || _menuOpen) return;
    if (!context.isAppleStyle) {
      if (_resolveActions().isEmpty) return;
      _popupKey.currentState?.showButtonMenu();
      return;
    }
    final actions = _resolveActions();
    if (actions.isEmpty) return;
    _menuOpen = true;
    try {
      final box = context.findRenderObject() as RenderBox?;
      final pos = box?.localToGlobal(Offset(box.size.width, box.size.height));
      final title = context.isMacDesktopAppleStyle
          ? null
          : (widget.titleBuilder?.call() ?? widget.title);
      final selected = await showAppActionMenu<T>(
        context: context,
        title: title,
        globalPosition: pos,
        actions: actions,
      );
      if (selected != null && mounted) {
        widget.onSelected(selected);
      }
    } finally {
      _menuOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return IconButton(
        tooltip: widget.tooltip,
        icon: widget.icon ?? Icon(AppIcons.more(context)),
        onPressed: showMenu,
      );
    }
    final colorScheme = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      key: _popupKey,
      tooltip: widget.tooltip,
      icon: widget.icon,
      onSelected: widget.onSelected,
      itemBuilder: (_) => [
        for (final action in _resolveActions())
          PopupMenuItem<T>(
            value: action.value,
            child: action.icon != null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        action.icon,
                        size: 20,
                        color: action.destructive
                            ? colorScheme.error
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          action.label,
                          style: action.destructive
                              ? TextStyle(color: colorScheme.error)
                              : null,
                        ),
                      ),
                    ],
                  )
                : Text(
                    action.label,
                    style: action.destructive
                        ? TextStyle(color: colorScheme.error)
                        : null,
                  ),
          ),
      ],
    );
  }
}

/// 长按或右键时用按下的位置调用 [onShowMenu]，供列表项弹出 [showAppActionMenu]；
/// [onShowMenu] 为 null 时不响应。
class AppContextMenuRegion extends StatelessWidget {
  const AppContextMenuRegion({
    super.key,
    required this.onShowMenu,
    required this.child,
  });

  final ValueChanged<Offset>? onShowMenu;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final onShowMenu = this.onShowMenu;
    if (onShowMenu == null) return child;
    return GestureDetector(
      onLongPressStart: (details) {
        Feedback.forLongPress(context);
        onShowMenu(_menuPosition(context, details.globalPosition));
      },
      onSecondaryTapDown: (details) => onShowMenu(details.globalPosition),
      child: child,
    );
  }

  /// 读屏触发的长按没有位置（为零点），改用组件中心。
  static Offset _menuPosition(BuildContext context, Offset position) {
    if (position != Offset.zero) return position;
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }
}
