import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive 断开式竖胶囊滑块进度条（音视频共用）：
/// - 竖向圆角胶囊手柄两侧留出透明间隙，左侧仅绘制已播段，右侧从刻度间隙之后开始绘制未播与缓冲段；
/// - 末端附带 M3 Expressive 小止点，拖动时轨道与手柄平滑放大；
/// - [showThumb] 为 `false`（例如音频未开始播放态）时退化为整条柔和轨道。
class MaterialExpressiveProgressSlider extends StatefulWidget {
  const MaterialExpressiveProgressSlider({
    super.key,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    this.buffered = 0.0,
    this.bufferedColor,
    this.stopIndicatorColor,
    this.showThumb = true,
    this.enabled = true,
    this.dragging,
    this.height = 28.0,
    this.trackHeight = 5.0,
    this.draggingTrackHeight = 7.0,
    this.thumbWidth = 4.0,
    this.thumbHeight = 18.0,
    this.draggingThumbHeight = 22.0,
    this.thumbGap = 4.0,
    this.thumbShadows,
    this.onTapSeek,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  final double progress;
  final double buffered;
  final Color activeColor;
  final Color inactiveColor;
  final Color? bufferedColor;
  final Color thumbColor;
  final Color? stopIndicatorColor;
  final bool showThumb;
  final bool enabled;

  /// 外部可显式控制拖拽态；为空时组件内部自动跟踪水平拖拽状态。
  final bool? dragging;

  final double height;
  final double trackHeight;
  final double draggingTrackHeight;
  final double thumbWidth;
  final double thumbHeight;
  final double draggingThumbHeight;
  final double thumbGap;
  final List<BoxShadow>? thumbShadows;

  final ValueChanged<double>? onTapSeek;
  final ValueChanged<double>? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  @override
  State<MaterialExpressiveProgressSlider> createState() =>
      _MaterialExpressiveProgressSliderState();
}

class _MaterialExpressiveProgressSliderState
    extends State<MaterialExpressiveProgressSlider> {
  bool _internalDragging = false;
  double? _lastRatio;

  bool get _isDragging => widget.dragging ?? _internalDragging;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = constraints.maxWidth > 0
            ? constraints.maxWidth
            : 1.0;
        double fractionFor(double dx) => (dx / trackWidth).clamp(0.0, 1.0);

        final isDragging = _isDragging;
        final trackHeight = isDragging
            ? widget.draggingTrackHeight
            : widget.trackHeight;
        final thumbWidth = widget.thumbWidth;
        final thumbHeight = isDragging
            ? widget.draggingThumbHeight
            : widget.thumbHeight;
        final thumbGap = widget.thumbGap;
        final clampedProgress = widget.progress.clamp(0.0, 1.0);
        final clampedBuffered = widget.buffered.clamp(0.0, 1.0);
        final stopColor =
            widget.stopIndicatorColor ??
            widget.thumbColor.withValues(alpha: 0.85);

        final maxThumbLeft = (trackWidth - thumbWidth).clamp(0.0, trackWidth);
        final thumbLeft = (trackWidth * clampedProgress - thumbWidth / 2).clamp(
          0.0,
          maxThumbLeft,
        );
        final thumbRight = thumbLeft + thumbWidth;

        // 左侧已播轨道：严格止于刻度左侧间隙之前，避免与底轨叠色。
        final activeWidth = widget.showThumb
            ? (thumbLeft - thumbGap).clamp(0.0, trackWidth)
            : (trackWidth * clampedProgress).clamp(0.0, trackWidth);
        // 右侧未播与缓冲轨道：严格从刻度右侧间隙之后开始绘制，不穿过刻度下方。
        final inactiveLeft = widget.showThumb
            ? (thumbRight + thumbGap).clamp(0.0, trackWidth)
            : 0.0;
        final inactiveWidth = (trackWidth - inactiveLeft).clamp(
          0.0,
          trackWidth,
        );
        final bufferedEnd = trackWidth * clampedBuffered;
        final bufferedRightWidth = widget.bufferedColor == null
            ? 0.0
            : (bufferedEnd - inactiveLeft).clamp(0.0, inactiveWidth);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: widget.enabled
              ? (details) {
                  final ratio = fractionFor(details.localPosition.dx);
                  widget.onTapSeek?.call(ratio);
                }
              : null,
          onHorizontalDragStart: widget.enabled
              ? (details) {
                  final ratio = fractionFor(details.localPosition.dx);
                  _lastRatio = ratio;
                  if (widget.dragging == null) {
                    setState(() => _internalDragging = true);
                  }
                  widget.onDragStart?.call(ratio);
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (details) {
                  final ratio = fractionFor(details.localPosition.dx);
                  _lastRatio = ratio;
                  widget.onDragUpdate?.call(ratio);
                }
              : null,
          onHorizontalDragEnd: widget.enabled
              ? (_) {
                  final ratio = _lastRatio ?? clampedProgress;
                  _lastRatio = null;
                  if (widget.dragging == null) {
                    setState(() => _internalDragging = false);
                  }
                  widget.onDragEnd?.call(ratio);
                }
              : null,
          onHorizontalDragCancel: widget.enabled
              ? () {
                  final ratio = _lastRatio ?? clampedProgress;
                  _lastRatio = null;
                  if (widget.dragging == null) {
                    setState(() => _internalDragging = false);
                  }
                  widget.onDragEnd?.call(ratio);
                }
              : null,
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                if (inactiveWidth > 0)
                  Positioned(
                    left: inactiveLeft,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: inactiveWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: widget.inactiveColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (bufferedRightWidth > 0 && widget.bufferedColor != null)
                  Positioned(
                    left: inactiveLeft,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: bufferedRightWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: widget.bufferedColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (activeWidth > 0)
                  Positioned(
                    left: 0,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: activeWidth,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: widget.activeColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (widget.showThumb && inactiveWidth >= 10)
                  Positioned(
                    right: 2,
                    child: Container(
                      width: 3,
                      height: 3,
                      decoration: BoxDecoration(
                        color: stopColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                if (widget.showThumb)
                  Positioned(
                    left: thumbLeft,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: thumbWidth,
                      height: thumbHeight,
                      decoration: BoxDecoration(
                        color: widget.thumbColor,
                        borderRadius: BorderRadius.circular(thumbWidth / 2),
                        boxShadow: widget.thumbShadows,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
