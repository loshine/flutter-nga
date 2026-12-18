import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';

/// 格式化音频时长（不足 1 小时为 `MM:SS`，满 1 小时为 `H:MM:SS`）。
String formatAudioDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
}

/// 从音频 URL 中提取紧凑可读标题，优先取 `filename` 查询参数，其次路径文件名。
String extractAudioDisplayTitle(String url, {required bool isExternal}) {
  final extracted = extractAttachmentFileNameFromUrl(url);
  if (extracted.isNotEmpty) return extracted;
  return isExternal ? '站外音频' : '音频';
}

bool _hasProviderScope(BuildContext context) {
  try {
    ProviderScope.containerOf(context, listen: false);
    return true;
  } on StateError {
    return false;
  }
}

/// 帖子楼层内的紧凑型内联音频播放卡片。
///
/// 随 [AppDesignStyleScope] 自动切换 Material You 与 Apple (iOS) 视觉风格。
/// 播放状态由全局 [inlineAudioPlayerProvider] 托管：
/// - 多个音频互斥播放，切换播放自动停止前一个音频；
/// - 列表滚动回收 Widget 或帖子翻页时状态保留，播放不中断；
/// - 始终提供「更多」菜单（下载 / 使用外部浏览器打开），应对站外防盗链或平台不支持格式兜底。
class NgaAudioCard extends StatelessWidget {
  const NgaAudioCard({
    super.key,
    required this.url,
    this.isExternal = false,
    this.onDownload,
    this.onOpenExternal,
  });

  final String url;
  final bool isExternal;

  /// 自定义下载处理（默认走 `ResourceRepository.downloadAttachment`，测试时可注入）。
  final AttachmentDownloadHandler? onDownload;

  /// 自定义外部打开处理（默认走 `openInExternalBrowser`，测试时可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = url.trim();
    if (!_hasProviderScope(context)) {
      return _AudioCardView(
        url: trimmedUrl,
        title: extractAudioDisplayTitle(trimmedUrl, isExternal: isExternal),
        isExternal: isExternal,
        status: InlineAudioPlaybackStatus.idle,
        errorMessage: null,
        interactiveTimeline: false,
        onTogglePlayPause: null,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
      );
    }
    return _InteractiveNgaAudioCard(
      url: trimmedUrl,
      isExternal: isExternal,
      onDownload: onDownload,
      onOpenExternal: onOpenExternal,
    );
  }
}

class _InteractiveNgaAudioCard extends ConsumerStatefulWidget {
  const _InteractiveNgaAudioCard({
    required this.url,
    required this.isExternal,
    this.onDownload,
    this.onOpenExternal,
  });

  final String url;
  final bool isExternal;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  ConsumerState<_InteractiveNgaAudioCard> createState() =>
      _InteractiveNgaAudioCardState();
}

