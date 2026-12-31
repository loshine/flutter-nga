import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';
import 'package:flutter_nga/ui/widget/nga_inline_button.dart';

/// 主题链接 `[tid]` 后面的「T」按钮：点击弹窗显示主楼内容，不离开当前页面。
class NgaTopicButton extends StatelessWidget {
  const NgaTopicButton({super.key, required this.tid});

  final int tid;

  @override
  Widget build(BuildContext context) => NgaInlineButton(
    semanticLabel: '快速浏览主题',
    onTap: () => showDialog<void>(
      context: context,
      builder: (_) => ReplyDetailDialog(tid: tid),
    ),
    child: const Text('T'),
  );
}
