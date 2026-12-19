import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/media_progress_scrub_host.dart';
import 'package:flutter_nga/utils/motion.dart';

/// Material 3 Expressive 断开式竖胶囊滑块进度条（音视频共用）：
/// - 竖向圆角胶囊手柄两侧留出透明间隙，左侧仅绘制已播段，右侧从刻度间隙之后开始绘制未播与缓冲段；
/// - 末端附带 M3 Expressive 小止点，拖动时轨道与手柄平滑放大；
/// - [showThumb] 为 `false`（例如音频未开始播放态）时退化为整条柔和轨道。
class MaterialExpressiveProgressSlider extends StatelessWidget {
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
    this.height = 36.0,
    this.dragging,
    this.onTapSeek,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
  });

  static const _trackHeight = 4.0;
  static const _draggingTrackHeight = 6.0;
  static const _thumbWidth = 4.0;
  static const _thumbHeight = 16.0;
  static const _draggingThumbHeight = 20.0;
  static const _thumbGap = 4.0;
  static const _stopIndicatorSize = 4.0;

  final double progress;
  final double buffered;
  final Color activeColor;
  final Color inactiveColor;
  final Color? bufferedColor;
  final Color thumbColor;
  final Color? stopIndicatorColor;
  final bool showThumb;
  final bool enabled;

  /// 交互热区总高度（默认 36dp，视频控制栏可传 40dp 增强拖拽手感）。
  final double height;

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
    final stopColor = stopIndicatorColor ?? thumbColor.withValues(alpha: 0.72);
    final transitionDuration = Motion.resolveDuration(
      context,
      Motion.durationShort2,
    );

    return MediaProgressScrubHost(
      progress: clampedProgress,
      enabled: enabled,
      height: height,
      dragging: dragging,
      onTapSeek: onTapSeek,
      onDragStart: onDragStart,
      onDragUpdate: onDragUpdate,
      onDragEnd: onDragEnd,
      builder: (context, isDragging) {
        final trackHeight = isDragging ? _draggingTrackHeight : _trackHeight;
        final thumbHeight = isDragging ? _draggingThumbHeight : _thumbHeight;

        return LayoutBuilder(
          builder: (context, constraints) {
            final trackWidth = constraints.maxWidth > 0
                ? constraints.maxWidth
                : 1.0;

            final maxThumbLeft = (trackWidth - _thumbWidth).clamp(
              0.0,
              trackWidth,
            );
            final thumbLeft = (trackWidth * clampedProgress - _thumbWidth / 2)
                .clamp(0.0, maxThumbLeft);
            final thumbRight = thumbLeft + _thumbWidth;

            // 左侧已播轨道：严格止于刻度左侧间隙之前，避免与底轨叠色。
            final activeWidth = showThumb
                ? (thumbLeft - _thumbGap).clamp(0.0, trackWidth)
                : (trackWidth * clampedProgress).clamp(0.0, trackWidth);
            // 右侧未播与缓冲轨道：严格从刻度右侧间隙之后开始绘制，不穿过刻度下方。
            final inactiveLeft = showThumb
                ? (thumbRight + _thumbGap).clamp(0.0, trackWidth)
                : 0.0;
            final inactiveWidth = (trackWidth - inactiveLeft).clamp(
              0.0,
              trackWidth,
            );
            final bufferedEnd = trackWidth * clampedBuffered;
            final bufferedRightWidth = bufferedColor == null
                ? 0.0
                : (bufferedEnd - inactiveLeft).clamp(0.0, inactiveWidth);

            return Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                if (inactiveWidth > 0)
                  Positioned(
                    left: inactiveLeft,
                    right: 0,
                    child: AnimatedContainer(
                      duration: transitionDuration,
                      curve: Motion.expressiveFastEffectsCurve,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: inactiveColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (bufferedRightWidth > 0 && bufferedColor != null)
                  Positioned(
                    left: inactiveLeft,
                    width: bufferedRightWidth,
                    child: AnimatedContainer(
                      duration: transitionDuration,
                      curve: Motion.expressiveFastEffectsCurve,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: bufferedColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (activeWidth > 0)
                  Positioned(
                    left: 0,
                    width: activeWidth,
                    child: AnimatedContainer(
                      duration: transitionDuration,
                      curve: Motion.expressiveFastEffectsCurve,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: activeColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                  ),
                if (showThumb && inactiveWidth >= 10)
                  Positioned(
                    right: 2,
                    child: Container(
                      width: _stopIndicatorSize,
                      height: _stopIndicatorSize,
                      decoration: BoxDecoration(
                        color: stopColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                if (showThumb)
                  Positioned(
                    left: thumbLeft,
                    width: _thumbWidth,
                    child: AnimatedContainer(
                      duration: transitionDuration,
                      curve: Motion.expressiveFastEffectsCurve,
                      height: thumbHeight,
                      decoration: BoxDecoration(
                        color: thumbColor,
                        borderRadius: BorderRadius.circular(_thumbWidth / 2),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
