import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, CupertinoButton, CupertinoDialogAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 响应式选择面板断点：小于 600dp 使用底部弹出 Modal Bottom Sheet，宽屏使用居中 Dialog。
const double kSelectionSheetBreakpoint = 600.0;

/// 按屏幕宽度与当前设计风格自动展示选择面板：
/// - Material You：窄屏 Modal Bottom Sheet（带 M3 拖动手柄），宽屏居中 M3 Dialog；
/// - Apple 风格：窄屏贴底无拖条 Sheet，宽屏居中液态玻璃 / 经典层级 Dialog。
///
/// 外壳在 route `builder` 内实时读取 `isAppleStyle`，确保在面板打开期间原地切换
/// 界面风格（如 [DesignStyleSelectionDialog]）时，拖动手柄、圆角与材质同步更新。
Future<T?> showM3SelectionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxDialogWidth = 440,
}) {
  final isCompact =
      MediaQuery.sizeOf(context).width < kSelectionSheetBreakpoint;

  if (isCompact) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) =>
          _AdaptiveSelectionBottomSheetShell(child: builder(sheetContext)),
    );
  }

  return showDialog<T>(
    context: context,
    builder: (dialogContext) {
      if (dialogContext.isAppleStyle) {
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxDialogWidth),
            child: LiquidGlassSurface(
              borderRadius: BorderRadius.circular(20),
              child: builder(dialogContext),
            ),
          ),
        );
      }

      return M3SelectionDialogFrame(
        maxWidth: maxDialogWidth,
        // 子面板在 embedded 模式下按带 DragHandle 的 BottomSheet 预留了 4dp 顶部间距，
        // Dialog 无拖动手柄，在此补足 20dp 以对齐 M3 Dialog 的 24dp 顶部规范。
        topPadding: 20,
        child: builder(dialogContext),
      );
    },
  );
}

/// [showM3SelectionSheet] 窄屏响应式外壳：根据当前 `isAppleStyle` 实时切换
/// Apple 贴底无拖条 Sheet 与 Material 3 带 DragHandle 的 BottomSheet。
class _AdaptiveSelectionBottomSheetShell extends StatelessWidget {
  const _AdaptiveSelectionBottomSheetShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    if (context.isAppleStyle) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: LiquidGlassSurface(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: SafeArea(top: false, child: child),
        ),
      );
    }

    final theme = Theme.of(context);
    final sheetTheme = theme.bottomSheetTheme;
    final colorScheme = theme.colorScheme;
    final shape =
        sheetTheme.shape ??
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        );
    final backgroundColor =
        sheetTheme.modalBackgroundColor ??
        sheetTheme.backgroundColor ??
        colorScheme.surfaceContainerLow;
    final elevation = sheetTheme.modalElevation ?? sheetTheme.elevation ?? 1.0;
    final surfaceTintColor = sheetTheme.surfaceTintColor ?? Colors.transparent;
    final shadowColor = sheetTheme.shadowColor ?? Colors.transparent;
    final clipBehavior = sheetTheme.clipBehavior ?? Clip.none;
    final handleSize = sheetTheme.dragHandleSize ?? const Size(32, 4);
    final handleColor =
        WidgetStateProperty.resolveAs<Color?>(
          sheetTheme.dragHandleColor,
          const <WidgetState>{},
        ) ??
        colorScheme.onSurfaceVariant;

    return Material(
      color: backgroundColor,
      elevation: elevation,
      surfaceTintColor: surfaceTintColor,
      shadowColor: shadowColor,
      shape: shape,
      clipBehavior: clipBehavior,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Semantics(
            label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
            container: true,
            button: true,
            onTap: () => Navigator.of(context).maybePop(),
            child: SizedBox(
              width: math.max(handleSize.width, kMinInteractiveDimension),
              height: math.max(handleSize.height, kMinInteractiveDimension),
              child: Center(
                child: Container(
                  key: const ValueKey('m3_sheet_drag_handle'),
                  width: handleSize.width,
                  height: handleSize.height,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(handleSize.height / 2),
                    color: handleColor,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: kMinInteractiveDimension),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 独立展示模式（`!embedded`）下的标准 M3 Dialog 外壳。
class M3SelectionDialogFrame extends StatelessWidget {
  const M3SelectionDialogFrame({
    super.key,
    required this.child,
    this.embedded = false,
    this.maxWidth = 440,
    this.topPadding = 0,
  });

  final Widget child;
  final bool embedded;
  final double maxWidth;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    if (embedded) return child;
    final content = topPadding > 0
        ? Padding(
            padding: EdgeInsets.only(top: topPadding),
            child: child,
          )
        : child;
    if (context.isAppleStyle) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: LiquidGlassSurface(
            borderRadius: BorderRadius.circular(24),
            child: content,
          ),
        ),
      );
    }
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Dimen.radiusXL),
      ),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: content,
      ),
    );
  }
}

