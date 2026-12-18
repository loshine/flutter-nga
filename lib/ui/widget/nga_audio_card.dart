import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';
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

    if (isApple) {
      return _AppleAudioCardView(
        url: url,
        title: title,
        isExternal: isExternal,
        status: status,
        errorMessage: errorMessage,
        buttonTooltip: buttonTooltip,
        interactiveTimeline: interactiveTimeline,
        onTogglePlayPause: onTogglePlayPause,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
      );
    }

    final surfaceColor = isError
        ? colorScheme.errorContainer.withValues(alpha: 0.72)
        : isActive
        ? Color.alphaBlend(
            colorScheme.primaryContainer.withValues(
              alpha: isDark ? 0.28 : 0.45,
            ),
            colorScheme.surfaceContainerHighest,
          )
        : colorScheme.surfaceContainerHighest;
    final borderColor = isError
        ? colorScheme.error.withValues(alpha: 0.55)
        : isActive
        ? colorScheme.primary.withValues(alpha: 0.55)
        : colorScheme.outlineVariant;
    final borderWidth = isActive || isError ? 1.4 : 1.0;
    final shadows = isDark
        ? null
        : [
            BoxShadow(
              color: colorScheme.shadow.withValues(alpha: 0.06),
              blurRadius: 6,
              offset: const Offset(0, 1.5),
            ),
          ];
    final titleColor = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onSurface;
    final secondaryTextColor = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onSurfaceVariant;

    final contentRow = Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      child: Row(
        children: [
          _MaterialPlayPauseButton(
            isLoading: isLoading,
            isPlaying: isPlaying,
            isError: isError,
            tooltip: buttonTooltip,
            onPressed: onTogglePlayPause,
          ),
          const SizedBox(width: 10),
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
          const SizedBox(width: 2),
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
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor, width: borderWidth),
              boxShadow: shadows,
            ),
            child: Material(type: MaterialType.transparency, child: contentRow),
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
        const SizedBox(height: 2),
        if (isError)
          Text(
            errorMessage ?? '无法播放，可尝试外部打开',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
            ),
          )
        else
          MaterialExpressiveProgressSlider(
            key: const Key('nga_audio_material_progress_slider'),
            progress: durationMs > 0
                ? (effectiveMs / maxMs).clamp(0.0, 1.0)
                : 0.0,
            activeColor: canSeek
                ? colorScheme.primary
                : colorScheme.primary.withValues(alpha: 0.55),
            inactiveColor: colorScheme.onSurfaceVariant.withValues(
              alpha: canSeek ? 0.22 : 0.18,
            ),
            thumbColor: colorScheme.primary,
            stopIndicatorColor: colorScheme.primary.withValues(alpha: 0.72),
            showThumb: canSeek,
            enabled: canSeek,
            onTapSeek: canSeek
                ? (ratio) {
                    final ms = ratio * maxMs;
                    onDragChanged?.call(ms);
                    onDragEnd?.call(ms);
                  }
                : null,
            onDragStart: canSeek
                ? (ratio) => onDragChanged?.call(ratio * maxMs)
                : null,
            onDragUpdate: canSeek
                ? (ratio) => onDragChanged?.call(ratio * maxMs)
                : null,
            onDragEnd: canSeek
                ? (ratio) => onDragEnd?.call(ratio * maxMs)
                : null,
          ),
      ],
    );
  }
}

