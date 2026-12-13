import 'dart:io';

import 'package:community_material_icon/community_material_icon.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/utils/app_toast.dart';

typedef AttachmentCallback = void Function(
  String? attachments,
  String? attachmentsCheck,
);

class AttachmentWidget extends StatefulWidget {
  const AttachmentWidget({
    this.tid,
    this.fid,
    this.pid,
    this.action,
    this.initialAuthCode,
    this.callback,
    this.attachmentCallback,
    super.key,
  });

  final int? tid;
  final int? fid;
  final int? pid;
  final PostAction? action;
  final String? initialAuthCode;
  final InputCallback? callback;
  final AttachmentCallback? attachmentCallback;

  @override
  State<AttachmentWidget> createState() => _AttachmentState();
}

class _AttachmentState extends State<AttachmentWidget> {
  final List<String?> _list = [];
  final List<XFile> _imageFileList = [];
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

  List<Widget> _getImageWidgetList(BuildContext context) {
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    List<Widget> widgets = [];
    Future<void> pickAndUpload() async {
      final image = await _picker.pickImage(
        source: ImageSource.gallery,
        requestFullMetadata: false,
      );
      if (image == null || !mounted) return;

      setState(() => _imageFileList.add(image));
      try {
        final topicRepository = Data().topicRepository;
        final uploadAction =
            widget.action ??
            (widget.tid == null ? PostAction.newTopic : PostAction.reply);
        _authCode ??= widget.initialAuthCode;
        _authCode ??= await topicRepository.getAuthCode(
          widget.fid,
          widget.tid,
          uploadAction.value,
          pid: widget.pid,
        );
        final data = await topicRepository.uploadAttachment(
          widget.fid,
          _authCode,
          image.path,
        );
        if (!mounted) return;

        widget.attachmentCallback?.call(
          data["attachments"],
          data["attachments_check"],
        );
        setState(() => _list.add(data["url"]));
      } catch (err) {
        if (!mounted) return;

        debugPrint(err.toString());
        AppToast.error(err);
        setState(() => _imageFileList.remove(image));
      }
    }

    final addImageWidget = isApple
        ? Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: pickAndUpload,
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
              onTap: pickAndUpload,
              child: const Icon(CommunityMaterialIcons.image_plus),
            ),
          );
    widgets.add(addImageWidget);
    if (_imageFileList.isNotEmpty) {
      widgets.addAll(
        _imageFileList.map((image) {
          var index = _imageFileList.indexOf(image);
          final tile = Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                if (widget.callback != null) {
                  if (_list.length > index) {
                    widget.callback?.call(
                      "[img]./${_list[index]}[/img]",
                      "",
                      false,
                    );
                  } else {
                    AppToast.warning("上传文件中，请稍候");
                  }
                }
              },
              child: Stack(
                children: [
                  SizedBox.expand(
                    child: Image.file(File(image.path), fit: BoxFit.cover),
                  ),
                  Opacity(
                    opacity: _list.length == index ? 1 : 0,
                    child: const Center(child: AppActivityIndicator()),
                  ),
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
