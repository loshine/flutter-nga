import 'package:material_ui/material_ui.dart';

/// 现代 Apple (iOS 16–26 AVPlayer / Apple Music / Safari) 风格胶囊进度条（音视频共用）：
/// - 无圆形手柄，视觉克制清爽；
/// - 支持可选的缓冲进度段（视频使用、音频省略）；
/// - 拖拽时胶囊平滑增粗并提亮已播填充色，水平宽度零延迟跟随手势。
class AppleCapsuleProgressSlider extends StatefulWidget {
  const AppleCapsuleProgressSlider({
    super.key,
    required this.progress,
    required this.activeColor,
    required this.trackColor,
    this.draggingActiveColor,
    this.buffered = 0.0,
    this.bufferedColor,
    this.enabled = true,
    this.dragging,
    this.height = 22.0,
    this.trackHeight = 5.0,
    this.draggingTrackHeight = 8.0,
    this.onTapSeek,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  final double progress;
  final double buffered;
  final Color activeColor;
  final Color? draggingActiveColor;
  final Color trackColor;
  final Color? bufferedColor;
  final bool enabled;

  /// 外部可显式控制拖拽态；为空时组件内部自动跟踪水平拖拽状态。
  final bool? dragging;

  final double height;
  final double trackHeight;
  final double draggingTrackHeight;

  final ValueChanged<double>? onTapSeek;
  final ValueChanged<double>? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  @override
  State<AppleCapsuleProgressSlider> createState() =>
      _AppleCapsuleProgressSliderState();
}

class _AppleCapsuleProgressSliderState
    extends State<AppleCapsuleProgressSlider> {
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
        final currentTrackHeight = isDragging
            ? widget.draggingTrackHeight
            : widget.trackHeight;
        final clampedProgress = widget.progress.clamp(0.0, 1.0);
        final clampedBuffered = widget.buffered.clamp(0.0, 1.0);
        final fillColor = isDragging
            ? (widget.draggingActiveColor ?? widget.activeColor)
            : widget.activeColor;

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
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                height: currentTrackHeight,
                width: double.infinity,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: widget.trackColor),
                      if (clampedBuffered > 0 && widget.bufferedColor != null)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FractionallySizedBox(
                            widthFactor: clampedBuffered,
                            heightFactor: 1,
                            child: ColoredBox(color: widget.bufferedColor!),
                          ),
                        ),
                      if (clampedProgress > 0)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FractionallySizedBox(
                            widthFactor: clampedProgress,
                            heightFactor: 1,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              color: fillColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
