import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/apple_capsule_progress_slider.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/inline_audio_dock.dart';
import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';
import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';
import 'package:flutter_nga/ui/widget/video_controls_mixin.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/native_player_service.dart';

/// 格式化音频时长（不足 1 小时为 `MM:SS`，满 1 小时为 `H:MM:SS`）。
String formatAudioDuration(Duration duration) => formatMediaDuration(duration);

/// 从音频 URL 中提取紧凑可读标题，优先取 `filename` 查询参数，其次路径文件名。
String extractAudioDisplayTitle(String url, {required bool isExternal}) {
  final extracted = extractAttachmentFileNameFromUrl(url);
  if (extracted.isNotEmpty) return extracted;
  return isExternal ? '站外音频' : '音频';
}

const _playbackErrorFallback = PlayerException.defaultPlaybackErrorMessage;

String _playButtonTooltip(InlineAudioPlaybackStatus status) => switch (status) {
  InlineAudioPlaybackStatus.playing => '暂停音频',
  InlineAudioPlaybackStatus.loading => '取消加载',
  InlineAudioPlaybackStatus.error => '重试播放',
  InlineAudioPlaybackStatus.paused => '继续播放',
  InlineAudioPlaybackStatus.completed => '重新播放',
  InlineAudioPlaybackStatus.idle => '播放音频',
};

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
    final inlineSupported = NativePlayerCacheManager.isSupportedPlatform;
    if (!inlineSupported || maybeProviderContainerOf(context) == null) {
      return _AudioCardView(
        url: trimmedUrl,
        title: extractAudioDisplayTitle(trimmedUrl, isExternal: isExternal),
        isExternal: isExternal,
        status: InlineAudioPlaybackStatus.idle,
        errorMessage: null,
        interactiveTimeline: false,
        openExternalOnly: !inlineSupported,
        onTogglePlayPause: !inlineSupported
            ? () => unawaited(
                openExternalAttachmentUrl(
                  url: trimmedUrl,
                  onOpenExternal: onOpenExternal,
                ),
              )
            : null,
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
    extends ConsumerState<_InteractiveNgaAudioCard>
    implements InlineAudioDockEntry {
  late String _title;
  InlineAudioDockController? _dock;

  @override
  String get audioUrl => widget.url;

  @override
  void initState() {
    super.initState();
    _title = extractAudioDisplayTitle(
      widget.url,
      isExternal: widget.isExternal,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dock = InlineAudioDockScope.maybeOf(context);
    if (identical(dock, _dock)) return;
    _dock?.unregister(this);
    _dock = dock?..register(this);
  }

  @override
  void dispose() {
    _dock?.unregister(this);
    super.dispose();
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
    // 仅订阅状态与错误，进度 tick 交由内部 _AudioTimelineScope 局部刷新，避免整卡高频重建。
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
      openExternalOnly: false,
      onTogglePlayPause: () {
        _dock?.markOrigin(this);
        unawaited(notifier.togglePlayPause(widget.url));
      },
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
    required this.openExternalOnly,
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
  final bool openExternalOnly;
  final VoidCallback? onTogglePlayPause;
  final AttachmentDownloadHandler? onDownload;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final buttonTooltip = openExternalOnly
        ? '外部打开音频'
        : _playButtonTooltip(status);

    if (context.isAppleStyle) {
      return _AppleAudioCardView(
        url: url,
        title: title,
        isExternal: isExternal,
        status: status,
        errorMessage: errorMessage,
        buttonTooltip: buttonTooltip,
        interactiveTimeline: interactiveTimeline,
        openExternalOnly: openExternalOnly,
        onTogglePlayPause: onTogglePlayPause,
        onDownload: onDownload,
        onOpenExternal: onOpenExternal,
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isError = status == InlineAudioPlaybackStatus.error;
    final isActive = status != InlineAudioPlaybackStatus.idle;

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
        ? colorScheme.error.withValues(alpha: isDark ? 0.36 : 0.32)
        : isActive
        ? colorScheme.primary.withValues(alpha: isDark ? 0.30 : 0.28)
        : colorScheme.outlineVariant.withValues(alpha: 0.72);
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
            status: status,
            tooltip: buttonTooltip,
            openExternalOnly: openExternalOnly,
            onPressed: onTogglePlayPause,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _AudioTimelineScope(
              url: url,
              status: status,
              interactive: interactiveTimeline,
              builder: (context, timeline) => _MaterialAudioTimelineView(
                title: title,
                isExternal: isExternal,
                status: status,
                errorMessage: errorMessage,
                openExternalOnly: openExternalOnly,
                timeline: timeline,
                titleColor: titleColor,
                secondaryTextColor: secondaryTextColor,
              ),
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
              borderRadius: BorderRadius.circular(Dimen.radiusL),
              border: Border.all(color: borderColor, width: 1.0),
            ),
            child: Material(type: MaterialType.transparency, child: contentRow),
          ),
        ),
      ),
    );
  }
}

/// 统一承载音频进度快照与寻址回调，供 Material 与 Apple 两套时间轴共享。
class _AudioTimelineSnapshot {
  const _AudioTimelineSnapshot({
    required this.canSeek,
    required this.progress,
    required this.bufferedProgress,
    required this.displayPosition,
    required this.duration,
    required this.onTapSeek,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  static const idle = _AudioTimelineSnapshot(
    canSeek: false,
    progress: 0.0,
    bufferedProgress: 0.0,
    displayPosition: Duration.zero,
    duration: Duration.zero,
    onTapSeek: null,
    onDragStart: null,
    onDragUpdate: null,
    onDragEnd: null,
  );

  final bool canSeek;
  final double progress;
  final double bufferedProgress;
  final Duration displayPosition;
  final Duration duration;
  final ValueChanged<double>? onTapSeek;
  final ValueChanged<double>? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final ValueChanged<double>? onDragEnd;

  /// “当前位置 / 总时长”，总时长未知时只有当前位置。
  String get timeLabel {
    final position = formatAudioDuration(displayPosition);
    return duration > Duration.zero
        ? '$position / ${formatAudioDuration(duration)}'
        : position;
  }
}

class _AudioTimelineScope extends StatelessWidget {
  const _AudioTimelineScope({
    required this.url,
    required this.status,
    required this.interactive,
    required this.builder,
  });

  final String url;
  final InlineAudioPlaybackStatus status;
  final bool interactive;
  final Widget Function(BuildContext context, _AudioTimelineSnapshot timeline)
  builder;

  @override
  Widget build(BuildContext context) {
    if (!interactive) {
      return builder(context, _AudioTimelineSnapshot.idle);
    }
    return _InteractiveAudioTimelineScope(
      url: url,
      status: status,
      builder: builder,
    );
  }
}

class _InteractiveAudioTimelineScope extends ConsumerStatefulWidget {
  const _InteractiveAudioTimelineScope({
    required this.url,
    required this.status,
    required this.builder,
  });

  final String url;
  final InlineAudioPlaybackStatus status;
  final Widget Function(BuildContext context, _AudioTimelineSnapshot timeline)
  builder;

  @override
  ConsumerState<_InteractiveAudioTimelineScope> createState() =>
      _InteractiveAudioTimelineScopeState();
}

class _InteractiveAudioTimelineScopeState
    extends ConsumerState<_InteractiveAudioTimelineScope> {
  double? _draggingMs;

  @override
  void didUpdateWidget(covariant _InteractiveAudioTimelineScope oldWidget) {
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
    final (position, bufferedProgress, duration, canSeek) = ref.watch(
      inlineAudioPlayerProvider.select((state) {
        if (state.activeUrl != widget.url) {
          return (Duration.zero, 0.0, Duration.zero, false);
        }
        return (
          _draggingMs != null ? Duration.zero : state.position,
          state.effectiveBufferedProgress,
          state.duration,
          state.effectiveCanSeek,
        );
      }),
    );

    final durationMs = duration.inMilliseconds;
    final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final effectiveMs = (_draggingMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final notifier = ref.read(inlineAudioPlayerProvider.notifier);

    void seekToMs(double ms) {
      if (!mounted) return;
      setState(() => _draggingMs = null);
      unawaited(notifier.seek(widget.url, Duration(milliseconds: ms.round())));
    }

    final snapshot = _AudioTimelineSnapshot(
      canSeek: canSeek,
      progress: durationMs > 0 ? (effectiveMs / maxMs).clamp(0.0, 1.0) : 0.0,
      bufferedProgress: bufferedProgress.clamp(0.0, 1.0),
      displayPosition: Duration(milliseconds: effectiveMs.round()),
      duration: duration,
      onTapSeek: canSeek ? (ratio) => seekToMs(ratio * maxMs) : null,
      onDragStart: canSeek
          ? (ratio) => setState(() => _draggingMs = ratio * maxMs)
          : null,
      onDragUpdate: canSeek
          ? (ratio) => setState(() => _draggingMs = ratio * maxMs)
          : null,
      onDragEnd: canSeek ? (ratio) => seekToMs(ratio * maxMs) : null,
    );

    return widget.builder(context, snapshot);
  }
}

class _MaterialAudioTimelineView extends StatelessWidget {
  const _MaterialAudioTimelineView({
    required this.title,
    required this.isExternal,
    required this.status,
    required this.errorMessage,
    required this.openExternalOnly,
    required this.timeline,
    required this.titleColor,
    required this.secondaryTextColor,
  });

  final String title;
  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final bool openExternalOnly;
  final _AudioTimelineSnapshot timeline;
  final Color titleColor;
  final Color secondaryTextColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isError = status == InlineAudioPlaybackStatus.error;
    final sourceLabel = isExternal ? '站外音频' : '站内音频';
    final timeLabel = switch (status) {
      InlineAudioPlaybackStatus.loading => '加载中…',
      InlineAudioPlaybackStatus.playing ||
      InlineAudioPlaybackStatus.paused ||
      InlineAudioPlaybackStatus.completed => timeline.timeLabel,
      InlineAudioPlaybackStatus.error ||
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
        if (openExternalOnly)
          Text(
            '当前平台请使用外部浏览器播放',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: secondaryTextColor,
            ),
          )
        else if (isError)
          Text(
            errorMessage ?? _playbackErrorFallback,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
            ),
          )
        else
          MaterialExpressiveProgressSlider(
            key: const Key('nga_audio_material_progress_slider'),
            progress: timeline.progress,
            buffered: timeline.bufferedProgress,
            activeColor: timeline.canSeek
                ? colorScheme.primary
                : colorScheme.primary.withValues(alpha: 0.55),
            bufferedColor: colorScheme.primary.withValues(alpha: 0.30),
            inactiveColor: colorScheme.onSurfaceVariant.withValues(
              alpha: timeline.canSeek ? 0.22 : 0.18,
            ),
            thumbColor: colorScheme.primary,
            height: 28,
            showThumb: timeline.canSeek,
            enabled: timeline.canSeek,
            onTapSeek: timeline.onTapSeek,
            onDragStart: timeline.onDragStart,
            onDragUpdate: timeline.onDragUpdate,
            onDragEnd: timeline.onDragEnd,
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
    required this.openExternalOnly,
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
  final bool openExternalOnly;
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

    final Widget primaryIcon;
    if (openExternalOnly) {
      primaryIcon = Icon(
        CupertinoIcons.arrow_up_right_square,
        size: 17,
        color: primaryLabel,
      );
    } else if (isLoading) {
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
                  // 第二行：播放钮置身进度订阅之外，仅时间与胶囊进度条随进度局部刷新
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Row(
                      key: const Key('nga_audio_apple_control_row'),
                      children: [
                        _AppleTransportButton(
                          tooltip: buttonTooltip,
                          onPressed: onTogglePlayPause,
                          child: primaryIcon,
                        ),
                        const SizedBox(width: 6),
                        if (openExternalOnly)
                          Expanded(
                            child: Text(
                              '当前平台请使用外部浏览器播放',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: -0.1,
                                color: secondaryLabel,
                              ),
                            ),
                          )
                        else if (isError)
                          Expanded(
                            child: Text(
                              errorMessage ?? _playbackErrorFallback,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: -0.1,
                                color: appleRed,
                              ),
                            ),
                          )
                        else
                          Expanded(
                            child: _AudioTimelineScope(
                              url: url,
                              status: status,
                              interactive: interactiveTimeline,
                              builder: (context, timeline) =>
                                  _AppleAudioTimelineRow(
                                    isExternal: isExternal,
                                    status: status,
                                    timeline: timeline,
                                    secondaryLabel: secondaryLabel,
                                  ),
                            ),
                          ),
                      ],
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

class _AppleAudioTimelineRow extends StatelessWidget {
  const _AppleAudioTimelineRow({
    required this.isExternal,
    required this.status,
    required this.timeline,
    required this.secondaryLabel,
  });

  final bool isExternal;
  final InlineAudioPlaybackStatus status;
  final _AudioTimelineSnapshot timeline;
  final Color secondaryLabel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final leftTime = timeline.canSeek
        ? formatAudioDuration(timeline.displayPosition)
        : '00:00';
    final rightLabel = switch (status) {
      InlineAudioPlaybackStatus.loading => '加载中…',
      _ when timeline.duration > Duration.zero => formatAudioDuration(
        timeline.duration,
      ),
      _ => isExternal ? '站外' : '站内',
    };
    final timeStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: secondaryLabel,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Row(
      children: [
        Text(leftTime, style: timeStyle),
        const SizedBox(width: 8),
        Expanded(
          child: AppleCapsuleProgressSlider(
            key: const Key('nga_audio_apple_progress_slider'),
            progress: timeline.progress,
            buffered: timeline.bufferedProgress,
            enabled: timeline.canSeek,
            activeColor: isDark
                ? Colors.white.withValues(alpha: 0.78)
                : const Color(0xFF1C1C1E).withValues(alpha: 0.56),
            draggingActiveColor: isDark
                ? Colors.white
                : const Color(0xFF1C1C1E).withValues(alpha: 0.88),
            bufferedColor: isDark
                ? Colors.white.withValues(alpha: 0.32)
                : Colors.black.withValues(alpha: 0.22),
            trackColor: isDark
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.black.withValues(alpha: 0.10),
            onTapSeek: timeline.onTapSeek,
            onDragStart: timeline.onDragStart,
            onDragUpdate: timeline.onDragUpdate,
            onDragEnd: timeline.onDragEnd,
          ),
        ),
        const SizedBox(width: 8),
        Text(rightLabel, style: timeStyle),
      ],
    );
  }
}

class _AppleTransportButton extends StatefulWidget {
  const _AppleTransportButton({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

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
            dimension: 28,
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

class _MaterialPlayPauseButton extends StatelessWidget {
  const _MaterialPlayPauseButton({
    required this.status,
    required this.tooltip,
    this.openExternalOnly = false,
    required this.onPressed,
  });

  final InlineAudioPlaybackStatus status;
  final String tooltip;
  final bool openExternalOnly;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isError = status == InlineAudioPlaybackStatus.error;
    final isLoading = status == InlineAudioPlaybackStatus.loading;
    final isPlaying = status == InlineAudioPlaybackStatus.playing;
    final background = isError ? colorScheme.error : colorScheme.primary;
    final foreground = isError ? colorScheme.onError : colorScheme.onPrimary;

    final Widget icon;
    if (openExternalOnly) {
      icon = Icon(Icons.open_in_new_rounded, size: 20, color: foreground);
    } else if (isLoading) {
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

/// 操作栏里的音频按钮，点按切换到 [NgaAudioDockBar]。
class NgaAudioDockToggle extends StatelessWidget {
  const NgaAudioDockToggle({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '音频控制',
    color: Theme.of(context).colorScheme.primary,
    icon: Icon(AppIcons.audio(context)),
    onPressed: onPressed,
  );
}

/// 帖子页底部的音频控制条内容，外壳（胶囊或通栏）由页面提供。
///
/// 高度不超过操作栏，切换时正文可见区域不变。
class NgaAudioDockBar extends ConsumerWidget {
  const NgaAudioDockBar({super.key, required this.onLocate, this.onCollapse});

  /// 点按标题跳回音频所在楼层；为空时标题不可点。
  final VoidCallback? onLocate;

  /// 切换回操作栏；为空时（macOS 没有底部操作栏）改为停止播放。
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (activeUrl, status, errorMessage) = ref.watch(
      inlineAudioPlayerProvider.select(
        (s) => (s.activeUrl, s.status, s.errorMessage),
      ),
    );
    final notifier = ref.read(inlineAudioPlayerProvider.notifier);
    final url = activeUrl ?? '';
    // 时间轴每帧重建，标题只在这里解析一次。
    final title = extractAudioDisplayTitle(url, isExternal: false);
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    final tooltip = _playButtonTooltip(status);
    void togglePlayPause() => unawaited(notifier.togglePlayPause(url));

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Row(
        children: [
          if (isApple)
            IconButton(
              tooltip: tooltip,
              color: colorScheme.onSurface,
              icon: switch (status) {
                InlineAudioPlaybackStatus.loading => AppActivityIndicator(
                  radius: 8.5,
                  color: colorScheme.onSurface,
                ),
                InlineAudioPlaybackStatus.playing => const Icon(
                  CupertinoIcons.pause_fill,
                ),
                InlineAudioPlaybackStatus.error => const Icon(
                  CupertinoIcons.arrow_clockwise,
                ),
                _ => const Icon(CupertinoIcons.play_fill),
              },
              onPressed: togglePlayPause,
            )
          else
            _MaterialPlayPauseButton(
              status: status,
              tooltip: tooltip,
              onPressed: togglePlayPause,
            ),
          SizedBox(width: isApple ? 4 : 10),
          Expanded(
            child: _AudioTimelineScope(
              url: url,
              status: status,
              interactive: true,
              builder: (context, timeline) => _AudioDockTimeline(
                title: title,
                status: status,
                errorMessage: errorMessage,
                timeline: timeline,
                onLocate: onLocate,
              ),
            ),
          ),
          const SizedBox(width: 4),
          if (onCollapse != null)
            IconButton(
              tooltip: '切换回操作栏',
              icon: Icon(AppIcons.expandMore(context)),
              onPressed: onCollapse,
            )
          else
            IconButton(
              tooltip: '停止播放',
              icon: Icon(AppIcons.close(context)),
              onPressed: () => unawaited(notifier.stop()),
            ),
        ],
      ),
    );
  }
}

class _AudioDockTimeline extends StatelessWidget {
  const _AudioDockTimeline({
    required this.title,
    required this.status,
    required this.errorMessage,
    required this.timeline,
    required this.onLocate,
  });

  final String title;
  final InlineAudioPlaybackStatus status;
  final String? errorMessage;
  final _AudioTimelineSnapshot timeline;
  final VoidCallback? onLocate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final isError = status == InlineAudioPlaybackStatus.error;
    final verticalPadding = isApple ? 5.0 : 8.0;
    final activeColor = colorScheme.primary.withValues(
      alpha: timeline.canSeek ? 1 : 0.55,
    );
    final trackColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.2);

    final timeLabel = switch (status) {
      InlineAudioPlaybackStatus.loading => '加载中…',
      InlineAudioPlaybackStatus.error => null,
      _ => timeline.timeLabel,
    };
    final titleRow = Padding(
      padding: EdgeInsets.only(top: verticalPadding),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: isApple ? 13 : null,
                height: isApple ? 1.2 : null,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (timeLabel != null) ...[
            const SizedBox(width: 8),
            Text(
              timeLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );

    final Widget progress;
    if (isError) {
      progress = SizedBox(
        height: isApple ? 22 : 24,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            errorMessage ?? _playbackErrorFallback,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
            ),
          ),
        ),
      );
    } else if (isApple) {
      progress = AppleCapsuleProgressSlider(
        progress: timeline.progress,
        buffered: timeline.bufferedProgress,
        enabled: timeline.canSeek,
        activeColor: activeColor,
        bufferedColor: colorScheme.primary.withValues(alpha: 0.28),
        trackColor: trackColor,
        onTapSeek: timeline.onTapSeek,
        onDragStart: timeline.onDragStart,
        onDragUpdate: timeline.onDragUpdate,
        onDragEnd: timeline.onDragEnd,
      );
    } else {
      progress = MaterialExpressiveProgressSlider(
        progress: timeline.progress,
        buffered: timeline.bufferedProgress,
        activeColor: activeColor,
        bufferedColor: colorScheme.primary.withValues(alpha: 0.30),
        inactiveColor: trackColor,
        thumbColor: colorScheme.primary,
        height: 24,
        showThumb: timeline.canSeek,
        enabled: timeline.canSeek,
        onTapSeek: timeline.onTapSeek,
        onDragStart: timeline.onDragStart,
        onDragUpdate: timeline.onDragUpdate,
        onDragEnd: timeline.onDragEnd,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onLocate == null)
          titleRow
        else
          Semantics(
            button: true,
            hint: '跳回音频所在楼层',
            child: GestureDetector(
              key: const ValueKey('nga_audio_dock_title'),
              behavior: HitTestBehavior.opaque,
              onTap: onLocate,
              child: titleRow,
            ),
          ),
        progress,
        SizedBox(height: verticalPadding),
      ],
    );
  }
}
