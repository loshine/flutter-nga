import 'dart:ui' show SemanticsRole;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, CupertinoDialogAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 响应式选择面板断点：小于 600dp 使用底部弹出 Modal Bottom Sheet，宽屏使用居中 Dialog。
const double kSelectionSheetBreakpoint = 600.0;

/// 按屏幕宽度与当前设计风格自动展示选择面板：
/// - Material You：窄屏 Modal Bottom Sheet，宽屏居中 M3 Dialog；
/// - Apple 风格：窄屏液态玻璃浮起 Sheet，宽屏居中液态玻璃 Sheet Dialog。
Future<T?> showM3SelectionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxDialogWidth = 440,
}) {
  final isCompact =
      MediaQuery.sizeOf(context).width < kSelectionSheetBreakpoint;
  final isApple = context.isAppleStyle;

  if (isCompact) {
    if (isApple) {
      return showModalBottomSheet<T>(
        context: context,
        backgroundColor: Colors.transparent,
        elevation: 0,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => Padding(
          padding: EdgeInsets.fromLTRB(
            8,
            0,
            8,
            8 + MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: LiquidGlassSurface(
            borderRadius: BorderRadius.circular(28),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(sheetContext).colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(child: builder(sheetContext)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: builder(sheetContext),
        ),
      ),
    );
  }

  if (isApple) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxDialogWidth),
          child: LiquidGlassSurface(
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: builder(dialogContext),
            ),
          ),
        ),
      ),
    );
  }

  return showDialog<T>(
    context: context,
    builder: (dialogContext) => Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dimen.radiusXL),
      ),
      backgroundColor: Theme.of(dialogContext).colorScheme.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxDialogWidth),
        // 子面板在 embedded 模式下按带 DragHandle 的 BottomSheet 预留了 4dp 顶部间距，
        // Dialog 无拖动手柄，在此补足 20dp 以对齐 M3 Dialog 的 24dp 顶部规范。
        child: Padding(
          padding: const EdgeInsets.only(top: 20),
          child: builder(dialogContext),
        ),
      ),
    ),
  );
}

/// 配合 [showM3SelectionSheet] 使用的单选面板骨架：含自适应标题、可滚动选项列表与关闭按钮。
class M3SelectionSheet extends StatelessWidget {
  const M3SelectionSheet({
    super.key,
    required this.title,
    required this.children,
    this.closeLabel = '关闭',
    this.isRadioGroup = true,
  });

  final String title;
  final List<Widget> children;
  final String closeLabel;
  final bool isRadioGroup;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final optionColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: children,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              title,
              textAlign: isApple ? TextAlign.center : TextAlign.start,
              style: _dialogTitleStyle(context, isApple: isApple),
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: isRadioGroup
                  ? M3SelectionRadioGroup(child: optionColumn)
                  : optionColumn,
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(closeLabel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 为自定义单选项提供与 Flutter [RadioGroup] 等价的桌面键盘分组导航与无障碍角色：
/// - Tab / Shift+Tab 进出分组时直达当前选中项（无选中项时聚焦首项），跳过其余未选项；
/// - 方向键（上下左右）在已启用选项间循环切换焦点并触发选中；
/// - Space 触发当前聚焦项选中。
class M3SelectionRadioGroup extends StatefulWidget {
  const M3SelectionRadioGroup({super.key, required this.child});

  final Widget child;

  @override
  State<M3SelectionRadioGroup> createState() => _M3SelectionRadioGroupState();
}

mixin M3RadioOptionClient<T extends StatefulWidget> on State<T> {
  FocusNode get radioFocusNode;
  bool get radioSelected;
  bool get radioEnabled;
  VoidCallback get onRadioSelect;

  _M3SelectionRadioGroupState? _radioGroup;

  void attachToSelectionRadioGroup({required bool enabled}) {
    final next = enabled ? _M3SelectionRadioGroupScope.maybeOf(context) : null;
    if (_radioGroup == next) return;
    _radioGroup?.unregister(this);
    _radioGroup = next;
    _radioGroup?.register(this);
  }

  void detachFromSelectionRadioGroup() {
    _radioGroup?.unregister(this);
    _radioGroup = null;
  }
}

class _M3SelectionRadioGroupState extends State<M3SelectionRadioGroup> {
  final Set<M3RadioOptionClient> _options = <M3RadioOptionClient>{};

  late final Map<ShortcutActivator, Intent> _shortcuts =
      <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): VoidCallbackIntent(
          () => _selectInDirection(forward: false),
        ),
        const SingleActivator(LogicalKeyboardKey.arrowUp): VoidCallbackIntent(
          () => _selectInDirection(forward: false),
        ),
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            VoidCallbackIntent(() => _selectInDirection(forward: true)),
        const SingleActivator(LogicalKeyboardKey.arrowDown): VoidCallbackIntent(
          () => _selectInDirection(forward: true),
        ),
        const SingleActivator(LogicalKeyboardKey.space): VoidCallbackIntent(
          _activateFocused,
        ),
      };

