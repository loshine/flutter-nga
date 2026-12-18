import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';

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
  final fallback = isExternal ? '站外音频' : '音频';
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return fallback;

  final queryName = _decodeSegment(uri.queryParameters['filename']);
  if (queryName.isNotEmpty) return queryName;

  for (final segment in uri.pathSegments.reversed) {
    final decoded = _decodeSegment(segment);
    if (decoded.isNotEmpty) return decoded;
  }
  return fallback;
}

String _decodeSegment(String? raw) {
  if (raw == null) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  try {
    return Uri.decodeComponent(trimmed).trim();
  } catch (_) {
    return trimmed;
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
    this.designStyleOverride,
    this.previewStateOverride,
  });

  final String url;
  final bool isExternal;

  /// 自定义下载处理（默认走 `ResourceRepository.downloadAttachment`，测试时可注入）。
  final AttachmentDownloadHandler? onDownload;

  /// 自定义外部打开处理（默认走 `openInExternalBrowser`，测试时可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  /// 强制指定卡片设计风格（缺省时跟随 [AppDesignStyleScope]）。
  final AppDesignStyle? designStyleOverride;

  /// 样式预览/测试用的静态状态覆盖；传入后不订阅全局播放器，直接渲染对应态。
  final InlineAudioPlayerState? previewStateOverride;

  @override
  Widget build(BuildContext context) {
    final style = designStyleOverride ?? context.designStyle;

    if (previewStateOverride != null) {
      return _buildCardForStyle(
        style: style,
        url: url.trim(),
        isExternal: isExternal,
        playbackState: previewStateOverride!,
        draggingMs: null,
        onTogglePlayPause: () {},
        onDragChanged: null,
        onDragEnd: null,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
        designStyleOverride: designStyleOverride,
      );
    }

    final hasProviderScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasProviderScope) {
      return _buildCardForStyle(
        style: style,
        url: url.trim(),
        isExternal: isExternal,
        playbackState: const InlineAudioPlayerState.idle(),
        draggingMs: null,
        onTogglePlayPause: null,
        onDragChanged: null,
        onDragEnd: null,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
        designStyleOverride: designStyleOverride,
      );
    }
    return _InteractiveNgaAudioCard(
      url: url,
      isExternal: isExternal,
      onDownload: onDownload,
      onOpenExternal: onOpenExternal,
      style: style,
      designStyleOverride: designStyleOverride,
    );
  }
}

class _InteractiveNgaAudioCard extends ConsumerStatefulWidget {
  const _InteractiveNgaAudioCard({
    required this.url,
    required this.isExternal,
    required this.style,
    this.onDownload,
    this.onOpenExternal,
    this.designStyleOverride,
  });

  final String url;
  final bool isExternal;
  final AppDesignStyle style;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;
  final AppDesignStyle? designStyleOverride;

  @override
  ConsumerState<_InteractiveNgaAudioCard> createState() =>
      _InteractiveNgaAudioCardState();
}

class _InteractiveNgaAudioCardState
    extends ConsumerState<_InteractiveNgaAudioCard> {
  double? _draggingMs;

  @override
  void didUpdateWidget(covariant _InteractiveNgaAudioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _draggingMs = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trimmedUrl = widget.url.trim();
    // 仅订阅与当前卡片 URL 相关的状态，避免播放进度推送导致同页其他音频卡片重建。
    final cardState = ref.watch(
      inlineAudioPlayerProvider.select(
        (s) =>
            s.activeUrl == trimmedUrl ? s : const InlineAudioPlayerState.idle(),
      ),
    );
    final notifier = ref.read(inlineAudioPlayerProvider.notifier);

    if (cardState.status == InlineAudioPlaybackStatus.idle &&
        _draggingMs != null) {
      _draggingMs = null;
    }

    return _buildCardForStyle(
      style: widget.style,
      url: trimmedUrl,
      isExternal: widget.isExternal,
      playbackState: cardState,
      draggingMs: _draggingMs,
      onTogglePlayPause: () => unawaited(notifier.togglePlayPause(trimmedUrl)),
      onDragChanged: (value) => setState(() => _draggingMs = value),
      onDragEnd: (value) {
        setState(() => _draggingMs = null);
        unawaited(
          notifier.seek(trimmedUrl, Duration(milliseconds: value.round())),
        );
      },
      onDownload: widget.onDownload,
      onOpenExternal: widget.onOpenExternal,
      designStyleOverride: widget.designStyleOverride,
    );
  }
}

