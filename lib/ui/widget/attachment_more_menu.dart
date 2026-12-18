import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoActivityIndicator, CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/external_browser.dart';

/// 附件/音频卡片「更多」菜单操作项。
enum AttachmentMoreAction { download, openExternal }

typedef AttachmentDownloadHandler = Future<String?> Function(
  String url, {
  String? fileName,
});

/// 附件与音频卡片通用的紧凑「更多」菜单按钮（内含「下载」与「使用外部浏览器打开」）。
class AttachmentMoreMenuButton extends StatefulWidget {
  const AttachmentMoreMenuButton({
    super.key,
    required this.url,
    this.fileName,
    this.onDownload,
    this.onOpenExternal,
    this.designStyleOverride,
    this.iconColor,
    this.iconSize = 18,
    this.buttonSize = 34,
  });

  final String url;
  final String? fileName;

  /// 自定义下载逻辑（默认走 `Data().resourceRepository.downloadAttachment`，测试时可注入）。
  final AttachmentDownloadHandler? onDownload;

  /// 自定义外部浏览器打开逻辑（默认走 [openInExternalBrowser]，测试时可注入）。
  final Future<bool> Function(Uri uri)? onOpenExternal;

  /// 强制指定设计风格（缺省跟随 [AppDesignStyleScope]）。
  final AppDesignStyle? designStyleOverride;

  final Color? iconColor;
  final double iconSize;
  final double buttonSize;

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
    final style = widget.designStyleOverride ?? context.designStyle;
    final isApple = style == AppDesignStyle.apple;
    try {
      final box = context.findRenderObject() as RenderBox?;
      final pos = box?.localToGlobal(Offset(box.size.width, box.size.height));
      final selected = await showAppActionMenu<AttachmentMoreAction>(
        context: context,
        title: (isApple && !context.isMacDesktopAppleStyle)
            ? widget.fileName
            : null,
        globalPosition: pos,
        actions: [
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
      final downloader =
          widget.onDownload ??
          (String url, {String? fileName}) => Data().resourceRepository
              .downloadAttachment(url, fileName: fileName);
      final message = await downloader(
        widget.url.trim(),
        fileName: widget.fileName,
      );
      if (!mounted) return;
      if (message != null && message.trim().isNotEmpty) {
        AppToast.success(message);
      }
    } catch (err) {
      if (!mounted) return;
      AppToast.error(err);
    } finally {
      if (mounted) {
        setState(() => _downloading = false);
      }
    }
  }

  Future<void> _handleOpenExternal() async {
    final uri = Uri.tryParse(widget.url.trim());
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || (scheme != 'http' && scheme != 'https')) {
      AppToast.error('无法打开外部链接');
      return;
    }
    try {
      final opened = await (widget.onOpenExternal ?? openInExternalBrowser)(
        uri,
      );
      if (!opened) {
        AppToast.error('无法打开外部链接');
      }
    } catch (_) {
      AppToast.error('无法打开外部链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.designStyleOverride ?? context.designStyle;
    final isApple = style == AppDesignStyle.apple;
    final color =
        widget.iconColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    final radius = BorderRadius.circular(widget.buttonSize / 2);

    final Widget child;
    if (_downloading) {
      child = isApple
          ? const CupertinoActivityIndicator(radius: 7)
          : SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            );
    } else {
      child = Icon(
        isApple ? CupertinoIcons.ellipsis : Icons.more_vert_rounded,
        size: widget.iconSize,
        color: color,
      );
    }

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
              dimension: widget.buttonSize,
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}