  late final _M3RadioGroupShortcutManager _shortcutManager =
      _M3RadioGroupShortcutManager(shortcuts: _shortcuts, state: this);

  void register(M3RadioOptionClient option) => _options.add(option);

  void unregister(M3RadioOptionClient option) => _options.remove(option);

  @override
  void dispose() {
    _shortcutManager.dispose();
    super.dispose();
  }

  void _activateFocused() {
    for (final option in _options) {
      if (option.radioEnabled && option.radioFocusNode.hasFocus) {
        if (!option.radioSelected) {
          option.onRadioSelect();
        }
        return;
      }
    }
  }

  void _selectInDirection({required bool forward}) {
    final enabledOptions = _options.where((o) => o.radioEnabled).toList();
    if (enabledOptions.length < 2) return;
    FocusNode? currentFocus;
    for (final option in enabledOptions) {
      if (option.radioFocusNode.hasFocus) {
        currentFocus = option.radioFocusNode;
        break;
      }
    }
    if (currentFocus == null) return;

    final sorted = ReadingOrderTraversalPolicy.sort(
      enabledOptions.map((o) => o.radioFocusNode),
    ).toList();
    if (sorted.length < 2) return;

    final ordered = forward ? sorted : sorted.reversed.toList();
    final currentIndex = ordered.indexOf(currentFocus);
    if (currentIndex < 0) return;
    final nextFocus = ordered[(currentIndex + 1) % ordered.length];
    final nextOption = enabledOptions.firstWhere(
      (o) => o.radioFocusNode == nextFocus,
    );
    nextFocus.requestFocus();
    nextOption.onRadioSelect();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      role: SemanticsRole.radioGroup,
      child: Shortcuts.manager(
        manager: _shortcutManager,
        child: FocusTraversalGroup(
          policy: _SkipUnselectedM3OptionPolicy(_options),
          child: _M3SelectionRadioGroupScope(state: this, child: widget.child),
        ),
      ),
    );
  }
}

class _M3RadioGroupShortcutManager extends ShortcutManager {
  _M3RadioGroupShortcutManager({required super.shortcuts, required this.state});

  final _M3SelectionRadioGroupState state;

  @override
  KeyEventResult handleKeypress(BuildContext context, KeyEvent event) {
    final optionHasFocus = state._options.any(
      (option) => option.radioFocusNode.hasFocus,
    );
    if (!optionHasFocus) {
      return KeyEventResult.ignored;
    }
    return super.handleKeypress(context, event);
  }
}

class _M3SelectionRadioGroupScope extends InheritedWidget {
  const _M3SelectionRadioGroupScope({
    required this.state,
    required super.child,
  });

  final _M3SelectionRadioGroupState state;

  static _M3SelectionRadioGroupState? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_M3SelectionRadioGroupScope>()
        ?.state;
  }

  @override
  bool updateShouldNotify(covariant _M3SelectionRadioGroupScope oldWidget) =>
      state != oldWidget.state;
}

class _SkipUnselectedM3OptionPolicy extends ReadingOrderTraversalPolicy {
  _SkipUnselectedM3OptionPolicy(this.options);

  final Set<M3RadioOptionClient> options;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final nodesInReadOrder = super.sortDescendants(descendants, currentNode);
    if (options.isEmpty) return nodesInReadOrder;

    M3RadioOptionClient? representative;
    for (final option in options) {
      if (option.radioEnabled && option.radioSelected) {
        representative = option;
        break;
      }
    }
    if (representative == null) {
      final byNode = <FocusNode, M3RadioOptionClient>{
        for (final option in options)
          if (option.radioEnabled) option.radioFocusNode: option,
      };
      for (final node in nodesInReadOrder) {
        final matched = byNode[node];
        if (matched != null) {
          representative = matched;
          break;
        }
      }
    }
    if (representative == null) return nodesInReadOrder;

    final nodesToSkip = options
        .where(
          (option) =>
              option != representative && option.radioFocusNode != currentNode,
        )
        .map((option) => option.radioFocusNode)
        .toSet();
    final filtered = descendants.where((node) => !nodesToSkip.contains(node));
    return super.sortDescendants(filtered, currentNode);
  }
}

/// [M3SelectionSheet] 中的标准单选项：支持可选副标题与 Apple / Material You 选中高亮。
class M3SelectionOptionTile extends StatefulWidget {
  const M3SelectionOptionTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.isRadio = true,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;
  final bool isRadio;

  @override
  State<M3SelectionOptionTile> createState() => _M3SelectionOptionTileState();
}

