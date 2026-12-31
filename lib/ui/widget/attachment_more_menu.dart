import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/external_browser.dart';

/// 附件/音频卡片「更多」菜单操作项。
enum AttachmentMoreAction { download, openExternal }

typedef AttachmentDownloadHandler = Future<String?> Function(
  String url, {
  String? fileName,
});

/// 执行附件下载并通过 Toast 反馈结果（音频/视频卡片与附件「更多」菜单共用）。
Future<void> downloadAttachmentWithToast({
  required String url,
  String? fileName,
  AttachmentDownloadHandler? onDownload,
  bool Function()? isMounted,
}) async {
  try {
    final downloader =
        onDownload ??
        (String targetUrl, {String? fileName}) => Data().resourceRepository
            .downloadAttachment(targetUrl, fileName: fileName);
    final message = await downloader(url.trim(), fileName: fileName);
    if (isMounted != null && !isMounted()) return;
    if (message != null && message.trim().isNotEmpty) {
      AppToast.success(message);
    }
  } catch (err) {
    if (isMounted != null && !isMounted()) return;
    AppToast.error(err);
  }
}

/// 校验 http/https 地址并在外部浏览器打开，失败时弹错误 Toast。
Future<void> openExternalAttachmentUrl({
  required String url,
  Future<bool> Function(Uri uri)? onOpenExternal,
}) async {
  final uri = Uri.tryParse(url.trim());
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null || (scheme != 'http' && scheme != 'https')) {
    AppToast.error('无法打开外部链接');
    return;
  }
  try {
    final opened = await (onOpenExternal ?? openInExternalBrowser)(uri);
    if (!opened) {
      AppToast.error('无法打开外部链接');
    }
  } catch (_) {
    AppToast.error('无法打开外部链接');
  }
}

/// 附件与音频卡片通用的紧凑「更多」菜单按钮（内含「下载」与「使用外部浏览器打开」）。
class AttachmentMoreMenuButton extends StatefulWidget {
  const AttachmentMoreMenuButton({
    super.key,
    required this.url,
    this.fileName,
    this.canDownload = true,
    this.onDownload,
    this.onOpenExternal,
    this.iconColor,
    this.iconSize = 18,
    this.buttonSize,
  });

  final String url;
  final String? fileName;

  /// 地址是网页而不是文件时设为 false，菜单不显示「下载」。
  final bool canDownload;

  /// 自定义下载逻辑（默认走 `Data().resourceRepository.downloadAttachment`，测试时可注入）。
  final AttachmentDownloadHandler? onDownload;

  /// 自定义外部浏览器打开逻辑（默认走 [openInExternalBrowser]，测试时可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  final Color? iconColor;
  final double iconSize;

  /// 点击热区尺寸；未指定时 Apple 端默认 34dp，Material 端默认 48dp。
  final double? buttonSize;

  @override
  State<AttachmentMoreMenuButton> createState() =>
      _AttachmentMoreMenuButtonState();
}

class _AttachmentMoreMenuButtonState extends State<AttachmentMoreMenuButton> {
  bool _menuOpen = false;
  bool _downloading = false;

  Future<void> _openMenu() async {
    if (!mounted || _menuOpen || _downloading) return;
    _menuOpen = true;
    final isApple = context.isAppleStyle;
    try {
      final box = context.findRenderObject() as RenderBox?;
      final pos = box?.localToGlobal(Offset(box.size.width, box.size.height));
      final selected = await showAppActionMenu<AttachmentMoreAction>(
        context: context,
        title: widget.fileName,
        globalPosition: pos,
        actions: [
          if (widget.canDownload)
            AppMenuAction(
              value: AttachmentMoreAction.download,
              label: '下载',
              icon: isApple
                  ? CupertinoIcons.arrow_down_circle
                  : Icons.download_rounded,
            ),
          AppMenuAction(
            value: AttachmentMoreAction.openExternal,
            label: '使用外部浏览器打开',
            icon: isApple
                ? CupertinoIcons.arrow_up_right_square
                : Icons.open_in_new_rounded,
          ),
        ],
      );
      if (!mounted || selected == null) return;
      switch (selected) {
        case AttachmentMoreAction.download:
          unawaited(_handleDownload());
        case AttachmentMoreAction.openExternal:
          unawaited(_handleOpenExternal());
      }
    } finally {
      _menuOpen = false;
    }
  }

  Future<void> _handleDownload() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await downloadAttachmentWithToast(
        url: widget.url,
        fileName: widget.fileName,
        onDownload: widget.onDownload,
        isMounted: () => mounted,
      );
    } finally {
      if (mounted) {
        setState(() => _downloading = false);
      }
    }
  }

  Future<void> _handleOpenExternal() => openExternalAttachmentUrl(
    url: widget.url,
    onOpenExternal: widget.onOpenExternal,
  );

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final resolvedButtonSize = widget.buttonSize ?? (isApple ? 34.0 : 48.0);
    final color =
        widget.iconColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final radius = BorderRadius.circular(resolvedButtonSize / 2);

    final child = _downloading
        ? AppActivityIndicator(radius: 7.5, strokeWidth: 2, color: color)
        : Icon(
            isApple ? CupertinoIcons.ellipsis : Icons.more_vert_rounded,
            size: widget.iconSize,
            color: color,
          );

    return Tooltip(
      message: _downloading ? '下载中…' : '更多操作',
      child: Semantics(
        button: true,
        label: _downloading ? '下载中' : '更多操作',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: _downloading ? null : _openMenu,
            child: SizedBox.square(
              dimension: resolvedButtonSize,
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}
