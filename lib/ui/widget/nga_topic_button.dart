import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';

/// 主题链接 `[tid]` 后面的「T」按钮：点击弹窗显示主楼内容，不离开当前页面。
class NgaTopicButton extends StatelessWidget {
  const NgaTopicButton({super.key, required this.tid});

  final int tid;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SelectionContainer.disabled(
      child: Semantics(
        button: true,
        label: '快速浏览主题',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => ReplyDetailDialog(tid: tid),
          ),
          child: Padding(
            // 色块很小，左右多留一些点击范围。
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'T',
                  style: TextStyle(
                    color: colorScheme.onPrimary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
