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

class _CollapseState extends State<CollapseWidget>
    with SingleTickerProviderStateMixin {
  final _expandedSlot = PageStorageSlot<bool>();
  var _collapsed = true; // 默认收起
  var _pressed = false;
  var _hovered = false;
  late final AnimationController _springController;

  Object? get _storageIdentifier => widget.storageKey ?? widget.key;

  @override
  void initState() {
    super.initState();
    _collapsed = _expandedSlot.init(context, _storageIdentifier) != true;
    _springController = AnimationController.unbounded(
      vsync: this,
      value: _collapsed ? 0.0 : 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant CollapseWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _expandedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) {
        _collapsed = saved != true;
        _springController.value = _collapsed ? 0.0 : 1.0;
      },
    );
  }

  @override
  void dispose() {
    _springController.dispose();
    super.dispose();
  }

  void _toggle() {
    final nextCollapsed = !_collapsed;
    setState(() {
      _collapsed = nextCollapsed;
    });
    _expandedSlot.write(context, !nextCollapsed);

    final target = nextCollapsed ? 0.0 : 1.0;
    if (Motion.isReducedMotion(context) || context.isAppleStyle) {
      _springController.value = target;
    } else {
      _springController.animateWith(
        Motion.createSpringSimulation(
          Motion.expressiveFastSpatial,
          start: _springController.value,
          end: target,
          velocity: _springController.velocity,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final expanded = !_collapsed;
    final trimmedTitle = widget.title?.trim() ?? '';
    final displayTitle = trimmedTitle.isEmpty
        ? (expanded ? '点击收起' : '点击展开')
        : trimmedTitle;

    final effectsDuration = Motion.resolveDuration(
      context,
      Motion.expressiveFastEffectsDuration,
    );
    final sizeDuration = Motion.resolveDuration(
      context,
      expanded ? Motion.durationMedium2 : Motion.durationShort4,
    );
    final hairlineColor = isApple
        ? theme.dividerColor.withValues(alpha: expanded ? 0.9 : 0.65)
        : colorScheme.outlineVariant.withValues(alpha: expanded ? 0.85 : 0.55);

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
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedContainer(
            duration: effectsDuration,
            curve: Motion.expressiveFastEffectsCurve,
            height: 1,
            color: hairlineColor,
          ),
          Semantics(
            button: true,
            toggled: expanded,
            hint: expanded ? '点击收起' : '点击展开',
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: _toggle,
                onHighlightChanged: (value) {
                  if (_pressed != value) setState(() => _pressed = value);
                },
                onHover: (value) {
                  if (_hovered != value) setState(() => _hovered = value);
                },
                splashFactory: NoSplash.splashFactory,
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
                hoverColor: Colors.transparent,
                focusColor: Colors.transparent,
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
                            animation: _springController,
                            expanded: expanded,
                            pressed: _pressed,
                            hovered: _hovered,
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
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: double.infinity,
              // 收起时卸载子树而非使用 Offstage，避免隐藏文本仍注册在 SelectionArea
              // 中劫持下方折叠块的长按选词与全选，并同时释放离屏布局与媒体开销。
              child: _collapsed
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 12),
                        child: widget.child,
                      ),
                    ),
            ),
          ),
          AnimatedContainer(
            duration: effectsDuration,
            curve: Motion.expressiveFastEffectsCurve,
            height: 1,
            color: hairlineColor,
          ),
        ],
      ),
    );
  }
}

/// 左侧 22dp `+` / `−` 折叠徽章：Material 下以 M3E Spatial 弹簧完成圆角方 ↔ 圆形形变。
class _CollapseBadge extends StatelessWidget {
  const _CollapseBadge({
    required this.animation,
    required this.expanded,
    required this.pressed,
    required this.hovered,
    required this.isApple,
  });

  static const double _size = 22;
  static const double _squircleRadius = 6;
  static const double _appleRadius = 5;

  final Animation<double> animation;
  final bool expanded;
  final bool pressed;
  final bool hovered;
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
    const circleRadius = _size / 2;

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
    final effectiveBg = pressed
        ? Color.alphaBlend(iconColor.withValues(alpha: 0.14), baseBg)
        : hovered
        ? Color.alphaBlend(iconColor.withValues(alpha: 0.08), baseBg)
        : baseBg;

    return AnimatedScale(
      scale: pressed ? 0.88 : 1.0,
      duration: pressDuration,
      curve: Motion.expressiveFastEffectsCurve,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final radius = isApple
              ? _appleRadius
              : (_squircleRadius +
                        (circleRadius - _squircleRadius) * animation.value)
                    .clamp(4.0, circleRadius);
          return AnimatedContainer(
            duration: effectsDuration,
            curve: Motion.expressiveFastEffectsCurve,
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              color: effectiveBg,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Center(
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
            ),
          );
        },
      ),
    );
  }
}
