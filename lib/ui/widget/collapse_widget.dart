import 'dart:math';

import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/nga_float_layout.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';

class CollapseWidget extends StatefulWidget {
  const CollapseWidget.fromNodes({
    this.title,
    this.child,
    this.storageKey,
    this.spansFloats = false,
    super.key,
  });

  final String? title;
  final Widget? child;

  /// 可选的 [PageStorage] 持久化标识；提供后，列表项滚出视口被回收再滚回时，
  /// 仅恢复展开/收起布尔状态，不保活离屏子树。
  final Object? storageKey;

  /// 旁边有 `[l]` / `[r]` 浮动时，上下细线仍占满整行，见 [NgaFloatBackdrop]。
  final bool spansFloats;

  @override
  State<CollapseWidget> createState() => _CollapseState();
}

class _CollapseState extends State<CollapseWidget> {
  final _expandedSlot = PageStorageSlot<bool>();
  final _statesController = WidgetStatesController();
  var _expanded = false; // 默认收起

  Object? get _storageIdentifier => widget.storageKey ?? widget.key;

  @override
  void initState() {
    super.initState();
    _expanded = _expandedSlot.init(context, _storageIdentifier) == true;
  }

  @override
  void didUpdateWidget(covariant CollapseWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _expandedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) => _expanded = saved == true,
    );
  }

  @override
  void dispose() {
    _statesController.dispose();
    super.dispose();
  }

  static const _titleHeight = 1.4;

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
    });
    _expandedSlot.write(context, _expanded);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final trimmedTitle = widget.title?.trim() ?? '';
    final displayTitle = trimmedTitle.isEmpty
        ? (_expanded ? '点击收起' : '点击展开')
        : trimmedTitle;

    final effectsDuration = Motion.resolveDuration(
      context,
      Motion.expressiveFastEffectsDuration,
    );
    final sizeMotion = _expanded ? Motion.expand : Motion.collapse;
    final sizeDuration = Motion.resolveDuration(context, sizeMotion.duration);
    final hairlineColor = isApple
        ? theme.dividerColor.withValues(alpha: _expanded ? 0.9 : 0.65)
        : colorScheme.outlineVariant.withValues(alpha: _expanded ? 0.85 : 0.55);

    final titleStyle =
        (isApple
                ? theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  )
                : theme.textTheme.titleSmallEmphasizedOrSemiBold)
            ?.copyWith(
              color: trimmedTitle.isEmpty
                  ? colorScheme.onSurfaceVariant
                  : colorScheme.onSurface,
              height: _titleHeight,
            );
    // 徽章与标题首行取同一行高，单行时整体居中，标题换行时徽章仍对齐首行。
    final titleLineHeight =
        MediaQuery.textScalerOf(context).scale(titleStyle?.fontSize ?? 14) *
        _titleHeight;
    final firstLineHeight = max(_CollapseBadge._size, titleLineHeight);

    // 收起时卸载子树而非使用 Offstage，避免隐藏文本仍注册在 SelectionArea
    // 中劫持下方折叠块的长按选词与全选，并同时释放离屏布局与媒体开销。
    final body = _expanded
        ? Align(
            alignment: AlignmentDirectional.topStart,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 12),
              child: widget.child,
            ),
          )
        : const SizedBox.shrink();
    // 表格和浮动排版每次布局会用多种宽度量同一个子组件，AnimatedSize 会把它当成
    // 尺寸变化而不断重启动画，所以在它们里面直接切换。
    final measuredRepeatedly =
        context.findAncestorWidgetOfExactType<HtmlTable>() != null ||
        context.findAncestorWidgetOfExactType<NgaFloatLayout>() != null;

    // 对齐 NGA 网页端「上细线 + 标题行 + 裸正文 + 下细线」结构，不做容器卡、不挤压内容宽度；
    // 无行级水波纹，将按压/悬停触控反馈收敛到左侧 22dp 有实物的 +/− 形变徽章上。
    return TweenAnimationBuilder(
      tween: ColorTween(end: hairlineColor),
      duration: effectsDuration,
      curve: Motion.expressiveFastEffectsCurve,
      builder: (context, color, child) {
        final border = Border.symmetric(
          horizontal: BorderSide(color: color ?? hairlineColor),
        );
        return NgaFloatBackdrop(
          spansFloats: widget.spansFloats,
          decoration: BoxDecoration(border: border),
          child: Padding(padding: border.dimensions, child: child),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            toggled: _expanded,
            hint: _expanded ? '点击收起' : '点击展开',
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: _toggle,
                statesController: _statesController,
                splashFactory: NoSplash.splashFactory,
                overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 8,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: firstLineHeight,
                          child: Center(
                            child: _CollapseBadge(
                              expanded: _expanded,
                              statesController: _statesController,
                              isApple: isApple,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              top: (firstLineHeight - titleLineHeight) / 2,
                            ),
                            child: Text(displayTitle, style: titleStyle),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (measuredRepeatedly)
            body
          else
            AnimatedSize(
              duration: sizeDuration,
              curve: sizeMotion.curve,
              alignment: Alignment.topCenter,
              child: body,
            ),
        ],
      ),
    );
  }
}