Widget _buildCardForStyle({
  required AppDesignStyle style,
  required String url,
  required bool isExternal,
  required InlineAudioPlayerState playbackState,
  required double? draggingMs,
  required VoidCallback? onTogglePlayPause,
  required ValueChanged<double>? onDragChanged,
  required ValueChanged<double>? onDragEnd,
  required AttachmentDownloadHandler? onDownload,
  required Future<bool> Function(Uri uri)? onOpenExternal,
  required AppDesignStyle? designStyleOverride,
}) {
  if (style == AppDesignStyle.apple) {
    return _AppleAudioCardView(
      url: url,
      isExternal: isExternal,
      playbackState: playbackState,
      draggingMs: draggingMs,
      onTogglePlayPause: onTogglePlayPause,
      onDragChanged: onDragChanged,
      onDragEnd: onDragEnd,
      onDownload: onDownload,
      onOpenExternal: onOpenExternal,
      designStyleOverride: designStyleOverride,
    );
  }
  return _MaterialAudioCardView(
    url: url,
    isExternal: isExternal,
    playbackState: playbackState,
    draggingMs: draggingMs,
    onTogglePlayPause: onTogglePlayPause,
    onDragChanged: onDragChanged,
    onDragEnd: onDragEnd,
    onDownload: onDownload,
    onOpenExternal: onOpenExternal,
    designStyleOverride: designStyleOverride,
  );
}

({
  bool isError,
  bool isLoading,
  bool isPlaying,
  bool isActive,
  bool canSeek,
  int durationMs,
  double maxMs,
  double effectiveMs,
  String title,
  String timeLabel,
  String buttonTooltip,
})
_resolveCardDisplay({
  required String url,
  required bool isExternal,
  required InlineAudioPlayerState playbackState,
  required double? draggingMs,
  required bool hasSeekCallbacks,
}) {
  final status = playbackState.status;
  final isError = status == InlineAudioPlaybackStatus.error;
  final isLoading = status == InlineAudioPlaybackStatus.loading;
  final isPlaying = status == InlineAudioPlaybackStatus.playing;
  final isActive = status != InlineAudioPlaybackStatus.idle;

  final durationMs = playbackState.duration.inMilliseconds;
  final canSeek =
      hasSeekCallbacks &&
      durationMs > 0 &&
      (status == InlineAudioPlaybackStatus.playing ||
          status == InlineAudioPlaybackStatus.paused ||
          status == InlineAudioPlaybackStatus.completed);
  final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
  final effectiveMs =
      (draggingMs ?? playbackState.position.inMilliseconds.toDouble()).clamp(
        0.0,
        maxMs,
      );
  final displayPosition = Duration(milliseconds: effectiveMs.round());

  final title = extractAudioDisplayTitle(url, isExternal: isExternal);
  final sourceLabel = isExternal ? '站外音频' : '站内音频';

  final timeLabel = switch (status) {
    InlineAudioPlaybackStatus.loading => '加载中…',
    InlineAudioPlaybackStatus.playing ||
    InlineAudioPlaybackStatus.paused ||
    InlineAudioPlaybackStatus.completed =>
      durationMs > 0
          ? '${formatAudioDuration(displayPosition)} / ${formatAudioDuration(playbackState.duration)}'
          : formatAudioDuration(displayPosition),
    InlineAudioPlaybackStatus.error => sourceLabel,
    InlineAudioPlaybackStatus.idle => sourceLabel,
  };

  final buttonTooltip = switch (status) {
    InlineAudioPlaybackStatus.loading => '取消加载',
    InlineAudioPlaybackStatus.playing => '暂停',
    InlineAudioPlaybackStatus.paused => '继续播放',
    InlineAudioPlaybackStatus.completed => '重新播放',
    InlineAudioPlaybackStatus.error => '重试播放',
    InlineAudioPlaybackStatus.idle => '播放音频',
  };

  return (
    isError: isError,
    isLoading: isLoading,
    isPlaying: isPlaying,
    isActive: isActive,
    canSeek: canSeek,
    durationMs: durationMs,
    maxMs: maxMs,
    effectiveMs: effectiveMs,
    title: title,
    timeLabel: timeLabel,
    buttonTooltip: buttonTooltip,
  );
}