/// Apple 风格 Sheet 顶部导航栏：
/// - 居中半粗体标题（iOS/iPadOS 17pt，macOS 15pt）；
/// - 右侧原生 iOS 强调色文字按钮（默认「完成」），不使用 Android 风格抓手小横条与裸 ×；
/// - 可选左侧文字按钮（如「取消」）；
/// - 底部可选 0.5pt 系统分割线，还原原生 Sheet 导航栏层次。
class AppleSheetHeader extends StatelessWidget {
  const AppleSheetHeader({
    super.key,
    required this.title,
    this.trailingLabel = '完成',
    this.onTrailingPressed,
    this.leadingLabel,
    this.onLeadingPressed,
    this.trailingKey = const ValueKey('apple_sheet_close'),
    this.leadingKey,
    this.showDivider = true,
  });

  final String title;
  final String trailingLabel;
  final VoidCallback? onTrailingPressed;
  final String? leadingLabel;
  final VoidCallback? onLeadingPressed;
  final Key? trailingKey;
  final Key? leadingKey;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isMac = context.isMacDesktopAppleStyle;
    final buttonFontSize = isMac ? 13.0 : 16.0;
    final minHeight = isMac ? 32.0 : 44.0;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.30,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: isMac ? 44.0 : 52.0,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isMac ? 6 : 4),
              child: NavigationToolbar(
                centerMiddle: true,
                middleSpacing: 8,
                leading: leadingLabel != null
                    ? CupertinoButton(
                        key: leadingKey,
                        padding: EdgeInsets.symmetric(
                          horizontal: isMac ? 10 : 14,
                        ),
                        minimumSize: Size(minHeight, minHeight),
                        onPressed:
                            onLeadingPressed ??
                            () => Navigator.of(context).pop(),
                        child: Text(
                          leadingLabel!,
                          style: TextStyle(
                            fontSize: buttonFontSize,
                            fontWeight: FontWeight.w400,
                            color: colorScheme.primary,
                          ),
                        ),
                      )
                    : null,
                middle: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: textTheme.titleMedium?.copyWith(
                    fontSize: isMac ? 15 : 17,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                trailing: CupertinoButton(
                  key: trailingKey,
                  padding: EdgeInsets.symmetric(horizontal: isMac ? 10 : 14),
                  minimumSize: Size(minHeight, minHeight),
                  onPressed:
                      onTrailingPressed ?? () => Navigator.of(context).pop(),
                  child: Text(
                    trailingLabel,
                    style: TextStyle(
                      fontSize: buttonFontSize,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (showDivider)
            Divider(
              height: 0.5,
              thickness: 0.5,
              color: colorScheme.outlineVariant,
            ),
        ],
      ),
    );
  }
}

/// 配合 [showM3SelectionSheet] 使用的单选面板骨架：含自适应标题、可滚动选项列表与关闭按钮。
class M3SelectionSheet extends StatelessWidget {
  const M3SelectionSheet({
    super.key,
    required this.title,
    required this.children,
    this.closeLabel = '关闭',
    this.isRadioGroup = true,
    this.selectOnArrowNavigation = true,
  });

  final String title;
  final List<Widget> children;
  final String closeLabel;
  final bool isRadioGroup;

