import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';

class CollapseWidget extends StatefulWidget {
  const CollapseWidget.fromNodes({
    this.title,
    this.child,
    this.storageKey,
    super.key,
  });

  final String? title;
  final Widget? child;

  /// 可选的 [PageStorage] 持久化标识；提供后，列表项滚出视口被回收再滚回时，
  /// 仅恢复展开/收起布尔状态，不保活离屏子树。
  final Object? storageKey;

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
              height: 1.4,
            );

    // 对齐 NGA 网页端「上细线 + 标题行 + 裸正文 + 下细线」结构，不做容器卡、不挤压内容宽度；
    // 无行级水波纹，将按压/悬停触控反馈收敛到左侧 22dp 有实物的 +/− 形变徽章上。
    return AnimatedContainer(
      duration: effectsDuration,
      curve: Motion.expressiveFastEffectsCurve,
      decoration: BoxDecoration(
        border: Border.symmetric(horizontal: BorderSide(color: hairlineColor)),
      ),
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
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 8,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: _CollapseBadge(
                            key: _storageIdentifier == null
                                ? null
                                : ValueKey(_storageIdentifier),
                            expanded: _expanded,
                            statesController: _statesController,
                            isApple: isApple,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(displayTitle, style: titleStyle)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: sizeDuration,
            curve: sizeMotion.curve,
            alignment: Alignment.topCenter,
            // 收起时卸载子树而非使用 Offstage，避免隐藏文本仍注册在 SelectionArea
            // 中劫持下方折叠块的长按选词与全选，并同时释放离屏布局与媒体开销。
            child: _expanded
                ? Align(
                    alignment: AlignmentDirectional.topStart,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 12),
                      child: widget.child,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 左侧 22dp `+` / `−` 折叠徽章：Material 下按需创建 Spatial 弹簧完成圆角方 ↔ 圆形形变，
/// 色彩过渡独立走 Effects 无过冲曲线，按压/悬停状态仅局部重建本徽章。
class _CollapseBadge extends StatefulWidget {
  const _CollapseBadge({
    super.key,
    required this.expanded,
    required this.statesController,
    required this.isApple,
  });

  final bool expanded;
  final WidgetStatesController statesController;
  final bool isApple;

  @override
  State<_CollapseBadge> createState() => _CollapseBadgeState();
}

class _CollapseBadgeState extends State<_CollapseBadge>
    with SingleTickerProviderStateMixin {
  static const double _size = 22;
  static const double _circleRadius = _size / 2;
  static const double _squircleRadius = 6;
  static const double _appleRadius = 5;

  AnimationController? _radiusController;

  static double _targetRadius({
    required bool expanded,
    required bool isApple,
  }) => isApple ? _appleRadius : (expanded ? _circleRadius : _squircleRadius);

  void _handleAnimationStatus(AnimationStatus status) {
    final target = _targetRadius(
      expanded: widget.expanded,
      isApple: widget.isApple,
    );
    if (status == AnimationStatus.completed &&
        _radiusController != null &&
        _radiusController!.value != target) {
      _radiusController!.value = target;
    }
  }

  @override
  void didUpdateWidget(covariant _CollapseBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldTarget = _targetRadius(
      expanded: oldWidget.expanded,
      isApple: oldWidget.isApple,
    );
    final newTarget = _targetRadius(
      expanded: widget.expanded,
      isApple: widget.isApple,
    );
    if (newTarget == oldTarget) return;

    if (widget.isApple || Motion.isReducedMotion(context)) {
      _radiusController?.value = newTarget;
      return;
    }

    final controller = _radiusController ??= AnimationController.unbounded(
      vsync: this,
      value: oldTarget,
    )..addStatusListener(_handleAnimationStatus);
    controller.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastSpatial,
        start: controller.value,
        end: newTarget,
        velocity: controller.velocity,
        tolerance: const Tolerance(distance: 0.05, velocity: 0.5),
      ),
    );
  }

  @override
  void dispose() {
    _radiusController
      ?..removeStatusListener(_handleAnimationStatus)
      ..dispose();
    super.dispose();
  }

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

    final baseBg = widget.isApple
        ? (widget.expanded
              ? colorScheme.primary.withValues(alpha: 0.14)
              : colorScheme.surfaceContainerHighest)
        : (widget.expanded
              ? colorScheme.primaryContainer
              : colorScheme.secondaryContainer);
    final iconColor = widget.isApple
        ? (widget.expanded ? colorScheme.primary : colorScheme.onSurfaceVariant)
        : (widget.expanded
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSecondaryContainer);
    final staticRadius = _targetRadius(
      expanded: widget.expanded,
      isApple: widget.isApple,
    );

    final iconSwitcher = Center(
      child: AnimatedSwitcher(
        duration: effectsDuration,
        switchInCurve: Motion.expressiveFastEffectsCurve,
        switchOutCurve: Motion.expressiveFastEffectsCurve,
        transitionBuilder: (child, anim) =>
            ScaleTransition(scale: anim, child: child),
        child: Icon(
          widget.expanded ? Icons.remove : Icons.add,
          key: ValueKey(widget.expanded),
          size: 15,
          color: iconColor,
        ),
      ),
    );

    return ValueListenableBuilder<Set<WidgetState>>(
      valueListenable: widget.statesController,
      builder: (context, states, child) {
        final pressed = states.contains(WidgetState.pressed);
        final hovered = states.contains(WidgetState.hovered);
        final effectiveBg = pressed
            ? Color.alphaBlend(iconColor.withValues(alpha: 0.14), baseBg)
            : hovered
            ? Color.alphaBlend(iconColor.withValues(alpha: 0.08), baseBg)
            : baseBg;

        final surface = AnimatedContainer(
          duration: effectsDuration,
          curve: Motion.expressiveFastEffectsCurve,
          width: _size,
          height: _size,
          color: effectiveBg,
          child: child,
        );

        final controller = _radiusController;
        final clipped = (controller == null || widget.isApple)
            ? ClipRRect(
                borderRadius: BorderRadius.circular(staticRadius),
                child: surface,
              )
            : AnimatedBuilder(
                animation: controller,
                builder: (_, animatedChild) => ClipRRect(
                  borderRadius: BorderRadius.circular(
                    controller.value.clamp(4.0, _circleRadius),
                  ),
                  child: animatedChild,
                ),
                child: surface,
              );

        return AnimatedScale(
          scale: pressed ? 0.88 : 1.0,
          duration: pressDuration,
          curve: Motion.expressiveFastEffectsCurve,
          child: clipped,
        );
      },
      child: iconSwitcher,
    );
  }
}
