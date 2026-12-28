import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';

/// 发帖预览：与帖子详情用同一套解析和渲染，所见即发送后的样子。
class PublishPreviewPage extends StatelessWidget {
  const PublishPreviewPage({
    required this.subject,
    required this.content,
    super.key,
  });

  final String subject;
  final String content;

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: const Text('预览'),
      body: PublishPreview(
        subject: subject,
        content: content,
        padding:
            const EdgeInsets.all(16) +
            EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      ),
    );
  }
}

/// 预览内容，宽屏下直接放进对话框。
class PublishPreview extends StatelessWidget {
  const PublishPreview({
    required this.subject,
    required this.content,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final String subject;

  /// 将要提交的 BBCode。
  final String content;
  final EdgeInsets padding;

  /// 解析器接收的是接口返回的正文，这里按服务端的规则转义。
  static String _toServerContent(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('\n', '<br/>');

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: padding,
      child: ReadableWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (subject.isNotEmpty) ...[
              Text(
                subject,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 12),
            ],
            NgaHtmlContentWidget(content: _toServerContent(content)),
          ],
        ),
      ),
    );
  }
}
