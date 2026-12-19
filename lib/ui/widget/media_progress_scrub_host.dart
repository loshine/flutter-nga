import 'package:material_ui/material_ui.dart';

/// 音视频进度条共用的点击与水平拖拽手势宿主：
/// 统一处理点击比例计算、拖拽态切换、取消/结束收尾，让各风格滑块本身保持无状态纯展示。
class MediaProgressScrubHost extends StatefulWidget {
  const MediaProgressScrubHost({
    super.key,
    required this.progress,
    required this.enabled,
    required this.height,
    required this.builder,
    this.dragging,
    this.onTapSeek,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  final double progress;
  final bool enabled;
  final double height;

  /// 外部可显式控制拖拽态；为空时由本组件内部自动跟踪水平拖拽状态。
  final bool? dragging;

  final ValueChanged<double>? onTapSeek;
  final ValueChanged<double>? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  final Widget Function(BuildContext context, bool isDragging) builder;

  @override
  State<MediaProgressScrubHost> createState() => _MediaProgressScrubHostState();
}

class _MediaProgressScrubHostState extends State<MediaProgressScrubHost> {
  bool _internalDragging = false;
  double? _lastRatio;
  bool _pendingDragTeardown = false;

  bool get _isDragging => widget.dragging ?? _internalDragging;

  @override
  void didUpdateWidget(covariant MediaProgressScrubHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _isDragging) {
      _scheduleDragTeardown();
    }
  }

  @override
  void dispose() {
    if (_isDragging && !_pendingDragTeardown) {
      final ratio = _lastRatio ?? widget.progress.clamp(0.0, 1.0);
      final onDragEnd = widget.onDragEnd;
      _lastRatio = null;
      _internalDragging = false;
      if (onDragEnd != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onDragEnd(ratio));
      }
    }
    super.dispose();
  }

  void _scheduleDragTeardown() {
    if (_pendingDragTeardown) return;
    _pendingDragTeardown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingDragTeardown = false;
      if (mounted && _isDragging) {
        _finishDrag();
      }
    });
  }

  double _fractionFor(double dx) {
    final width = (context.findRenderObject() as RenderBox?)?.size.width ?? 0.0;
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  void _finishDrag() {
    final ratio = _lastRatio ?? widget.progress.clamp(0.0, 1.0);
    _lastRatio = null;
    if (widget.dragging == null && _internalDragging) {
      setState(() => _internalDragging = false);
    }
    widget.onDragEnd?.call(ratio);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: enabled
          ? (details) =>
                widget.onTapSeek?.call(_fractionFor(details.localPosition.dx))
          : null,
      onHorizontalDragStart: enabled
          ? (details) {
              final ratio = _fractionFor(details.localPosition.dx);
              _lastRatio = ratio;
              if (widget.dragging == null) {
                setState(() => _internalDragging = true);
              }
              widget.onDragStart?.call(ratio);
            }
          : null,
      onHorizontalDragUpdate: enabled
          ? (details) {
              final ratio = _fractionFor(details.localPosition.dx);
              _lastRatio = ratio;
              widget.onDragUpdate?.call(ratio);
            }
          : null,
      onHorizontalDragEnd: enabled ? (_) => _finishDrag() : null,
      onHorizontalDragCancel: enabled ? _finishDrag : null,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: widget.builder(context, _isDragging),
      ),
    );
  }
}