  /// 方向键移动焦点时是否立即触发选中回调。
  /// 点选即提交并关闭（或弹出二级输入框）的面板应设为 `false`，由 Enter / Space 确认提交。
  final bool selectOnArrowNavigation;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final optionColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: children,
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(0, isApple ? 0 : 4, 0, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isApple)
            AppleSheetHeader(title: title, trailingLabel: '完成')
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                title,
                textAlign: TextAlign.start,
                style: _dialogTitleStyle(context, isApple: false),
              ),
            ),
          SizedBox(height: isApple ? 8 : 12),
          Flexible(
            child: SingleChildScrollView(
              child: isRadioGroup
                  ? M3SelectionRadioGroup(
                      selectOnArrowNavigation: selectOnArrowNavigation,
                      child: optionColumn,
                    )
                  : optionColumn,
            ),
          ),
          if (!isApple) ...[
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
        ],
      ),
    );
  }
}

/// 为自定义单选项提供与 Flutter [RadioGroup] 等价的桌面键盘分组导航与无障碍角色：
/// - Tab / Shift+Tab 进出分组时直达当前选中项（无选中项时聚焦首项），跳过其余未选项；
/// - 方向键（上下左右）在已启用选项间循环移动焦点并滚入可见区域，[selectOnArrowNavigation] 为 true 时同步触发选中；
/// - Space / Enter 触发当前聚焦项选中。
class M3SelectionRadioGroup extends StatefulWidget {
  const M3SelectionRadioGroup({
    super.key,
    required this.child,
    this.selectOnArrowNavigation = true,
  });

  final Widget child;
  final bool selectOnArrowNavigation;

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

