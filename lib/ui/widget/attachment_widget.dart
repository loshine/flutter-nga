import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/json_cast.dart';
import 'package:flutter_nga/utils/picture_utils.dart';

typedef AttachmentCallback = void Function(
  String? attachments,
  String? attachmentsCheck,
);

typedef AttachmentUploader = Future<Map<String, dynamic>> Function(XFile file);

enum _AudioInsertMode { player, attach }

class AttachmentWidget extends StatefulWidget {
  const AttachmentWidget({
    this.tid,
    this.fid,
    this.pid,
    this.action,
    this.initialAuthCode,
    this.callback,
    this.attachmentCallback,
    @visibleForTesting this.imagePickerOverride,
    @visibleForTesting this.audioPickerOverride,
    @visibleForTesting this.filePickerOverride,
    @visibleForTesting this.uploaderOverride,
    super.key,
  });

  final int? tid;
  final int? fid;
  final int? pid;
  final PostAction? action;
  final String? initialAuthCode;
  final InputCallback? callback;
  final AttachmentCallback? attachmentCallback;

  /// 仅用于测试注入选图逻辑，避免依赖系统相册通道。
  final Future<XFile?> Function()? imagePickerOverride;

  /// 仅用于测试注入选音频逻辑，避免依赖系统文件选择器通道。
  final Future<XFile?> Function()? audioPickerOverride;

  /// 仅用于测试注入选普通文件逻辑，避免依赖系统文件选择器通道。
  final Future<XFile?> Function()? filePickerOverride;

  /// 仅用于测试注入上传逻辑，避免真实网络请求。
  final AttachmentUploader? uploaderOverride;

  @override
  State<AttachmentWidget> createState() => _AttachmentState();
}

class _UploadedAttachment {
  _UploadedAttachment({
    required this.file,
    required this.displayName,
    required this.kind,
    this.previewBytes,
  });

  final XFile file;
  final String displayName;
  final Uint8List? previewBytes;
  NgaAttachmentKind kind;
  String? url;
  int? thumb;

  bool get isUploaded => url != null && url!.isNotEmpty;
}

class _AttachmentState extends State<AttachmentWidget> {
  static const _audioTypeGroup = XTypeGroup(
    label: '音频',
    extensions: ngaAudioExtensionList,
    mimeTypes: ['audio/*'],
    uniformTypeIdentifiers: ['public.audio'],
  );

  final List<_UploadedAttachment> _items = [];
  String? _authCode;