class _InteractiveNgaAudioCardState
    extends ConsumerState<_InteractiveNgaAudioCard> {
  late String _title;

  @override
  void initState() {
    super.initState();
    _title = extractAudioDisplayTitle(
      widget.url,
      isExternal: widget.isExternal,
    );
  }

  @override
  void didUpdateWidget(covariant _InteractiveNgaAudioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.isExternal != widget.isExternal) {
      _title = extractAudioDisplayTitle(
        widget.url,
        isExternal: widget.isExternal,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 仅订阅状态与错误，进度 tick 交由内部 _AudioTimelineSection 局部刷新，避免整卡高频重建。
    final (status, errorMessage) = ref.watch(
      inlineAudioPlayerProvider.select((state) {
        if (state.activeUrl != widget.url) {
          return (InlineAudioPlaybackStatus.idle, null);
        }
        return (state.status, state.errorMessage);
      }),
    );

    final notifier = ref.read(inlineAudioPlayerProvider.notifier);
    return _AudioCardView(
      url: widget.url,
      title: _title,
      isExternal: widget.isExternal,
      status: status,
      errorMessage: errorMessage,
      interactiveTimeline: true,
      onTogglePlayPause: () => unawaited(notifier.togglePlayPause(widget.url)),
      onDownload: widget.onDownload,
      onOpenExternal: widget.onOpenExternal,
    );
  }
}

class _AudioCardView extends StatelessWidget {
  const _AudioCardView({
    required this.url,
    required this.title,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.interactiveTimeline,
    required this.onTogglePlayPause,
    required this.onDownload,
    required this.onOpenExternal,
  });

  final String url;
  final String title;
  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final bool interactiveTimeline;
  final VoidCallback? onTogglePlayPause;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);

    final isError = status == InlineAudioPlaybackStatus.error;
    final isLoading = status == InlineAudioPlaybackStatus.loading;
    final isPlaying = status == InlineAudioPlaybackStatus.playing;
    final isActive = status != InlineAudioPlaybackStatus.idle;
    final buttonTooltip = switch (status) {
      InlineAudioPlaybackStatus.playing => '暂停音频',
      InlineAudioPlaybackStatus.loading => '取消加载',
      InlineAudioPlaybackStatus.error => '重试播放',
      InlineAudioPlaybackStatus.paused => '继续播放',
      InlineAudioPlaybackStatus.completed => '重新播放',
      InlineAudioPlaybackStatus.idle => '播放音频',
    };

    final Color surfaceColor;
    final Color borderColor;
    final double borderWidth;
    final double radius;
    final EdgeInsetsGeometry padding;
    final List<BoxShadow>? shadows;
    final Color titleColor;
    final Color secondaryTextColor;

    if (isApple) {
      surfaceColor = isError
          ? colorScheme.errorContainer.withValues(alpha: isDark ? 0.35 : 0.65)
          : (isDark
                ? const Color(0xFF2C2C2E)
                : Colors.white.withValues(alpha: 0.88));
      borderColor = isError
          ? colorScheme.error.withValues(alpha: 0.35)
          : (highContrast
                ? colorScheme.outline
                : isDark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.08));
      borderWidth = highContrast ? 1 : 0.6;
      radius = 16;
      padding = const EdgeInsets.fromLTRB(12, 10, 8, 10);
      shadows = isDark || highContrast
          ? null
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ];
      titleColor = isError ? colorScheme.error : colorScheme.onSurface;
      secondaryTextColor = isError
          ? colorScheme.error
          : (isDark
                ? Colors.white.withValues(alpha: 0.6)
                : Colors.black.withValues(alpha: 0.52));
    } else {
      surfaceColor = isError
          ? colorScheme.errorContainer.withValues(alpha: 0.72)
          : isActive
          ? Color.alphaBlend(
              colorScheme.primaryContainer.withValues(
                alpha: isDark ? 0.28 : 0.45,
              ),
              colorScheme.surfaceContainerHighest,
            )
          : colorScheme.surfaceContainerHighest;
      borderColor = isError
          ? colorScheme.error.withValues(alpha: 0.55)
          : isActive
          ? colorScheme.primary.withValues(alpha: 0.55)
          : colorScheme.outlineVariant;
      borderWidth = isActive || isError ? 1.4 : 1.0;
      radius = 14;
      padding = const EdgeInsets.fromLTRB(10, 8, 6, 8);
      shadows = isDark
          ? null
          : [
              BoxShadow(
                color: colorScheme.shadow.withValues(alpha: 0.06),
                blurRadius: 6,
                offset: const Offset(0, 1.5),
              ),
            ];
      titleColor = isError
          ? colorScheme.onErrorContainer
          : colorScheme.onSurface;
      secondaryTextColor = isError
          ? colorScheme.onErrorContainer
          : colorScheme.onSurfaceVariant;
    }

    final playButton = isApple
        ? _ApplePlayPauseButton(
            isLoading: isLoading,
            isPlaying: isPlaying,
            isError: isError,
            tooltip: buttonTooltip,
            onPressed: onTogglePlayPause,
          )
        : _MaterialPlayPauseButton(
            isLoading: isLoading,
            isPlaying: isPlaying,
            isError: isError,
            tooltip: buttonTooltip,
            onPressed: onTogglePlayPause,
          );

    final contentRow = Padding(
      padding: padding,
      child: Row(
        children: [
          playButton,
          SizedBox(width: isApple ? 12 : 10),
          Expanded(
            child: interactiveTimeline
                ? _InteractiveAudioTimeline(
                    url: url,
                    title: title,
                    isExternal: isExternal,
                    status: status,
                    errorMessage: errorMessage,
                    titleColor: titleColor,
                    secondaryTextColor: secondaryTextColor,
                  )
                : _AudioTimelineView(
                    title: title,
                    isExternal: isExternal,
                    status: status,
                    errorMessage: errorMessage,
                    position: Duration.zero,
                    duration: Duration.zero,
                    draggingMs: null,
                    titleColor: titleColor,
                    secondaryTextColor: secondaryTextColor,
                    onDragChanged: null,
                    onDragEnd: null,
                  ),
          ),
          SizedBox(width: isApple ? 4 : 2),
          AttachmentMoreMenuButton(
            url: url,
            fileName: title,
            onDownload: onDownload,
            onOpenExternal: onOpenExternal,
            iconColor: isError ? colorScheme.error : secondaryTextColor,
          ),
        ],
      ),
    );

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor, width: borderWidth),
              boxShadow: shadows,
            ),
            child: isApple
                ? contentRow
                : Material(type: MaterialType.transparency, child: contentRow),
          ),
        ),
      ),
    );
  }
}

