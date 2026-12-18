import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/external_browser.dart';

/// 格式化音频时长（不足 1 小时为 `MM:SS`，满 1 小时为 `H:MM:SS`）。
@visibleForTesting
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
@visibleForTesting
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
/// 播放状态由全局 [inlineAudioPlayerProvider] 托管：
/// - 多个音频互斥播放，切换播放自动停止前一个音频；
/// - 列表滚动回收 Widget 或帖子翻页时状态保留，播放不中断；
/// - 始终提供「外部打开」按钮，应对站外防盗链或平台不支持格式兜底。
class NgaAudioCard extends StatelessWidget {
  const NgaAudioCard({
    super.key,
    required this.url,
    this.isExternal = false,
    this.onOpenExternal,
  });

  final String url;
  final bool isExternal;

  /// 自定义外部打开处理（默认走 [openInExternalBrowser]，测试时可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final hasProviderScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasProviderScope) {
      return _NgaAudioCardView(
        url: url,
        isExternal: isExternal,
        playbackState: const InlineAudioPlayerState.idle(),
        draggingMs: null,
        onTogglePlayPause: null,
        onDragChanged: null,
        onDragEnd: null,
        onOpenExternal: () => _openExternal(url, onOpenExternal),
      );
    }
    return _InteractiveNgaAudioCard(
      url: url,
      isExternal: isExternal,
      onOpenExternal: onOpenExternal,
    );
  }
}

class _InteractiveNgaAudioCard extends ConsumerStatefulWidget {
  const _InteractiveNgaAudioCard({
    required this.url,
    required this.isExternal,
    this.onOpenExternal,
  });

  final String url;
  final bool isExternal;
  final Future<bool> Function(Uri uri)? onOpenExternal;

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

    return _NgaAudioCardView(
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
      onOpenExternal: () => _openExternal(trimmedUrl, widget.onOpenExternal),
    );
  }
}

class _NgaAudioCardView extends StatelessWidget {
  const _NgaAudioCardView({
    required this.url,
    required this.isExternal,
    required this.playbackState,
    required this.draggingMs,
    required this.onTogglePlayPause,
    required this.onDragChanged,
    required this.onDragEnd,
    required this.onOpenExternal,
  });

  final String url;
  final bool isExternal;
  final InlineAudioPlayerState playbackState;
  final double? draggingMs;
  final VoidCallback? onTogglePlayPause;
  final ValueChanged<double>? onDragChanged;
  final ValueChanged<double>? onDragEnd;
  final VoidCallback onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final status = playbackState.status;
    final isError = status == InlineAudioPlaybackStatus.error;
    final isLoading = status == InlineAudioPlaybackStatus.loading;
    final isPlaying = status == InlineAudioPlaybackStatus.playing;
    final isActive = status != InlineAudioPlaybackStatus.idle;

    final durationMs = playbackState.duration.inMilliseconds;
    final canSeek =
        onDragChanged != null &&
        onDragEnd != null &&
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

    final borderColor = isError
        ? colorScheme.error.withValues(alpha: 0.45)
        : isActive
        ? colorScheme.primary.withValues(alpha: 0.45)
        : colorScheme.outlineVariant.withValues(alpha: 0.55);

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            color: isError
                ? colorScheme.errorContainer.withValues(alpha: 0.35)
                : colorScheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              child: Row(
                children: [
                  _PlayPauseButton(
                    isLoading: isLoading,
                    isPlaying: isPlaying,
                    isError: isError,
                    tooltip: buttonTooltip,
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
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: isError
                                      ? colorScheme.onErrorContainer
                                      : colorScheme.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              timeLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: isError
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
                        if (isError)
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
                              thumbShape: RoundSliderThumbShape(
                                enabledThumbRadius: canSeek ? 5.5 : 0,
                                disabledThumbRadius: 0,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 12,
                              ),
                              activeTrackColor: colorScheme.primary,
                              inactiveTrackColor: colorScheme.outlineVariant
                                  .withValues(alpha: 0.5),
                              disabledActiveTrackColor: colorScheme.primary
                                  .withValues(alpha: 0.5),
                              disabledInactiveTrackColor: colorScheme
                                  .outlineVariant
                                  .withValues(alpha: 0.4),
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
                    ),
                  ),
                  IconButton(
                    tooltip: '外部打开',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: isError
                        ? colorScheme.error
                        : colorScheme.onSurfaceVariant,
                    icon: const Icon(Icons.open_in_new_rounded),
                    onPressed: onOpenExternal,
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

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({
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
    final background = isError
        ? colorScheme.errorContainer
        : colorScheme.primaryContainer;
    final foreground = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onPrimaryContainer;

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
      child: Material(
        color: background,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(dimension: 40, child: Center(child: icon)),
        ),
      ),
    );
  }
}

Future<void> _openExternal(
  String rawUrl,
  Future<bool> Function(Uri uri)? opener,
) async {
  final uri = Uri.tryParse(rawUrl.trim());
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null || (scheme != 'http' && scheme != 'https')) {
    AppToast.error('无法打开外部链接');
    return;
  }
  try {
    final opened = await (opener ?? openInExternalBrowser)(uri);
    if (!opened) {
      AppToast.error('无法打开外部链接');
    }
  } catch (_) {
    AppToast.error('无法打开外部链接');
  }
}