  final _picker = ImagePicker();

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return GridView.count(
      padding: EdgeInsets.fromLTRB(8, 8, 8, 8 + bottomInset),
      crossAxisCount: 4,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      children: _buildGridChildren(context),
    );
  }

  static bool? _parseIsImgFlag(dynamic raw) {
    if (raw == null) return null;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    final text = raw.toString().trim().toLowerCase();
    if (text == '1' || text == 'true') return true;
    if (text == '0' || text == 'false') return false;
    return null;
  }

  Future<Map<String, dynamic>> _uploadFile(
    XFile file, {
    required String displayName,
    required bool isImage,
    Uint8List? preloadedBytes,
  }) async {
    final uploader = widget.uploaderOverride;
    if (uploader != null) {
      return uploader(file);
    }
    final topicRepository = Data().topicRepository;
    final uploadAction = PostAction.resolve(widget.action, tid: widget.tid);
    _authCode ??= widget.initialAuthCode;
    _authCode ??= await topicRepository.getAuthCode(
      widget.fid,
      widget.tid,
      uploadAction.value,
      pid: widget.pid,
    );
    final bytes =
        preloadedBytes ??
        ((kIsWeb || file.path.isEmpty) ? await file.readAsBytes() : null);
    return topicRepository.uploadAttachment(
      widget.fid,
      _authCode,
      file.path,
      fileName: displayName,
      bytes: bytes,
      isImage: isImage,
    );
  }

  Future<void> _pickAndUploadImage() async {
    final pickerOverride = widget.imagePickerOverride;
    final file = pickerOverride != null
        ? await pickerOverride()
        : await _picker.pickImage(
            source: ImageSource.gallery,
            requestFullMetadata: false,
          );
    if (file == null || !mounted) return;
    await _enqueueAndUpload(file, preferredKind: NgaAttachmentKind.image);
  }

  Future<void> _pickAndUploadAudio() async {
    final pickerOverride = widget.audioPickerOverride;
    final file = pickerOverride != null
        ? await pickerOverride()
        : await openFile(acceptedTypeGroups: const [_audioTypeGroup]);
    if (file == null || !mounted) return;
    await _enqueueAndUpload(file, preferredKind: NgaAttachmentKind.audio);
  }

  Future<void> _pickAndUploadFile() async {
    final pickerOverride = widget.filePickerOverride;
    final file = pickerOverride != null
        ? await pickerOverride()
        : await openFile();
    if (file == null || !mounted) return;
    await _enqueueAndUpload(file);
  }

  Future<void> _enqueueAndUpload(
    XFile file, {
    NgaAttachmentKind? preferredKind,
  }) async {
    final displayName = resolveLocalAttachmentFileName(
      fileName: file.name,
      filePath: file.path,
    );
    final inferredKind = resolveNgaAttachmentKind(pathOrUrl: displayName);
    final initialKind = switch (preferredKind) {
      NgaAttachmentKind.image => NgaAttachmentKind.image,
      NgaAttachmentKind.audio =>
        inferredKind == NgaAttachmentKind.image
            ? NgaAttachmentKind.image
            : NgaAttachmentKind.audio,
      _ => inferredKind,
    };

    Uint8List? preloadedBytes;
    if (kIsWeb || file.path.isEmpty) {
      try {
        preloadedBytes = await file.readAsBytes();
      } catch (_) {
        preloadedBytes = null;
      }
      if (!mounted) return;
    }

    final item = _UploadedAttachment(
      file: file,
      displayName: displayName,
      kind: initialKind,
      previewBytes: initialKind == NgaAttachmentKind.image
          ? preloadedBytes
          : null,
    );
    setState(() => _items.add(item));

    try {
      final data = await _uploadFile(
        file,
        displayName: displayName,
        isImage: initialKind == NgaAttachmentKind.image,
        preloadedBytes: preloadedBytes,
      );
      if (!mounted) return;

      final url = data["url"]?.toString().trim();
      if (url == null || url.isEmpty) {
        throw const FormatException('附件上传结果缺少文件地址');
      }
      widget.attachmentCallback?.call(
        data["attachments"]?.toString(),
        data["attachments_check"]?.toString(),
      );

      final responseIsImg = _parseIsImgFlag(data["isImg"]);
      var finalKind = resolveNgaAttachmentKind(
        pathOrUrl: url,
        isImgFlag: responseIsImg,
      );
      if (finalKind == NgaAttachmentKind.file &&
          initialKind == NgaAttachmentKind.audio) {
        finalKind = NgaAttachmentKind.audio;
      }

      setState(() {
        item.url = url;
        item.thumb = asJsonInt(data["thumb"]);
        item.kind = finalKind;
      });
    } catch (err) {
      if (!mounted) return;

      debugPrint(err.toString());
      AppToast.error(err);
      setState(() => _items.remove(item));
    }
  }

  Future<void> _handleAttachmentTap(_UploadedAttachment item) async {
    if (widget.callback == null) return;
    if (!item.isUploaded) {
      AppToast.warning("上传文件中，请稍候");
      return;
    }

    final url = item.url!;
    switch (item.kind) {
      case NgaAttachmentKind.image:
        final options = resolveNgaImageSizeOptions(url: url, thumb: item.thumb);
        if (options.length <= 1) {
          widget.callback?.call(options.first.buildImgTag(url), "", false);
          return;
        }
        final selected = await showM3SelectionSheet<NgaImageSizeOption>(
          context: context,
          builder: (sheetContext) => M3SelectionSheet(
            title: '选择图片大小',
            closeLabel: '取消',
            isRadioGroup: false,
            children: [
              for (final option in options)
                M3SelectionOptionTile(
                  title: option.label,
                  subtitle: option.description,
                  selected: false,
                  isRadio: false,
                  onTap: () => Navigator.of(sheetContext).pop(option),
                ),
            ],
          ),
        );
        if (selected == null || !mounted) return;
        widget.callback?.call(selected.buildImgTag(url), "", false);

      case NgaAttachmentKind.audio:
        final selected = await showM3SelectionSheet<_AudioInsertMode>(
          context: context,
          builder: (sheetContext) => M3SelectionSheet(
            title: '插入音频',
            closeLabel: '取消',
            isRadioGroup: false,
            children: [
              M3SelectionOptionTile(
                title: '音频播放器',
                subtitle: '插入 [flash=audio]，支持内联播放',
                selected: false,
                isRadio: false,
                onTap: () =>
                    Navigator.of(sheetContext).pop(_AudioInsertMode.player),
              ),
              M3SelectionOptionTile(
                title: '附件链接',
                subtitle: '插入 [attach]，以普通附件链接展示',
                selected: false,
                isRadio: false,
                onTap: () =>
                    Navigator.of(sheetContext).pop(_AudioInsertMode.attach),
              ),
            ],
          ),
        );
        if (selected == null || !mounted) return;
        final tag = selected == _AudioInsertMode.player
            ? buildNgaAudioFlashTag(url)
            : buildNgaAttachTag(url);
        widget.callback?.call(tag, "", false);

      case NgaAttachmentKind.file:
        widget.callback?.call(buildNgaAttachTag(url), "", false);
    }
  }

  List<Widget> _buildGridChildren(BuildContext context) {
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    final widgets = <Widget>[
      _buildPickerTile(
        context,
        isApple: isApple,
        colorScheme: colorScheme,
        icon: isApple
            ? CupertinoIcons.photo_on_rectangle
            : Icons.add_photo_alternate,
        label: '图片',
        onTap: _pickAndUploadImage,
      ),
      _buildPickerTile(
        context,
        isApple: isApple,
        colorScheme: colorScheme,
        icon: isApple ? CupertinoIcons.music_note : Icons.audio_file_outlined,
        label: '音频',
        onTap: _pickAndUploadAudio,
      ),
      _buildPickerTile(
        context,
        isApple: isApple,
        colorScheme: colorScheme,
        icon: isApple ? CupertinoIcons.doc : Icons.attach_file_rounded,
        label: '文件',
        onTap: _pickAndUploadFile,
      ),
    ];

    for (final item in _items) {
      widgets.add(_buildUploadedTile(context, item, isApple, colorScheme));
    }
    return widgets;
  }

  Widget _buildPickerTile(
    BuildContext context, {
    required bool isApple,
    required ColorScheme colorScheme,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(isApple ? 10 : Dimen.radiusM);
    final bgColor = isApple
        ? colorScheme.surfaceContainerLow
        : colorScheme.surfaceContainerHigh;
    final border = isApple
        ? Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.9),
            width: 0.5,
          )
        : null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: radius,
        border: border,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: colorScheme.primary),
              const SizedBox(height: 6),
              Text(
                label,
                style: isApple
                    ? TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurfaceVariant,
                      )
                    : textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUploadedTile(
    BuildContext context,
    _UploadedAttachment item,
    bool isApple,
    ColorScheme colorScheme,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(isApple ? 10 : Dimen.radiusM);

    if (item.kind == NgaAttachmentKind.image) {
      final Widget preview;
      if (item.previewBytes != null) {
        preview = Image.memory(
          item.previewBytes!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildImageFallback(colorScheme),
        );
      } else if (kIsWeb) {
        preview = _buildImageFallback(colorScheme);
      } else {
        preview = Image.file(
          File(item.file.path),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildImageFallback(colorScheme),
        );
      }
      return ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            preview,
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: radius,
                onTap: () => _handleAttachmentTap(item),
              ),
            ),
            if (!item.isUploaded)
              IgnorePointer(
                child: ColoredBox(
                  color: colorScheme.scrim.withValues(alpha: 0.24),
                  child: const Center(child: AppActivityIndicator()),
                ),
              ),
          ],
        ),
      );
    }

    final isAudio = item.kind == NgaAttachmentKind.audio;
    final ext = extractAttachmentExtension(item.displayName).toUpperCase();
    final bgColor = isAudio
        ? colorScheme.primaryContainer.withValues(alpha: isApple ? 0.45 : 0.65)
        : colorScheme.surfaceContainerHighest;
    final borderColor = isAudio
        ? colorScheme.primary.withValues(alpha: 0.35)
        : colorScheme.outlineVariant;
    final iconColor = isAudio
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: radius,
        border: isApple ? Border.all(color: borderColor, width: 0.5) : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: () => _handleAttachmentTap(item),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isAudio
                          ? AppIcons.audio(context)
                          : AppIcons.attachmentFile(context),
                      size: 22,
                      color: iconColor,
                    ),
                    if (ext.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        ext,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: isApple
                            ? TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: iconColor,
                              )
                            : textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: iconColor,
                              ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Flexible(
                      child: Text(
                        item.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: isApple
                            ? TextStyle(
                                fontSize: 10.5,
                                height: 1.2,
                                color: colorScheme.onSurface,
                              )
                            : textTheme.labelSmall?.copyWith(
                                height: 1.2,
                                color: colorScheme.onSurface,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!item.isUploaded)
                IgnorePointer(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: ColoredBox(
                      color: colorScheme.scrim.withValues(alpha: 0.24),
                      child: const Center(child: AppActivityIndicator()),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImageFallback(ColorScheme colorScheme) {
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Icon(Icons.image_outlined, color: colorScheme.onSurfaceVariant),
    );
  }
}