class _InteractiveAudioTimeline extends ConsumerStatefulWidget {
  const _InteractiveAudioTimeline({
    required this.url,
    required this.title,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.titleColor,
    required this.secondaryTextColor,
  });

  final String url;
  final String title;
  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final Color titleColor;
  final Color secondaryTextColor;

  @override
  ConsumerState<_InteractiveAudioTimeline> createState() =>
      _InteractiveAudioTimelineState();
}

class _InteractiveAudioTimelineState
    extends ConsumerState<_InteractiveAudioTimeline> {
  double? _draggingMs;

  @override
  void didUpdateWidget(covariant _InteractiveAudioTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        (widget.status != InlineAudioPlaybackStatus.playing &&
            widget.status != InlineAudioPlaybackStatus.paused &&
            widget.status != InlineAudioPlaybackStatus.completed)) {
      _draggingMs = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final (position, duration) = ref.watch(
      inlineAudioPlayerProvider.select((state) {
        if (state.activeUrl != widget.url) {
          return (Duration.zero, Duration.zero);
        }
        return (
          _draggingMs != null ? Duration.zero : state.position,
          state.duration,
        );
      }),
    );

    final notifier = ref.read(inlineAudioPlayerProvider.notifier);
    return _AudioTimelineView(
      title: widget.title,
      isExternal: widget.isExternal,
      status: widget.status,
      errorMessage: widget.errorMessage,
      position: position,
      duration: duration,
      draggingMs: _draggingMs,
      titleColor: widget.titleColor,
      secondaryTextColor: widget.secondaryTextColor,
      onDragChanged: (value) => setState(() => _draggingMs = value),
      onDragEnd: (value) {
        setState(() => _draggingMs = null);
        unawaited(
          notifier.seek(widget.url, Duration(milliseconds: value.round())),
        );
      },
    );
  }
}

class _AudioTimelineView extends StatelessWidget {
  const _AudioTimelineView({
    required this.title,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.position,
    required this.duration,
    required this.draggingMs,
    required this.titleColor,
    required this.secondaryTextColor,
    required this.onDragChanged,
    required this.onDragEnd,
  });

  final String title;
  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final Duration position;
  final Duration duration;
  final double? draggingMs;
  final Color titleColor;
  final Color secondaryTextColor;
  final ValueChanged<double>? onDragChanged;
  final ValueChanged<double>? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final isDark = theme.brightness == Brightness.dark;
    final isError = status == InlineAudioPlaybackStatus.error;