class _MaterialAudioCardView extends StatelessWidget {
  const _MaterialAudioCardView({
    required this.url,
    required this.isExternal,
    required this.playbackState,
    required this.draggingMs,
    required this.onTogglePlayPause,
    required this.onDragChanged,
    required this.onDragEnd,
    required this.onDownload,
    required this.onOpenExternal,
    required this.designStyleOverride,
  });

  final String url;
  final bool isExternal;
  final InlineAudioPlayerState playbackState;
  final double? draggingMs;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<double>? onDragChanged;
  final ValueChanged<double>? onDragEnd;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;
  final AppDesignStyle? designStyleOverride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final info = _resolveCardDisplay(
      url: url,
      isExternal: isExternal,
      playbackState: playbackState,
      draggingMs: draggingMs,
      hasSeekCallbacks: onDragChanged != null && onDragEnd != null,
    );

    final isDark = theme.brightness == Brightness.dark;
    final containerColor = info.isError
        ? colorScheme.errorContainer.withValues(alpha: isDark ? 0.35 : 0.55)
        : info.isActive
        ? Color.alphaBlend(
            colorScheme.primaryContainer.withValues(
              alpha: isDark ? 0.32 : 0.45,
            ),
            colorScheme.surfaceContainerHighest,
          )
        : colorScheme.surfaceContainerHighest;
    final borderColor = info.isError
        ? colorScheme.error.withValues(alpha: 0.65)
        : info.isActive
        ? colorScheme.primary.withValues(alpha: 0.72)
        : colorScheme.outlineVariant;

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: containerColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: borderColor,
                width: info.isActive || info.isError ? 1.4 : 1.0,
              ),
              boxShadow: isDark
                  ? null
                  : [
                      BoxShadow(
                        color: colorScheme.shadow.withValues(alpha: 0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 1.5),
                      ),
                    ],
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                child: Row(
                  children: [
                    _MaterialPlayPauseButton(
                      isLoading: info.isLoading,
                      isPlaying: info.isPlaying,
                      isError: info.isError,
                      tooltip: info.buttonTooltip,
                      onPressed: onTogglePlayPause,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  info.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: info.isError
                                        ? colorScheme.onErrorContainer
                                        : colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                info.timeLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: info.isError
                                      ? colorScheme.onErrorContainer
                                      : colorScheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          if (info.isError)
                            Text(
                              playbackState.errorMessage ?? '无法播放，可尝试外部打开',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.error,
                              ),
                            )
                          else
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                trackShape: const _FlushSliderTrackShape(),
                                thumbShape: RoundSliderThumbShape(
                                  enabledThumbRadius: info.canSeek ? 5.5 : 0,
                                  disabledThumbRadius: 0,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12,
                                ),
                                activeTrackColor: colorScheme.primary,
                                inactiveTrackColor: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.24),
                                disabledActiveTrackColor: colorScheme.primary
                                    .withValues(alpha: 0.55),
                                disabledInactiveTrackColor: colorScheme
                                    .onSurfaceVariant
                                    .withValues(alpha: 0.2),
                              ),
                              child: SizedBox(
                                height: 24,
                                child: Slider(
                                  value: info.durationMs > 0
                                      ? info.effectiveMs
                                      : 0,
                                  max: info.maxMs,
                                  onChanged: info.canSeek
                                      ? onDragChanged
                                      : null,
                                  onChangeEnd: info.canSeek ? onDragEnd : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 2),
                    AttachmentMoreMenuButton(
                      url: url,
                      fileName: info.title,
                      onDownload: onDownload,
                      onOpenExternal: onOpenExternal,
                      designStyleOverride: designStyleOverride,
                      iconColor: info.isError
                          ? colorScheme.error
                          : colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppleAudioCardView extends StatelessWidget {
  const _AppleAudioCardView({
    required this.url,
    required this.isExternal,
    required this.playbackState,
    required this.draggingMs,
    required this.onTogglePlayPause,
    required this.onDragChanged,
    required this.onDragEnd,
    required this.onDownload,
    required this.onOpenExternal,
    required this.designStyleOverride,
  });

  final String url;
  final bool isExternal;
  final InlineAudioPlayerState playbackState;
  final double? draggingMs;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<double>? onDragChanged;
  final ValueChanged<double>? onDragEnd;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;
  final AppDesignStyle? designStyleOverride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final info = _resolveCardDisplay(
      url: url,
      isExternal: isExternal,
      playbackState: playbackState,
      draggingMs: draggingMs,
      hasSeekCallbacks: onDragChanged != null && onDragEnd != null,
    );

    final surfaceColor = info.isError
        ? colorScheme.error.withValues(alpha: isDark ? 0.16 : 0.08)
        : highContrast
        ? colorScheme.surfaceContainerHigh
        : (isDark
              ? const Color(0xFF2C2C2E)
              : Colors.white.withValues(alpha: 0.88));
    final borderColor = info.isError
        ? colorScheme.error.withValues(alpha: 0.35)
        : info.isActive
        ? colorScheme.primary.withValues(alpha: isDark ? 0.5 : 0.35)
        : (isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.black.withValues(alpha: 0.08));
    final secondaryTextColor = isDark
        ? Colors.white.withValues(alpha: 0.6)
        : Colors.black.withValues(alpha: 0.52);

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: borderColor,
                width: highContrast ? 1 : 0.6,
              ),
              boxShadow: isDark || highContrast
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  _ApplePlayPauseButton(
                    isLoading: info.isLoading,
                    isPlaying: info.isPlaying,
                    isError: info.isError,
                    tooltip: info.buttonTooltip,
                    onPressed: onTogglePlayPause,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                info.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                  color: info.isError
                                      ? colorScheme.error
                                      : colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              info.timeLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: info.isError
                                    ? colorScheme.error
                                    : secondaryTextColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (info.isError)
                          Text(
                            playbackState.errorMessage ?? '无法播放，可尝试外部打开',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.error,
                              letterSpacing: -0.1,
                            ),
                          )
                        else
                          _AppleCapsuleScrubber(
                            progress: info.durationMs > 0
                                ? (info.effectiveMs / info.maxMs).clamp(
                                    0.0,
                                    1.0,
                                  )
                                : 0.0,
                            enabled: info.canSeek,
                            activeColor: colorScheme.primary,
                            trackColor: isDark
                                ? Colors.white.withValues(alpha: 0.16)
                                : Colors.black.withValues(alpha: 0.12),
                            onChanged: info.canSeek
                                ? (ratio) =>
                                      onDragChanged?.call(ratio * info.maxMs)
                                : null,
                            onChangeEnd: info.canSeek
                                ? (ratio) => onDragEnd?.call(ratio * info.maxMs)
                                : null,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  AttachmentMoreMenuButton(
                    url: url,
                    fileName: info.title,
                    onDownload: onDownload,
                    onOpenExternal: onOpenExternal,
                    designStyleOverride:
                        designStyleOverride ?? AppDesignStyle.apple,
                    iconColor: info.isError
                        ? colorScheme.error
                        : secondaryTextColor,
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
      icon = CupertinoActivityIndicator(radius: 9, color: iconColor);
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

  double _ratioFromDx(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final trackHeight = _dragging ? 6.0 : 4.0;
        final clamped = widget.progress.clamp(0.0, 1.0);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.enabled
              ? (details) {
                  final ratio = _ratioFromDx(details.localPosition.dx, width);
                  widget.onChanged?.call(ratio);
                  widget.onChangeEnd?.call(ratio);
                }
              : null,
          onHorizontalDragStart: widget.enabled
              ? (details) {
                  final ratio = _ratioFromDx(details.localPosition.dx, width);
                  _lastRatio = ratio;
                  setState(() => _dragging = true);
                  widget.onChanged?.call(ratio);
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (details) {
                  final ratio = _ratioFromDx(details.localPosition.dx, width);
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
              child: SizedBox(
                height: trackHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOut,
                      decoration: BoxDecoration(
                        color: widget.trackColor,
                        borderRadius: BorderRadius.circular(trackHeight / 2),
                      ),
                    ),
                    if (clamped > 0)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FractionallySizedBox(
                          widthFactor: clamped,
                          heightFactor: 1,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            curve: Curves.easeOut,
                            decoration: BoxDecoration(
                              color: widget.activeColor,
                              borderRadius: BorderRadius.circular(
                                trackHeight / 2,
                              ),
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
      },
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
      icon = SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
      );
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
    final trackHeight = sliderTheme.trackHeight ?? 3.0;
    final trackLeft = offset.dx;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }
}