class _M3SelectionOptionTileState extends State<M3SelectionOptionTile>
    with M3RadioOptionClient<M3SelectionOptionTile> {
  late final FocusNode _focusNode = FocusNode(
    debugLabel: 'M3SelectionOptionTile',
  );

  @override
  FocusNode get radioFocusNode => _focusNode;

  @override
  bool get radioSelected => widget.selected;

  @override
  bool get radioEnabled => widget.enabled;

  @override
  VoidCallback get onRadioSelect => widget.onTap;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    attachToSelectionRadioGroup(enabled: widget.isRadio);
  }

  @override
  void didUpdateWidget(covariant M3SelectionOptionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isRadio != widget.isRadio) {
      attachToSelectionRadioGroup(enabled: widget.isRadio);
    }
  }

  @override
  void dispose() {
    detachFromSelectionRadioGroup();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return MergeSemantics(
      child: Semantics(
        container: true,
        enabled: widget.enabled,
        inMutuallyExclusiveGroup: widget.isRadio,
        checked: widget.isRadio ? widget.selected : null,
        selected: widget.isRadio ? widget.selected : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Material(
            color: widget.selected
                ? (isApple
                      ? colorScheme.primary.withValues(alpha: 0.12)
                      : colorScheme.secondaryContainer)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(Dimen.radiusM),
            child: InkWell(
              focusNode: _focusNode,
              canRequestFocus: widget.enabled,
              borderRadius: BorderRadius.circular(Dimen.radiusM),
              onTap: widget.enabled ? widget.onTap : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            style: isApple
                                ? textTheme.bodyLarge?.copyWith(
                                    fontSize: 15,
                                    fontWeight: widget.selected
                                        ? FontWeight.w600
                                        : null,
                                    color: widget.selected
                                        ? colorScheme.primary
                                        : colorScheme.onSurface,
                                  )
                                : (widget.selected
                                          ? textTheme
                                                .bodyLargeEmphasizedOrSemiBold
                                          : textTheme.bodyLarge)
                                      ?.copyWith(
                                        color: widget.selected
                                            ? colorScheme.onSecondaryContainer
                                            : colorScheme.onSurface,
                                      ),
                          ),
                          if (widget.subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle!,
                              style: textTheme.bodySmall?.copyWith(
                                color: widget.selected && !isApple
                                    ? colorScheme.onSecondaryContainer
                                          .withValues(alpha: 0.8)
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (widget.selected)
                      Icon(
                        AppIcons.check(context),
                        size: isApple ? 18 : 24,
                        color: isApple
                            ? colorScheme.primary
                            : colorScheme.onSecondaryContainer,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 平台自适应基础 Dialog：Material You 使用 M3 圆角卡片，Apple 风格使用 Liquid Glass 弹窗。
class M3Dialog extends StatelessWidget {
  final String title;
  final Widget content;
  final List<Widget>? actions;
  final bool scrollable;

  const M3Dialog({
    super.key,
    required this.title,
    required this.content,
    this.actions,
    this.scrollable = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    final inner = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Padding(
        padding: EdgeInsets.all(isApple ? 20 : 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: isApple
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            Text(
              title,
              textAlign: isApple ? TextAlign.center : TextAlign.start,
              style: _dialogTitleStyle(context, isApple: isApple),
            ),
            const SizedBox(height: 16),
            scrollable
                ? Flexible(child: SingleChildScrollView(child: content))
                : content,
            if (actions != null) ...[
              SizedBox(height: isApple ? 20 : 24),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: actions!,
              ),
            ],
          ],
        ),
      ),
    );

    if (isApple) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: LiquidGlassSurface(
          borderRadius: BorderRadius.circular(22),
          child: inner,
        ),
      );
    }

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dimen.radiusXL),
      ),
      backgroundColor: colorScheme.surfaceContainerHigh,
      child: inner,
    );
  }
}

/// 平台自适应确认弹窗：
/// - Apple 风格渲染原生 [CupertinoAlertDialog]；
/// - Material You 渲染 [M3Dialog]。
/// 取消返回 false，确认返回 true 并触发 [onConfirm]。
class M3ConfirmDialog extends StatelessWidget {
  final String title;
  final String content;
  final String confirmText;
  final String cancelText;
  final VoidCallback? onConfirm;
  final bool destructive;

  const M3ConfirmDialog({
    super.key,
    required this.title,
    required this.content,
    this.confirmText = "确定",
    this.cancelText = "取消",
    this.onConfirm,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(content),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancelText),
          ),
          CupertinoDialogAction(
            isDestructiveAction: destructive,
            isDefaultAction: !destructive,
            onPressed: () {
              Navigator.of(context).pop(true);
              onConfirm?.call();
            },
            child: Text(confirmText),
          ),
        ],
      );
    }

    final colorScheme = Theme.of(context).colorScheme;

    return M3Dialog(
      title: title,
      content: Text(
        content,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop(true);
            onConfirm?.call();
          },
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: colorScheme.error,
                  foregroundColor: colorScheme.onError,
                )
              : null,
          child: Text(confirmText),
        ),
      ],
    );
  }
}

TextStyle? _dialogTitleStyle(BuildContext context, {required bool isApple}) {
  final theme = Theme.of(context);
  final baseStyle = isApple
      ? theme.textTheme.titleMedium
      : theme.textTheme.headlineSmallEmphasizedOrDefault;
  return baseStyle?.copyWith(
    color: theme.colorScheme.onSurface,
    fontWeight: isApple ? FontWeight.w600 : null,
  );
}