    final durationMs = duration.inMilliseconds;
    final canSeek =
        onDragChanged != null &&
        onDragEnd != null &&
        durationMs > 0 &&
        (status == InlineAudioPlaybackStatus.playing ||
            status == InlineAudioPlaybackStatus.paused ||
            status == InlineAudioPlaybackStatus.completed);
    final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final effectiveMs = (draggingMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final displayPosition = Duration(milliseconds: effectiveMs.round());

    final sourceLabel = isExternal ? '站外音频' : '站内音频';
    final timeLabel = switch (status) {
      InlineAudioPlaybackStatus.loading => '加载中…',
      InlineAudioPlaybackStatus.playing ||
      InlineAudioPlaybackStatus.paused ||
      InlineAudioPlaybackStatus.completed =>
        durationMs > 0
            ? '${formatAudioDuration(displayPosition)} / ${formatAudioDuration(duration)}'
            : formatAudioDuration(displayPosition),
      InlineAudioPlaybackStatus.error => sourceLabel,
      InlineAudioPlaybackStatus.idle => sourceLabel,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  letterSpacing: isApple ? -0.2 : null,
                  color: titleColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              timeLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: secondaryTextColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SizedBox(height: isApple ? 6 : 2),
        if (isError)
          Text(
            errorMessage ?? '无法播放，可尝试外部打开',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
              letterSpacing: isApple ? -0.1 : null,
            ),
          )
        else if (isApple)
          _AppleCapsuleScrubber(
            progress: durationMs > 0
                ? (effectiveMs / maxMs).clamp(0.0, 1.0)
                : 0.0,
            enabled: canSeek,
            activeColor: colorScheme.primary,
            trackColor: isDark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.black.withValues(alpha: 0.12),
            onChanged: canSeek
                ? (ratio) => onDragChanged?.call(ratio * maxMs)
                : null,
            onChangeEnd: canSeek
                ? (ratio) => onDragEnd?.call(ratio * maxMs)
                : null,
          )
        else
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              trackShape: const _FlushSliderTrackShape(),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: canSeek ? 5.5 : 0,
                disabledThumbRadius: 0,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              activeTrackColor: colorScheme.primary,
              inactiveTrackColor: colorScheme.onSurfaceVariant.withValues(
                alpha: 0.24,
              ),
              disabledActiveTrackColor: colorScheme.primary.withValues(
                alpha: 0.55,
              ),
              disabledInactiveTrackColor: colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.2),
            ),
            child: SizedBox(
              height: 24,
              child: Slider(
                value: durationMs > 0 ? effectiveMs : 0,
                max: maxMs,
                onChanged: canSeek ? onDragChanged : null,
                onChangeEnd: canSeek ? onDragEnd : null,
              ),
            ),
          ),
      ],
    );
  }
}

class _ApplePlayPauseButton extends StatefulWidget {
  const _ApplePlayPauseButton({
    required this.isLoading,
    required this.isPlaying,
    required this.isError,
    required this.tooltip,
    required this.onPressed,
  });

  final bool isLoading;
  final bool isPlaying;
  final bool isError;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  State<_ApplePlayPauseButton> createState() => _ApplePlayPauseButtonState();
}