  late final _SkipUnselectedM3OptionPolicy _policy =
      _SkipUnselectedM3OptionPolicy(_options);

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
        if (!widget.selectOnArrowNavigation || !option.radioSelected) {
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
    final wrapped = currentIndex == ordered.length - 1;
    final nextFocus = ordered[(currentIndex + 1) % ordered.length];
    final nextOption = enabledOptions.firstWhere(
      (o) => o.radioFocusNode == nextFocus,
    );
    nextFocus.requestFocus();
    final targetContext = nextOption.mounted
        ? nextOption.context
        : nextFocus.context;
    if (targetContext != null) {
      final alignToEnd = forward ? !wrapped : wrapped;
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignmentPolicy: alignToEnd
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    }
    if (widget.selectOnArrowNavigation) {
      nextOption.onRadioSelect();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      role: SemanticsRole.radioGroup,
      child: Shortcuts.manager(
        manager: _shortcutManager,
        child: FocusTraversalGroup(
          policy: _policy,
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

  Set<FocusNode> _nodesToSkip(
    M3RadioOptionClient representative,
    FocusNode currentNode,
  ) {
    return options
        .where(
          (option) =>
              option != representative && option.radioFocusNode != currentNode,
        )
        .map((option) => option.radioFocusNode)
        .toSet();
  }

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    if (options.isEmpty) {
      return super.sortDescendants(descendants, currentNode);
    }

    M3RadioOptionClient? representative;
    for (final option in options) {
      if (option.radioEnabled && option.radioSelected) {
        representative = option;
        break;
      }
    }
    if (representative != null) {
      final nodesToSkip = _nodesToSkip(representative, currentNode);
      final filtered = descendants.where((node) => !nodesToSkip.contains(node));
      return super.sortDescendants(filtered, currentNode);
    }

    final nodesInReadOrder = super.sortDescendants(descendants, currentNode);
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
    if (representative == null) return nodesInReadOrder;

    final nodesToSkip = _nodesToSkip(representative, currentNode);
    return nodesInReadOrder.where((node) => !nodesToSkip.contains(node));
  }
}

/// [M3SelectionSheet] 中的标准单选项：支持可选前导图标、副标题与 Apple / Material You 选中高亮。
class M3SelectionOptionTile extends StatefulWidget {
  const M3SelectionOptionTile({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleMaxLines,
    this.icon,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.isRadio = true,
  });

  final String title;
  final String? subtitle;
  final int? subtitleMaxLines;
  final IconData? icon;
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

    final disabledColor = colorScheme.onSurface.withValues(alpha: 0.38);
    final titleColor = !widget.enabled
        ? disabledColor
        : (widget.selected
              ? (isApple
                    ? colorScheme.primary
                    : colorScheme.onSecondaryContainer)
              : colorScheme.onSurface);
    final subtitleColor = !widget.enabled
        ? disabledColor
        : (widget.selected && !isApple
              ? colorScheme.onSecondaryContainer.withValues(alpha: 0.8)
              : colorScheme.onSurfaceVariant);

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
                ? (!widget.enabled
                      ? colorScheme.onSurface.withValues(alpha: 0.12)
                      : (isApple
                            ? colorScheme.primary.withValues(alpha: 0.12)
                            : colorScheme.secondaryContainer))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(Dimen.radiusM),
            clipBehavior: Clip.antiAlias,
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
                    if (widget.icon != null) ...[
                      Icon(
                        widget.icon,
                        color: !widget.enabled
                            ? disabledColor
                            : (widget.selected
                                  ? titleColor
                                  : colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 16),
                    ],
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
                                    color: titleColor,
                                  )
                                : (widget.selected
                                          ? textTheme
                                                .bodyLargeEmphasizedOrSemiBold
                                          : textTheme.bodyLarge)
                                      ?.copyWith(color: titleColor),
                          ),
                          if (widget.subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle!,
                              maxLines: widget.subtitleMaxLines,
                              overflow: widget.subtitleMaxLines != null
                                  ? TextOverflow.ellipsis
                                  : null,
                              style: textTheme.bodySmall?.copyWith(
                                color: subtitleColor,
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
                        color: titleColor,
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

/// 平台自适应基础 Dialog：Material You 使用 M3 圆角卡片，Apple 风格使用 Liquid Glass 弹窗；
/// [embedded] 为 true 时跳过外层弹窗壳体，供 [showM3SelectionSheet] 内嵌复用。
class M3Dialog extends StatelessWidget {
  final String title;
  final Widget content;
  final List<Widget>? actions;
  final bool scrollable;
  final bool embedded;

  const M3Dialog({
    super.key,
    required this.title,
    required this.content,
    this.actions,
    this.scrollable = false,
    this.embedded = false,
  });

  /// 平台自适应弹窗 / 面板标题字阶：Apple 为 `titleMedium` w600，Material 为 M3E `headlineSmall`。
  static TextStyle? titleStyle(BuildContext context) =>
      _dialogTitleStyle(context, isApple: context.isAppleStyle);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    final titleWidget = Text(
      title,
      textAlign: isApple ? TextAlign.center : TextAlign.start,
      style: _dialogTitleStyle(context, isApple: isApple),
    );
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: embedded || isApple
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      children: [
        if (embedded)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: titleWidget,
          )
        else
          titleWidget,
        const SizedBox(height: 16),
        scrollable
            ? Flexible(child: SingleChildScrollView(child: content))
            : content,
        if (actions != null) ...[
          SizedBox(height: embedded ? 16 : (isApple ? 20 : 24)),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: actions!,
          ),
        ],
      ],
    );

    if (embedded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: body,
      );
    }

    final inner = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Padding(padding: EdgeInsets.all(isApple ? 20 : 24), child: body),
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

  /// 需要局部强调时使用的富文本正文，设置后替代 [content]。
  final InlineSpan? contentSpan;
  final String confirmText;
  final String cancelText;
  final VoidCallback? onConfirm;
  final bool destructive;

  /// 为 `false` 时确认按钮不可点。
  final bool confirmEnabled;

  const M3ConfirmDialog({
    super.key,
    required this.title,
    required this.content,
    this.confirmText = "确定",
    this.cancelText = "取消",
    this.onConfirm,
    this.destructive = false,
    this.confirmEnabled = true,
  }) : contentSpan = null;

  const M3ConfirmDialog.rich({
    super.key,
    required this.title,
    required InlineSpan this.contentSpan,
    this.confirmText = "确定",
    this.cancelText = "取消",
    this.onConfirm,
    this.destructive = false,
    this.confirmEnabled = true,
  }) : content = '';

  @override
  Widget build(BuildContext context) {
    final span = contentSpan ?? TextSpan(text: content);
    final onConfirmPressed = confirmEnabled
        ? () {
            Navigator.of(context).pop(true);
            onConfirm?.call();
          }
        : null;

    if (context.isAppleStyle) {
      return CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text.rich(span),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancelText),
          ),
          CupertinoDialogAction(
            isDestructiveAction: destructive,
            isDefaultAction: !destructive,
            onPressed: onConfirmPressed,
            child: Text(confirmText),
          ),
        ],
      );
    }

    final colorScheme = Theme.of(context).colorScheme;

    return M3Dialog(
      title: title,
      scrollable: true,
      content: Text.rich(
        span,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        FilledButton(
          onPressed: onConfirmPressed,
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

/// 轻量动作选项列表面板（用于字号、颜色等点击即插入并关闭的面板）。
class M3ActionListSheet extends StatelessWidget {
  const M3ActionListSheet({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.embedded = false,
    this.maxListHeight = 360,
    this.cancelLabel = '取消',
  });

  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final bool embedded;
  final double maxListHeight;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(24, embedded ? 4 : 24, 24, 8),
          child: Text(
            title,
            textAlign: isApple ? TextAlign.center : TextAlign.start,
            style: _dialogTitleStyle(context, isApple: isApple),
          ),
        ),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxListHeight),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: itemCount,
              itemBuilder: itemBuilder,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(cancelLabel),
              ),
            ],
          ),
        ),
      ],
    );

    return M3SelectionDialogFrame(embedded: embedded, child: content);
  }
}

