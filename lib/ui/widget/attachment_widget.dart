import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/json_cast.dart';
import 'package:flutter_nga/utils/picture_utils.dart';

typedef AttachmentCallback = void Function(
  String? attachments,
  String? attachmentsCheck,
);

typedef AttachmentUploader = Future<Map<String, dynamic>> Function(XFile file);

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

  /// 仅用于测试注入上传逻辑，避免真实网络请求。
  final AttachmentUploader? uploaderOverride;

  @override
  State<AttachmentWidget> createState() => _AttachmentState();
}

class _UploadedAttachment {
  _UploadedAttachment({required this.file});

  final XFile file;
  String? url;
  int? thumb;

  bool get isUploaded => url != null && url!.isNotEmpty;
}

class _AttachmentState extends State<AttachmentWidget> {
  final List<_UploadedAttachment> _items = [];
  String? _authCode;

  final _picker = ImagePicker();

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    return GridView.count(
      crossAxisCount: 4,
      crossAxisSpacing: isApple ? 8 : 0,
      mainAxisSpacing: isApple ? 8 : 0,
      children: _getImageWidgetList(context),
    );
  }

  Future<Map<String, dynamic>> _uploadFile(XFile image) async {
    final uploader = widget.uploaderOverride;
    if (uploader != null) {
      return uploader(image);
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
    return topicRepository.uploadAttachment(widget.fid, _authCode, image.path);
  }

  Future<void> _pickAndUpload() async {
    final pickerOverride = widget.imagePickerOverride;
    final image = pickerOverride != null
        ? await pickerOverride()
        : await _picker.pickImage(
            source: ImageSource.gallery,
            requestFullMetadata: false,
          );
    if (image == null || !mounted) return;

    final item = _UploadedAttachment(file: image);
    setState(() => _items.add(item));
    try {
      final data = await _uploadFile(image);
      if (!mounted) return;

      final url = data["url"]?.toString();
      if (url == null || url.isEmpty) {
        throw const FormatException('附件上传结果缺少图片地址');
      }
      widget.attachmentCallback?.call(
        data["attachments"]?.toString(),
        data["attachments_check"]?.toString(),
      );
      setState(() {
        item.url = url;
        item.thumb = asJsonInt(data["thumb"]);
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
        children: [
          for (final option in options)
            M3SelectionOptionTile(
              title: option.label,
              subtitle: option.description,
              selected: false,
              onTap: () => Navigator.of(sheetContext).pop(option),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    widget.callback?.call(selected.buildImgTag(url), "", false);
  }

  List<Widget> _getImageWidgetList(BuildContext context) {
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    List<Widget> widgets = [];

    final addImageWidget = isApple
        ? Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _pickAndUpload,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    CupertinoIcons.photo_on_rectangle,
                    size: 22,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '添加图片',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          )
        : Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _pickAndUpload,
              child: const Icon(Icons.add_photo_alternate),
            ),
          );
    widgets.add(addImageWidget);
    if (_items.isNotEmpty) {
      widgets.addAll(
        _items.map((item) {
          final tile = Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _handleAttachmentTap(item),
              child: Stack(
                children: [
                  SizedBox.expand(
                    child: Image.file(
                      File(item.file.path),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => ColoredBox(
                        color: colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.image_outlined,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  if (!item.isUploaded)
                    const Center(child: AppActivityIndicator()),
                ],
              ),
            ),
          );
          if (!isApple) return tile;
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: tile,
          );
        }),
      );
    }
    return widgets;
  }
}
