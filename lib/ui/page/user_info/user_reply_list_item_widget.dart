import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/time_display.dart';

/// 用户「发布的回复」列表项。
///
/// 对齐官方网页 `commonui.fastPostLoader` 的两段式布局：
/// 上方展示所属主题标题与版面，下方完整展示富文本回复正文（`noImg: true`，不做最大高度裁剪）与回复时间；
/// 点击直接跳转并定位到原帖中的该条回复。
class UserReplyListItemWidget extends ConsumerWidget {
  const UserReplyListItemWidget({
    super.key,
    required this.topic,
    this.selected = false,
    this.onTap,
    this.onOpenTopic,
  });

  final Topic topic;

  /// 是否在大屏双栏列表中处于当前选中状态
  final bool selected;

  /// 点击跳转回复位置的回调（大屏双栏场景）；为空时导航到详情页并带 `pid` 定位
  final VoidCallback? onTap;

  /// 「进入主题首页」回调（用于上下文菜单）；为空时默认打开不带 `pid` 的主题首页
  final VoidCallback? onOpenTopic;

  int? get _replyPid {
    final pid = topic.reply?.pid;
    return (pid != null && pid > 0) ? pid : null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;

    final (titleSizeMultiple, lineHeight, timeConfig) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.titleSizeMultiple, s.lineHeight, s.timeDisplayConfig),
      ),
    );
    final topicSubject = code_utils.unescapeHtml(topic.subject);
    final isRead = ref.watch(
      readTopicIdsProvider.select((ids) => ids.contains(topic.tid)),
    );
    final reply = topic.reply;
    final replyContent = reply?.displayContent.trim() ?? '';
    final replyTimeText = _formatTime(reply, timeConfig);
    final hasReplyTarget = _replyPid != null;

    final titleWidget = TopicTitleText(
      subject: topicSubject,
      miscStyle: topic.miscStyle,
      titleSizeMultiple: titleSizeMultiple,
      lineHeight: lineHeight,
      textTheme: textTheme,
      colorScheme: colorScheme,
      parentName: topic.parent?.name,
      locked: topic.locked(),
      isAssemble: topic.isAssemble(),
      isRead: isRead,
      appleCompact: isMac,
    );

    final contentBody = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasReplyTarget)
          // 对齐网页端交互：点击帖子标题进入主题首页，点击下方回复区直达该回复位置。
          InkWell(
            key: const ValueKey('user_reply_topic_title'),
            borderRadius: BorderRadius.circular(6),
            onTap: () => _openTopicFirstPage(context, ref),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: SizedBox(width: double.infinity, child: titleWidget),
            ),
          )
        else
          titleWidget,
        if (replyContent.isNotEmpty) ...[
          SizedBox(height: isMac ? 6 : 8),
          _buildReplyPreview(
            context,
            colorScheme: colorScheme,
            reply: reply!,
            replyContent: replyContent,
            isMac: isMac,
          ),
        ],
        SizedBox(height: isMac ? 6 : 8),
        _buildMetaRow(
          context,
          colorScheme: colorScheme,
          textTheme: textTheme,
          timeText: replyTimeText,
          isApple: isApple,
          isMac: isMac,
        ),
      ],
    );

    if (isApple) {
      final selectedBg = isMac
          ? colorScheme.primary.withValues(alpha: 0.14)
          : colorScheme.primary.withValues(alpha: 0.10);
      final padded = Padding(
        padding: EdgeInsets.fromLTRB(
          isMac ? 10 : 16,
          isMac ? 9 : 12,
          isMac ? 10 : 16,
          isMac ? 9 : 12,
        ),
        child: contentBody,
      );

      if (isMac) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: GestureDetector(
                onSecondaryTapDown: (d) => _showContextMenu(
                  context,
                  ref,
                  topicSubject,
                  d.globalPosition,
                ),
                child: Material(
                  color: selected ? selectedBg : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _handleTap(context, ref),
                    child: padded,
                  ),
                ),
              ),
            ),
            if (!selected)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 18,
                endIndent: 18,
                color: colorScheme.outlineVariant,
              ),
          ],
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onSecondaryTapDown: (d) =>
                _showContextMenu(context, ref, topicSubject, d.globalPosition),
            onLongPressStart: (d) =>
                _showContextMenu(context, ref, topicSubject, d.globalPosition),
            child: Material(
              color: selected ? selectedBg : Colors.transparent,
              child: InkWell(
                onTap: () => _handleTap(context, ref),
                child: padded,
              ),
            ),
          ),
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 16,
            color: colorScheme.outlineVariant,
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: selected
              ? colorScheme.secondaryContainer.withValues(alpha: 0.45)
              : Colors.transparent,
          child: InkWell(
            onTap: () => _handleTap(context, ref),
            onLongPress: () =>
                _showContextMenu(context, ref, topicSubject, null),
            child: DecoratedBox(
              decoration: selected
                  ? BoxDecoration(
                      border: Border(
                        left: BorderSide(color: colorScheme.primary, width: 3),
                      ),
                    )
                  : const BoxDecoration(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(selected ? 13 : 16, 14, 16, 14),
                child: contentBody,
              ),
            ),
          ),
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: colorScheme.surfaceContainerHighest,
        ),
      ],
    );
  }

  Widget _buildReplyPreview(
    BuildContext context, {
    required ColorScheme colorScheme,
    required TopicReply reply,
    required String replyContent,
    required bool isMac,
  }) {
    final resolvedTid = reply.tid > 0 ? reply.tid : topic.tid;
    return Container(
      key: const ValueKey('user_reply_preview'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(isMac ? 8 : 10),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: isMac ? 10 : 12,
        vertical: isMac ? 8 : 10,
      ),
      child: IgnorePointer(
        child: SizedBox(
          width: double.infinity,
          child: NgaHtmlContentWidget(
            content: replyContent,
            authorId: reply.authorIdInt,
            tid: resolvedTid,
            pid: _replyPid,
            postDateTimestamp: reply.postDateTimestamp,
            noImg: true,
          ),
        ),
      ),
    );
  }

  Widget _buildMetaRow(
    BuildContext context, {
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required String timeText,
    required bool isApple,
    required bool isMac,
  }) {
    final metaStyle = isApple
        ? TextStyle(
            fontSize: isMac ? 11.5 : 12,
            color: colorScheme.onSurfaceVariant,
          )
        : textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);

    return Row(
      children: [
        if (timeText.isNotEmpty)
          Expanded(
            child: Text(
              timeText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: metaStyle,
            ),
          )
        else
          const Spacer(),
        if (topic.replies != null) ...[
          Icon(
            isApple ? CupertinoIcons.bubble_left : Icons.chat_bubble_outline,
            size: isMac ? 12 : 14,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Text('${topic.replies}', style: metaStyle),
        ],
      ],
    );
  }

  String _formatTime(TopicReply? reply, TimeDisplayConfig config) {
    final replyTimestamp = reply?.postDateTimestamp;
    final replyFallback = reply?.postdate?.toString();
    if (replyTimestamp != null && replyTimestamp > 0) {
      return formatReplyPostDate(
        timestampSeconds: replyTimestamp,
        config: config,
      );
    }
    if (replyFallback != null && replyFallback.trim().isNotEmpty) {
      return formatReplyPostDate(fallbackText: replyFallback, config: config);
    }
    final topicTs = topic.lastPost ?? topic.postDate;
    if (topicTs != null && topicTs > 0) {
      return formatReplyPostDate(timestampSeconds: topicTs, config: config);
    }
    return '';
  }

  void _recordHistory(WidgetRef ref) {
    if (topic.tid != null && topic.fid != null) {
      ref
          .read(topicHistoryProvider.notifier)
          .insertHistory(topic.createHistory());
    }
  }

  void _handleTap(BuildContext context, WidgetRef ref) {
    final tid = topic.tid;
    if (tid == null) return;
    _recordHistory(ref);
    if (onTap != null) {
      onTap!();
      return;
    }
    final pid = _replyPid;
    final onlyPost =
        pid != null &&
        ref.read(interfaceSettingsProvider).replyOpenMode ==
            ReplyOpenMode.singleReply;
    Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
      'tid': '$tid',
      if (topic.fid != null) 'fid': '${topic.fid}',
      if (topic.subject != null) 'subject': topic.subject!,
      if (pid != null) 'pid': '$pid',
      if (onlyPost) 'onlyPost': '1',
    });
  }

  void _openTopicFirstPage(BuildContext context, WidgetRef ref) {
    final tid = topic.tid;
    if (tid == null) return;
    _recordHistory(ref);
    if (onOpenTopic != null) {
      onOpenTopic!();
      return;
    }
    Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
      'tid': '$tid',
      if (topic.fid != null) 'fid': '${topic.fid}',
      if (topic.subject != null) 'subject': topic.subject!,
    });
  }

  Future<void> _showContextMenu(
    BuildContext context,
    WidgetRef ref,
    String topicSubject,
    Offset? position,
  ) async {
    final tid = topic.tid;
    if (tid == null) return;
    final pid = _replyPid;
    final isApple = context.isAppleStyle;
    final action = await showAppActionMenu<String>(
      context: context,
      globalPosition: position,
      title: topicSubject,
      actions: [
        if (pid != null)
          AppMenuAction(
            value: 'open_topic',
            label: '打开主题首页',
            icon: isApple ? CupertinoIcons.doc_text : Icons.article_outlined,
          ),
        AppMenuAction(
          value: 'copy_link',
          label: pid != null ? '复制回复链接' : '复制帖子链接',
          icon: isApple ? CupertinoIcons.link : Icons.link,
        ),
        AppMenuAction(
          value: 'open_browser',
          label: '在浏览器中打开',
          icon: isApple ? CupertinoIcons.compass : Icons.open_in_browser,
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    if (action == 'open_topic') {
      _openTopicFirstPage(context, ref);
      return;
    }
    final url = pid != null
        ? replyWebUrl(tid: tid, pid: pid)
        : topicWebUrl(tid);
    if (action == 'copy_link') {
      await Clipboard.setData(ClipboardData(text: url));
      AppToast.success(pid != null ? '已复制回复链接' : '已复制帖子链接');
    } else if (action == 'open_browser') {
      final opened = await openInExternalBrowser(Uri.parse(url));
      if (!opened) AppToast.error('无法打开浏览器');
    }
  }
}