class _ApplePlayPauseButtonState extends State<_ApplePlayPauseButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fillColor = widget.isError ? colorScheme.error : colorScheme.primary;
    final iconColor = widget.isError
        ? colorScheme.onError
        : colorScheme.onPrimary;

    final Widget icon;
    if (widget.isLoading) {
      icon = AppActivityIndicator(radius: 9, color: iconColor);
    } else if (widget.isPlaying) {
      icon = Icon(CupertinoIcons.pause_fill, size: 17, color: iconColor);
    } else if (widget.isError) {
      icon = Icon(CupertinoIcons.arrow_clockwise, size: 17, color: iconColor);
    } else {
      icon = Padding(
        padding: const EdgeInsets.only(left: 2),
        child: Icon(CupertinoIcons.play_fill, size: 17, color: iconColor),
      );
    }

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          onTapDown: widget.onPressed == null
              ? null
              : (_) => setState(() => _pressed = true),
          onTapUp: widget.onPressed == null
              ? null
              : (_) => setState(() => _pressed = false),
          onTapCancel: widget.onPressed == null
              ? null
              : () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.9 : 1.0,
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOut,
            child: AnimatedOpacity(
              opacity: _pressed ? 0.78 : 1.0,
              duration: const Duration(milliseconds: 110),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fillColor,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(
                  dimension: 36,
                  child: Center(child: icon),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Apple 风格细胶囊进度条：常规 4px 细轨，拖动时平滑增粗至 6px，支持点按与拖动。
class _AppleCapsuleScrubber extends StatefulWidget {
  const _AppleCapsuleScrubber({
    required this.progress,
    required this.enabled,
    required this.activeColor,
    required this.trackColor,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double progress;
  final bool enabled;
  final Color activeColor;
  final Color trackColor;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<_AppleCapsuleScrubber> createState() => _AppleCapsuleScrubberState();
}

class _AppleCapsuleScrubberState extends State<_AppleCapsuleScrubber> {
  bool _dragging = false;
  double? _lastRatio;

  double _ratioFromLocalDx(double dx) {
    final width = (context.findRenderObject() as RenderBox?)?.size.width ?? 0;
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final trackHeight = _dragging ? 6.0 : 4.0;
    final clamped = widget.progress.clamp(0.0, 1.0);
    final radius = BorderRadius.circular(trackHeight / 2);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.enabled
          ? (details) {
              final ratio = _ratioFromLocalDx(details.localPosition.dx);
              widget.onChanged?.call(ratio);
              widget.onChangeEnd?.call(ratio);
            }
          : null,
      onHorizontalDragStart: widget.enabled
          ? (details) {
              final ratio = _ratioFromLocalDx(details.localPosition.dx);
              _lastRatio = ratio;
              setState(() => _dragging = true);
              widget.onChanged?.call(ratio);
            }
          : null,
      onHorizontalDragUpdate: widget.enabled
          ? (details) {
              final ratio = _ratioFromLocalDx(details.localPosition.dx);
              _lastRatio = ratio;
              widget.onChanged?.call(ratio);
            }
          : null,
      onHorizontalDragEnd: widget.enabled
          ? (_) {
              final ratio = _lastRatio ?? clamped;
              _lastRatio = null;
              setState(() => _dragging = false);
              widget.onChangeEnd?.call(ratio);
            }
          : null,
      onHorizontalDragCancel: widget.enabled
          ? () {
              _lastRatio = null;
              setState(() => _dragging = false);
            }
          : null,
      child: SizedBox(
        height: 20,
        width: double.infinity,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            height: trackHeight,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.trackColor,
                    borderRadius: radius,
                  ),
                ),
                if (clamped > 0)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: clamped,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          borderRadius: radius,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MaterialPlayPauseButton extends StatelessWidget {
  const _MaterialPlayPauseButton({
    required this.isLoading,
    required this.isPlaying,
    required this.isError,
    required this.tooltip,
    required this.onPressed,
  });

  final bool isLoading;
  final bool isPlaying;
  final bool isError;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = isError ? colorScheme.error : colorScheme.primary;
    final foreground = isError ? colorScheme.onError : colorScheme.onPrimary;

    final Widget icon;
    if (isLoading) {
      icon = AppActivityIndicator(radius: 9, strokeWidth: 2, color: foreground);
    } else if (isPlaying) {
      icon = Icon(Icons.pause_rounded, size: 22, color: foreground);
    } else if (isError) {
      icon = Icon(Icons.refresh_rounded, size: 20, color: foreground);
    } else {
      icon = Icon(Icons.play_arrow_rounded, size: 22, color: foreground);
    }

    return Tooltip(
      message: tooltip,
      child: DecoratedBox(
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(dimension: 40, child: Center(child: icon)),
          ),
        ),
      ),
    );
  }
}

/// 去掉 M3 [Slider] 默认左右缩进，使进度轨道与上方标题和时间戳边缘对齐。
class _FlushSliderTrackShape extends RoundedRectSliderTrackShape {
  const _FlushSliderTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 3;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}
