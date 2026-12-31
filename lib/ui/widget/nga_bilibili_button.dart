import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/nga_bilibili_video.dart';
import 'package:flutter_nga/ui/widget/nga_inline_button.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';

/// B 站视频链接后面的「▸」按钮：点击在弹窗里播放，不离开当前页面。
class NgaBilibiliButton extends StatelessWidget {
  const NgaBilibiliButton({
    super.key,
    required this.video,
    @visibleForTesting this.repository,
  });

  final BilibiliVideoRef video;
  final BilibiliRepository? repository;

  @override
  Widget build(BuildContext context) => NgaInlineButton(
    semanticLabel: '播放视频',
    onTap: () => unawaited(
      showM3SelectionSheet<void>(
        context: context,
        maxDialogWidth: 720,
        builder: (_) => _VideoSheet(video: video, repository: repository),
      ),
    ),
    // 图标没有文字基线，垫一个空白文字，否则按钮会比旁边的文字高。
    child: const Stack(
      alignment: Alignment.center,
      children: [Text(' '), Icon(Icons.play_arrow_rounded)],
    ),
  );
}

class _VideoSheet extends StatelessWidget {
  const _VideoSheet({required this.video, this.repository});

  final BilibiliVideoRef video;
  final BilibiliRepository? repository;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (context.isAppleStyle) const AppleSheetHeader(title: 'B 站视频'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: NgaBilibiliVideo(
            video: video,
            repository: repository,
            autoStart: true,
          ),
        ),
      ],
    ),
  );
}