/// 左侧 22dp `+` / `−` 折叠徽章：Material 下在圆角方 ↔ 圆形与容器色阶间平滑过渡，
/// 按压/悬停状态仅通过 [WidgetStatesController] 局部刷新本徽章。
class _CollapseBadge extends StatelessWidget {
  const _CollapseBadge({
    required this.expanded,
    required this.statesController,
    required this.isApple,
  });

  static const double _size = 22;
  static const double _circleRadius = _size / 2;
  static const double _squircleRadius = 6;
  static const double _appleRadius = 5;

  final bool expanded;
  final WidgetStatesController statesController;
  final bool isApple;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final effectsDuration = Motion.resolveDuration(
      context,
      Motion.expressiveFastEffectsDuration,
    );
    final pressDuration = Motion.resolveDuration(
      context,
      Motion.durationShort2,
    );

    final baseBg = isApple
        ? (expanded
              ? colorScheme.primary.withValues(alpha: 0.14)
              : colorScheme.surfaceContainerHighest)
        : (expanded
              ? colorScheme.primaryContainer
              : colorScheme.secondaryContainer);
    final iconColor = isApple
        ? (expanded ? colorScheme.primary : colorScheme.onSurfaceVariant)
        : (expanded
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSecondaryContainer);
    final radius = isApple
        ? _appleRadius
        : (expanded ? _circleRadius : _squircleRadius);

    final iconSwitcher = Center(
      child: AnimatedSwitcher(
        duration: effectsDuration,
        switchInCurve: Motion.expressiveFastEffectsCurve,
        switchOutCurve: Motion.expressiveFastEffectsCurve,
        transitionBuilder: (child, anim) =>
            ScaleTransition(scale: anim, child: child),
        child: Icon(
          expanded ? Icons.remove : Icons.add,
          key: ValueKey(expanded),
          size: 15,
          color: iconColor,
        ),
      ),
    );

    return ValueListenableBuilder<Set<WidgetState>>(
      valueListenable: statesController,
      builder: (context, states, child) {
        final pressed = states.contains(WidgetState.pressed);
        final hovered = states.contains(WidgetState.hovered);
        final effectiveBg = pressed
            ? Color.alphaBlend(iconColor.withValues(alpha: 0.14), baseBg)
            : hovered
            ? Color.alphaBlend(iconColor.withValues(alpha: 0.08), baseBg)
            : baseBg;

        return AnimatedScale(
          scale: pressed ? 0.88 : 1.0,
          duration: pressDuration,
          curve: Motion.expressiveFastEffectsCurve,
          child: AnimatedContainer(
            duration: effectsDuration,
            curve: Motion.expressiveFastEffectsCurve,
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              color: effectiveBg,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: child,
          ),
        );
      },
      child: iconSwitcher,
    );
  }
}