/// Apple (iOS Safari 原生 `<audio>` / QuickLook) 风格紧凑音频卡片（高度约 66px）：
/// - 外壳使用干净的 iOS 分组实色表面（浅色 `#F2F2F7` / 深色 `#242426` + `0.5px` 极细边框）；
/// - 第一行：小号波形/音符图标 + 文件名 + 柔和圆底 `⋯` 按钮；
/// - 第二行：无底框纯色 SF Symbol 播放/暂停钮 + 左侧当前时间 + Apple 胶囊进度条 + 右侧总时长（错误态展示提示与重试钮）。
class _AppleAudioCardView extends StatelessWidget {
  const _AppleAudioCardView({
    required this.url,
    required this.title,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.buttonTooltip,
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
  final String buttonTooltip;
  final bool interactiveTimeline;
  final VoidCallback? onTogglePlayPause;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final isError = status == InlineAudioPlaybackStatus.error;
    final isPlaying = status == InlineAudioPlaybackStatus.playing;
    final isLoading = status == InlineAudioPlaybackStatus.loading;

    final appleRed = isDark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
    final primaryLabel = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final secondaryLabel = isDark
        ? Colors.white.withValues(alpha: 0.56)
        : const Color(0xFF3C3C43).withValues(alpha: 0.62);

    final surfaceColor = isError
        ? (isDark ? const Color(0xFF331D1F) : const Color(0xFFFFF1F0))
        : (isDark ? const Color(0xFF242426) : const Color(0xFFF2F2F7));
    final borderColor = isError
        ? appleRed.withValues(alpha: isDark ? 0.36 : 0.24)
        : (highContrast
              ? colorScheme.outline
              : isDark
              ? Colors.white.withValues(alpha: 0.10)
              : Colors.black.withValues(alpha: 0.06));

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DecoratedBox(
            key: const Key('nga_audio_apple_surface'),
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: borderColor,
                width: highContrast ? 1.0 : 0.5,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 第一行：精简图标 + 标题 + 圆底更多按钮
                  Row(
                    children: [
                      Icon(
                        isError
                            ? CupertinoIcons.exclamationmark_triangle_fill
                            : (isPlaying
                                  ? CupertinoIcons.waveform
                                  : CupertinoIcons.music_note),
                        size: 14,
                        color: isError
                            ? appleRed
                            : (isPlaying
                                  ? colorScheme.primary
                                  : secondaryLabel),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            height: 1.2,
                            color: isError ? appleRed : primaryLabel,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.white : Colors.black)
                              .withValues(alpha: isDark ? 0.10 : 0.055),
                          shape: BoxShape.circle,
                        ),
                        child: AttachmentMoreMenuButton(
                          url: url,
                          fileName: title,
                          onDownload: onDownload,
                          onOpenExternal: onOpenExternal,
                          iconColor: isError ? appleRed : secondaryLabel,
                          iconSize: 15,
                          buttonSize: 26,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // 第二行：iOS Safari 风格单行音频条（仅此处订阅高频进度更新）
                  if (interactiveTimeline)
                    _InteractiveAppleAudioBody(
                      url: url,
                      isExternal: isExternal,
                      status: status,
                      errorMessage: errorMessage,
                      isLoading: isLoading,
                      isPlaying: isPlaying,
                      isError: isError,
                      buttonTooltip: buttonTooltip,
                      primaryLabel: primaryLabel,
                      secondaryLabel: secondaryLabel,
                      appleRed: appleRed,
                      onTogglePlayPause: onTogglePlayPause,
                    )
                  else
                    _AppleAudioBodyView(
                      isExternal: isExternal,
                      status: status,
                      errorMessage: errorMessage,
                      isLoading: isLoading,
                      isPlaying: isPlaying,
                      isError: isError,
                      buttonTooltip: buttonTooltip,
                      position: Duration.zero,
                      duration: Duration.zero,
                      draggingMs: null,
                      primaryLabel: primaryLabel,
                      secondaryLabel: secondaryLabel,
                      appleRed: appleRed,
                      onTogglePlayPause: onTogglePlayPause,
                      onDragChanged: null,
                      onDragEnd: null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InteractiveAppleAudioBody extends ConsumerStatefulWidget {
  const _InteractiveAppleAudioBody({
    required this.url,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.isLoading,
    required this.isPlaying,
    required this.isError,
    required this.buttonTooltip,
    required this.primaryLabel,
    required this.secondaryLabel,
    required this.appleRed,
    required this.onTogglePlayPause,
  });

  final String url;
  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final bool isLoading;
  final bool isPlaying;
  final bool isError;
  final String buttonTooltip;
  final Color primaryLabel;
  final Color secondaryLabel;
  final Color appleRed;
  final VoidCallback? onTogglePlayPause;

  @override
  ConsumerState<_InteractiveAppleAudioBody> createState() =>
      _InteractiveAppleAudioBodyState();
}

class _InteractiveAppleAudioBodyState
    extends ConsumerState<_InteractiveAppleAudioBody> {
  double? _draggingMs;

  @override
  void didUpdateWidget(covariant _InteractiveAppleAudioBody oldWidget) {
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
    return _AppleAudioBodyView(
      isExternal: widget.isExternal,
      status: widget.status,
      errorMessage: widget.errorMessage,
      isLoading: widget.isLoading,
      isPlaying: widget.isPlaying,
      isError: widget.isError,
      buttonTooltip: widget.buttonTooltip,
      position: position,
      duration: duration,
      draggingMs: _draggingMs,
      primaryLabel: widget.primaryLabel,
      secondaryLabel: widget.secondaryLabel,
      appleRed: widget.appleRed,
      onTogglePlayPause: widget.onTogglePlayPause,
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

class _AppleAudioBodyView extends StatelessWidget {
  const _AppleAudioBodyView({
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.isLoading,
    required this.isPlaying,
    required this.isError,
    required this.buttonTooltip,
    required this.position,
    required this.duration,
    required this.draggingMs,
    required this.primaryLabel,
    required this.secondaryLabel,
    required this.appleRed,
    required this.onTogglePlayPause,
    required this.onDragChanged,
    required this.onDragEnd,
  });

  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final bool isLoading;
  final bool isPlaying;
  final bool isError;
  final String buttonTooltip;
  final Duration position;
  final Duration duration;
  final double? draggingMs;
  final Color primaryLabel;
  final Color secondaryLabel;
  final Color appleRed;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<double>? onDragChanged;
  final ValueChanged<double>? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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

    final leftTime = canSeek ? formatAudioDuration(displayPosition) : '00:00';
    final rightLabel = switch (status) {
      InlineAudioPlaybackStatus.loading => '加载中…',
      _ when durationMs > 0 => formatAudioDuration(duration),
      _ => isExternal ? '站外' : '站内',
    };

    final timeStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: secondaryLabel,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final Widget primaryIcon;
    if (isLoading) {
      primaryIcon = AppActivityIndicator(radius: 8.5, color: primaryLabel);
    } else if (isPlaying) {
      primaryIcon = Icon(
        CupertinoIcons.pause_fill,
        size: 18,
        color: primaryLabel,
      );
    } else if (isError) {
      primaryIcon = Icon(
        CupertinoIcons.arrow_clockwise,
        size: 17,
        color: appleRed,
      );
    } else {
      primaryIcon = Padding(
        padding: const EdgeInsets.only(left: 1.5),
        child: Icon(CupertinoIcons.play_fill, size: 18, color: primaryLabel),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Row(
        key: const Key('nga_audio_apple_control_row'),
        children: [
          _AppleTransportButton(
            tooltip: buttonTooltip,
            size: 28,
            onPressed: onTogglePlayPause,
            child: primaryIcon,
          ),
          const SizedBox(width: 6),
          if (isError)
            Expanded(
              child: Text(
                errorMessage ?? '无法播放，可尝试外部打开',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: -0.1,
                  color: appleRed,
                ),
              ),
            )
          else ...[
            Text(leftTime, style: timeStyle),
            const SizedBox(width: 8),
            Expanded(
              child: _AppleCapsuleScrubber(
                progress: durationMs > 0
                    ? (effectiveMs / maxMs).clamp(0.0, 1.0)
                    : 0.0,
                enabled: canSeek,
                activeColor: isDark
                    ? Colors.white.withValues(alpha: 0.78)
                    : const Color(0xFF1C1C1E).withValues(alpha: 0.56),
                draggingActiveColor: isDark
                    ? Colors.white
                    : const Color(0xFF1C1C1E).withValues(alpha: 0.88),
                trackColor: isDark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.black.withValues(alpha: 0.10),
                onChanged: canSeek
                    ? (ratio) => onDragChanged?.call(ratio * maxMs)
                    : null,
                onChangeEnd: canSeek
                    ? (ratio) => onDragEnd?.call(ratio * maxMs)
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Text(rightLabel, style: timeStyle),
          ],
        ],
      ),
    );
  }
}

class _AppleTransportButton extends StatefulWidget {
  const _AppleTransportButton({
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.size = 28,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final double size;

  @override
  State<_AppleTransportButton> createState() => _AppleTransportButtonState();
}

class _AppleTransportButtonState extends State<_AppleTransportButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: SizedBox.square(
            dimension: widget.size,
            child: Center(
              child: AnimatedScale(
                scale: _pressed ? 0.84 : 1.0,
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOut,
                child: AnimatedOpacity(
                  opacity: _pressed ? 0.58 : 1.0,
                  duration: const Duration(milliseconds: 110),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Apple 风格胶囊进度条：常规 5px 柔润胶囊，拖动时平滑增粗至 8px 并提亮填充色。
class _AppleCapsuleScrubber extends StatefulWidget {
  const _AppleCapsuleScrubber({
    required this.progress,
    required this.enabled,
    required this.activeColor,
    required this.draggingActiveColor,
    required this.trackColor,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double progress;
  final bool enabled;
  final Color activeColor;
  final Color draggingActiveColor;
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
    final trackHeight = _dragging ? 8.0 : 5.0;
    final clamped = widget.progress.clamp(0.0, 1.0);
    final fillColor = _dragging
        ? widget.draggingActiveColor
        : widget.activeColor;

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
        height: 22,
        width: double.infinity,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: trackHeight,
            width: double.infinity,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: widget.trackColor),
                  if (clamped > 0)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: clamped,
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

    return MaterialExpressiveMorphButton(
      surfaceKey: const Key('nga_audio_material_play_button_surface'),
      tooltip: tooltip,
      size: 40,
      borderRadius: isPlaying ? 12 : 20,
      backgroundColor: background,
      foregroundColor: foreground,
      onTap: onPressed,
      child: icon,
    );
  }
}
