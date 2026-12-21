import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

class NgaHtmlContentWidget extends ConsumerWidget {
  final String content;
  final int? authorId;
  final int? tid;
  final int? pid;
  final int? postDateTimestamp;

  /// 同页楼层 pid → 正文片段，用于把 Reply to 补成带原文的引用（对齐官网）
  final Map<int, String>? quoteBodyByPid;

  /// 正文整体的文字装饰，用于屏蔽的删除线模式
  final TextDecoration? textDecoration;

  /// 对齐官方网页 `postDispMini` 的 `noImg: 1`：列表预览中不加载大图，图片降级为链接占位。
  final bool noImg;

  /// 正文左右内边距；传入后顶层宽表格的横向滚动区域会铺满全宽并把留白放在滚动内容内部。
  final double horizontalPadding;

  const NgaHtmlContentWidget({
    super.key,
    required this.content,
    this.authorId,
    this.tid,
    this.pid,
    this.postDateTimestamp,
    this.quoteBodyByPid,
    this.textDecoration,
    this.noImg = false,
    this.horizontalPadding = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (content.isEmpty) return const SizedBox.shrink();
    final (contentSizeMultiple, lineHeight) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.contentSizeMultiple, s.lineHeight),
      ),
    );
    return NgaHtml(
      NgaContentParser.parse(
        content,
        authorId: authorId,
        tid: tid,
        pid: pid,
        postDateTimestamp: postDateTimestamp,
        quoteBodyByPid: quoteBodyByPid,
        noImg: noImg,
      ),
      horizontalPadding: horizontalPadding,
      storageScope: ('nga_content', tid, pid, content.hashCode),
      textStyle: TextStyle(
        fontSize: Dimen.bodyMedium * contentSizeMultiple,
        height: lineHeight.size,
        color: Theme.of(context).textTheme.bodyLarge?.color,
        decoration: textDecoration,
      ),
    );
  }
}
