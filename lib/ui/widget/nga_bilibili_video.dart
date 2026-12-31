import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/bilibili_play_source.dart';
import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/bilibili_embed_player.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

/// 楼层内的 B 站视频：用内置播放器播放，取不到播放地址时换成官方外链播放器。
///
/// 与网页版一样，点击播放之前不向 B 站发送任何请求，因此标题和封面在首次播放后
/// 才出现。
class NgaBilibiliVideo extends StatefulWidget {
  const NgaBilibiliVideo({
    super.key,
    required this.video,
    this.autoStart = false,
    this.repository,
    @visibleForTesting this.embedBuilder,
    @visibleForTesting this.onOpenExternal,
  });

  final BilibiliVideoRef video;

  /// 显示后立即播放，用于点了链接旁的播放按钮之后。
  final bool autoStart;
  final BilibiliRepository? repository;
  final Widget Function(VoidCallback onRetry)? embedBuilder;
  final Future<bool> Function(Uri uri)? onOpenExternal;

  @override
  State<NgaBilibiliVideo> createState() => _NgaBilibiliVideoState();
}

class _NgaBilibiliVideoState extends State<NgaBilibiliVideo> {
  // 网页版外链播放器的尺寸，取到视频后按实际比例显示。
  static const _placeholderWidth = 892;
  static const _placeholderHeight = 499;

  BilibiliPlaySource? _source;
  bool _useEmbed = false;

  BilibiliRepository get _repository =>
      widget.repository ?? Data().bilibiliRepository;

  @override
  void didUpdateWidget(covariant NgaBilibiliVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video != widget.video) {
      _source = null;
      _useEmbed = false;
    }
  }

  Future<Uri> _resolveSource({required bool refresh}) async {
    final video = widget.video;
    final source = await _repository.resolvePlaySource(video, refresh: refresh);
    if (mounted && video == widget.video) setState(() => _source = source);
    // 自建播放器收到视频页地址后自行换取播放地址，并按视频编号缓存；
    // 其余平台（Windows）的播放器只认视频文件。
    return Uri.parse(
      VideoPlayerPlatform.instance is NgaNativeVideoPlayerPlatform
          ? video.pageUrl
          : source.url,
    );
  }

  void _openInBilibili() => unawaited(
    openExternalAttachmentUrl(
      url: widget.video.pageUrl,
      onOpenExternal: widget.onOpenExternal,
    ),
  );

  void _retryNative() => setState(() => _useEmbed = false);

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final source = _source;
    final Widget player;
    if (_useEmbed) {
      player =
          widget.embedBuilder?.call(_retryNative) ??
          BilibiliEmbedPlayer(
            key: ValueKey(video.pageUrl),
            video: video,
            repository: _repository,
            aspectRatio: _placeholderWidth / _placeholderHeight,
            onRetry: _retryNative,
          );
    } else {
      player = NgaVideoPlayer(
        url: video.pageUrl,
        isExternal: true,
        title: source?.title ?? 'B 站视频',
        badgeLabel: 'B 站',
        posterUrl: source?.coverUrl,
        initialWidth: _placeholderWidth,
        initialHeight: _placeholderHeight,
        autoStart: widget.autoStart,
        resolveSource: _resolveSource,
        onSourceUnavailable: () => setState(() => _useEmbed = true),
        onOpenExternal: widget.onOpenExternal,
      );
    }
    // Linux 的播放器本身就是打开外部浏览器的卡片，不再重复入口。
    if (!isInlineVideoSupportedPlatform()) return player;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [player, _buildFooter(context, source)],
    );
  }

  Widget _buildFooter(BuildContext context, BilibiliPlaySource? source) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final description = source == null
        ? widget.video.pageUrl.replaceFirst('https://', '')
        : [
            source.ownerName,
            source.title,
          ].where((text) => text.isNotEmpty).join(' · ');
    return _FooterWidth(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 标题完整显示，放不下就换行。
          Flexible(child: Text(description, style: style)),
          TextButton(
            onPressed: _openInBilibili,
            style: TextButton.styleFrom(
              textStyle: theme.textTheme.bodySmall,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('在 B 站打开'),
          ),
        ],
      ),
    );
  }
}

/// 表格按内容测量列宽时，信息行最多按视频在表格里的宽度计算，否则取到长标题后
/// 会把单元格撑宽；其他时候可以占满整行。
class _FooterWidth extends SingleChildRenderObjectWidget {
  const _FooterWidth({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFooterWidth();
}

class _RenderFooterWidth extends RenderProxyBox {
  /// 与 `NgaVideoBox` 在宽度不受限时的宽度相同。
  static const _maxMeasuredWidth = 320.0;

  BoxConstraints _bounded(BoxConstraints constraints) =>
      constraints.hasBoundedWidth
      ? constraints
      : constraints.copyWith(
          maxWidth: math.max(constraints.minWidth, _maxMeasuredWidth),
        );

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.min(super.computeMinIntrinsicWidth(height), _maxMeasuredWidth);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.min(super.computeMaxIntrinsicWidth(height), _maxMeasuredWidth);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      super.computeDryLayout(_bounded(constraints));

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => super.computeDryBaseline(_bounded(constraints), baseline);

  @override
  void performLayout() {
    child!.layout(_bounded(constraints), parentUsesSize: true);
    size = child!.size;
  }
}
