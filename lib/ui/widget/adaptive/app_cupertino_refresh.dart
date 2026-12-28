import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';

/// 适配 `extendBodyBehindAppBar: true` 的 Apple 下拉刷新指示器。
///
/// `easy_refresh` 默认 `CupertinoHeader(safeArea: true)` 会将 `MediaQuery.padding.top`
/// 直接叠加进 `actualTriggerOffset`，在顶栏 + 分段栏高达 ~100pt 时会使下拉触发距离暴涨且首帧
/// `useInitialRefresh` 因 `_safeOffset` 尚未同步而回弹取消。
/// 本组件固定 `safeArea: false` 以保持 60pt 标准下拉手感，并在绘制层按 `padding.top`
/// 将指示器安全偏移至液态玻璃顶栏正下方。
class AppCupertinoRefreshHeader extends CupertinoHeader {
  const AppCupertinoRefreshHeader({
    super.key,
    super.triggerOffset = 60,
    super.clamping = false,
    super.triggerMode,
    super.position = IndicatorPosition.behind,
    super.processedDuration = Duration.zero,
    super.spring,
    super.readySpringBuilder,
    super.springRebound = false,
    super.frictionFactor,
    super.infiniteOffset,
    super.hitOver,
    super.infiniteHitOver,
    super.hapticFeedback,
    super.triggerWhenRelease,
    super.maxOverOffset,
    super.foregroundColor,
    super.userWaterDrop = true,
    super.backgroundColor,
    super.emptyWidget,
  }) : super(safeArea: false);

  @override
  Widget build(BuildContext context, IndicatorState state) {
    if (state.mode == IndicatorMode.inactive && state.offset <= 0) {
      return const SizedBox.shrink();
    }
    final indicator = super.build(context, state);
    if (state.axis != Axis.vertical) return indicator;
    final topInset = MediaQuery.paddingOf(context).top;
    if (topInset <= 0) return indicator;
    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: indicator,
    );
  }
}
