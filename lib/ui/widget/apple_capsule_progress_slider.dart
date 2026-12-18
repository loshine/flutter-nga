import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/media_progress_scrub_host.dart';

/// 现代 Apple (iOS 16–26 AVPlayer / Apple Music / Safari) 风格胶囊进度条（音视频共用）：
/// - 无圆形手柄，视觉克制清爽；
/// - 支持可选的缓冲进度段（视频使用、音频省略）；
/// - 拖拽时胶囊平滑增粗并提亮已播填充色，水平宽度零延迟跟随手势。
class AppleCapsuleProgressSlider extends StatelessWidget {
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
    this.onTapSeek,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  static const _height = 22.0;
  static const _trackHeight = 5.0;
  static const _draggingTrackHeight = 8.0;

  final double progress;
  final double buffered;
  final Color activeColor;
  final Color? draggingActiveColor;
  final Color trackColor;
  final Color? bufferedColor;
  final bool enabled;

  /// 外部可显式控制拖拽态；为空时组件内部自动跟踪水平拖拽状态。
  final bool? dragging;

  final ValueChanged<double>? onTapSeek;
  final ValueChanged<double>? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final clampedProgress = progress.clamp(0.0, 1.0);
    final clampedBuffered = buffered.clamp(0.0, 1.0);

    return MediaProgressScrubHost(
      progress: clampedProgress,
      enabled: enabled,
      height: _height,
      dragging: dragging,
      onTapSeek: onTapSeek,
      onDragStart: onDragStart,
      onDragUpdate: onDragUpdate,
      onDragEnd: onDragEnd,
      builder: (context, isDragging) {
        final currentTrackHeight = isDragging
            ? _draggingTrackHeight
            : _trackHeight;
        final fillColor = isDragging
            ? (draggingActiveColor ?? activeColor)
            : activeColor;

        return Center(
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
                  ColoredBox(color: trackColor),
                  if (clampedBuffered > 0 && bufferedColor != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: clampedBuffered,
                        heightFactor: 1,
                        child: ColoredBox(color: bufferedColor!),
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
        );
      },
    );
  }
}