/// 配合 [M3ActionListSheet] 使用的列表动作项：
/// Apple 维持紧凑行内边距；Material 使用内缩圆角行且满足 ≥48dp 最小触控高度。
class M3ActionListTile extends StatelessWidget {
  const M3ActionListTile({
    super.key,
    required this.leading,
    required this.label,
    required this.onTap,
  });

  final Widget leading;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    final row = Row(
      children: [
        leading,
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            label,
            style: textTheme.bodyLarge?.copyWith(color: colorScheme.onSurface),
          ),
        ),
      ],
    );

    if (isApple) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: row,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(Dimen.radiusM),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(Dimen.radiusM),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: row,
            ),
          ),
        ),
      ),
    );
  }
}

/// 通用单字段校验输入弹窗，返回校验并规范化后的字符串，取消返回 null。
Future<String?> showM3TextInputDialog(
  BuildContext context, {
  required String title,
  required String initialValue,
  required String hintText,
  required ({String? value, String? error}) Function(String input) validator,
  TextInputType? keyboardType,
  int? minLines,
  int? maxLines = 1,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _M3TextInputDialog(
      title: title,
      initialValue: initialValue,
      hintText: hintText,
      validator: validator,
      keyboardType: keyboardType,
      minLines: minLines,
      maxLines: maxLines,
    ),
  );
}

class _M3TextInputDialog extends StatefulWidget {
  const _M3TextInputDialog({
    required this.title,
    required this.initialValue,
    required this.hintText,
    required this.validator,
    this.keyboardType,
    this.minLines,
    this.maxLines,
  });

  final String title;
  final String initialValue;
  final String hintText;
  final ({String? value, String? error}) Function(String input) validator;
  final TextInputType? keyboardType;
  final int? minLines;
  final int? maxLines;

  @override
  State<_M3TextInputDialog> createState() => _M3TextInputDialogState();
}

class _M3TextInputDialogState extends State<_M3TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final result = widget.validator(_controller.text);
    if (result.value == null) {
      setState(() => _errorText = result.error);
      return;
    }
    Navigator.of(context).pop(result.value);
  }

  @override
  Widget build(BuildContext context) {
    return M3Dialog(
      title: widget.title,
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: widget.keyboardType,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
        decoration: InputDecoration(
          hintText: widget.hintText,
          errorText: _errorText,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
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
