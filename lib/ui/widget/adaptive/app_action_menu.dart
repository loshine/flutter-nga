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
/// - iOS（Apple 移动端）：弹出标准 [CupertinoActionSheet]；
/// - macOS / 桌面（带鼠标右键位置 [globalPosition]）：弹出紧凑右键菜单；
/// - Material You：弹出标准位置菜单或底部面板。
Future<T?> showAppActionMenu<T>({
  required BuildContext context,
  required List<AppMenuAction<T>> actions,
  String? title,
  Offset? globalPosition,
}) async {
  if (actions.isEmpty) return null;

  // iOS（非桌面 Apple）弹出标准底部 CupertinoActionSheet
  if (context.isAppleStyle && !context.isMacDesktopAppleStyle) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: title != null ? Text(title) : null,
        actions: [
          for (final action in actions)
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
  final isMac = context.isMacDesktopAppleStyle;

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
          height: isMac ? 32 : 48,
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
                    fontSize: isMac ? 13 : 14,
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

/// 封装行尾 [AppMoreMenuButton] 及其 [GlobalKey]，供列表项长按与行尾按钮共享同一菜单。
class AppMoreMenuAnchor<T> extends StatefulWidget {
  const AppMoreMenuAnchor({
    super.key,
    required this.actions,
    required this.onSelected,
    required this.builder,
    this.tooltip = '更多操作',
    this.icon,
    this.title,
    this.titleBuilder,
  });

  final List<AppMenuAction<T>> actions;
  final ValueChanged<T> onSelected;
  final Widget Function(
    BuildContext context,
    VoidCallback showMenu,
    Widget menuButton,
  )
  builder;
  final String tooltip;
  final Widget? icon;
  final String? title;
  final String? Function()? titleBuilder;

  @override
  State<AppMoreMenuAnchor<T>> createState() => _AppMoreMenuAnchorState<T>();
}

class _AppMoreMenuAnchorState<T> extends State<AppMoreMenuAnchor<T>> {
  final _menuKey = GlobalKey<AppMoreMenuButtonState<T>>();

  void _showMenu() => _menuKey.currentState?.showMenu();

  @override
  Widget build(BuildContext context) {
    final menuButton = AppMoreMenuButton<T>(
      key: _menuKey,
      tooltip: widget.tooltip,
      icon: widget.icon,
      title: widget.title,
      titleBuilder: widget.titleBuilder,
      onSelected: widget.onSelected,
      actions: widget.actions,
    );
    return widget.builder(context, _showMenu, menuButton);
  }
}
