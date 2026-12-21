import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

class NgaHtmlCommentWidget extends ConsumerWidget {
  final String content;
  final int? authorId;
  final int? tid;
  final int? pid;
  final int? postDateTimestamp;

  /// 正文整体的文字装饰，用于屏蔽的删除线模式
  final TextDecoration? textDecoration;

  const NgaHtmlCommentWidget({
    super.key,
    required this.content,
    this.authorId,
    this.tid,
    this.pid,
    this.postDateTimestamp,
    this.textDecoration,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (contentSizeMultiple, lineHeight) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.contentSizeMultiple, s.lineHeight),
      ),
    );
    return NgaHtml(
      NgaContentParser.parseComment(
        content,
        authorId: authorId,
        tid: tid,
        pid: pid,
        postDateTimestamp: postDateTimestamp,
      ),
      decorateBlocks: false,
      storageScope: ('nga_comment', tid, pid, content.hashCode),
      textStyle: TextStyle(
        fontSize: Dimen.bodyMedium * contentSizeMultiple,
        height: lineHeight.size,
        color: Theme.of(context).textTheme.bodyLarge?.color,
        decoration: textDecoration,
      ),
    );
  }
}
