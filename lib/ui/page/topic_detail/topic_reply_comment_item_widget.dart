import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_comment_widget.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/time_display.dart';

/// 贴条评论项：紧凑 M3 风格，由外层容器提供背景与分割线
class TopicReplyCommentItemWidget extends ConsumerWidget {
  const TopicReplyCommentItemWidget(
    this.reply,
    this.user, {
    super.key,
    this.textDecoration,
  });

  final User? user;
  final Reply reply;

  /// 用户名与正文的文字装饰，用于屏蔽的删除线模式
  final TextDecoration? textDecoration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final timeConfig = ref.watch(
      interfaceSettingsProvider.select((s) => s.timeDisplayConfig),
    );
    final postDateText = formatReplyPostDate(
      timestampSeconds: reply.postDateTimestamp,
      fallbackText: reply.postDate,
      config: timeConfig,
    );

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AvatarWidget(user?.avatar, size: 28, username: user?.username),
              const SizedBox(width: 8),
              Expanded(
                child: UsernameText(
                  username: user?.username ?? '',
                  uid: user?.uid ?? reply.authorId,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                    decoration: textDecoration,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                postDateText,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: NgaHtmlCommentWidget(
              content: reply.content,
              authorId: reply.authorId,
              tid: reply.tid,
              pid: reply.pid,
              postDateTimestamp: reply.postDateTimestamp,
              textDecoration: textDecoration,
            ),
          ),
        ],
      ),
    );
  }
}
