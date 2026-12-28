import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/post_items_bar.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/time_display.dart';

/// 弹窗显示一层楼的内容：传 [pid] 时为该回复，只传 [tid] 时为主题的主楼。
class ReplyDetailDialog extends HookConsumerWidget {
  final int? pid;

  /// 所在主题，传入时显示「进入主题」按钮。
  final int? tid;

  const ReplyDetailDialog({super.key, this.pid, this.tid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tid = this.tid;
    final provider = pid == null && tid != null
        ? topicMainPostProvider(tid)
        : topicReplyProvider(pid);
    void loadReply() {
      ref
          .read(provider.notifier)
          .load()
          .catchError((_) => const TopicReplyState());
    }

    usePostFrameEffect(loadReply, [provider]);

    final state = ref.watch(provider);
    // 避免 AlertDialog 对 HTML 内嵌引用卡执行固有宽度测量。
    final dialogWidth = (MediaQuery.sizeOf(context).width - 80).clamp(
      0.0,
      560.0,
    );
    final resolvedTid = (tid != null && tid != 0)
        ? tid
        : (state.replyList.isNotEmpty && state.replyList.first.tid != 0
              ? state.replyList.first.tid
              : null);
    final resolvedPid = (pid != null && pid! > 0)
        ? pid
        : (state.replyList.isNotEmpty && (state.replyList.first.pid ?? 0) > 0
              ? state.replyList.first.pid
              : null);
    final isApple = context.isAppleStyle;
    void openTopic() {
      Navigator.of(context).pop();
      Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
        'tid': '$resolvedTid',
        if (resolvedPid != null) 'pid': '$resolvedPid',
      });
    }

    final actions = [
      if (isApple) ...[
        if (resolvedTid != null)
          TextButton(onPressed: openTopic, child: const Text('进入主题')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ] else ...[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
        if (resolvedTid != null)
          FilledButton.tonal(onPressed: openTopic, child: const Text('进入主题')),
      ],
    ];

    if (isApple) {
      final colorScheme = Theme.of(context).colorScheme;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final isHighContrast = MediaQuery.highContrastOf(context);
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: SizedBox(
          width: dialogWidth,
          child: DecoratedBox(
            key: const ValueKey('apple_reply_detail_sheet_surface'),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isHighContrast
                    ? colorScheme.outline
                    : colorScheme.outlineVariant,
                width: isHighContrast ? 1.0 : 0.5,
              ),
              boxShadow: isHighContrast
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.42 : 0.16,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        child: _buildContent(context, state, loadReply),
                      ),
                    ),
                    Divider(
                      height: 0.5,
                      thickness: 0.5,
                      color: colorScheme.outlineVariant,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: actions,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return M3SelectionDialogFrame(
      maxWidth: dialogWidth,
      child: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: _buildContent(context, state, loadReply),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    TopicReplyState state,
    VoidCallback onRetry,
  ) {
    if (state.replyList.isNotEmpty) {
      final reply = state.replyList[0];
      final user = state.userList.firstWhere(
        (u) => u.uid == reply.authorId,
        orElse: () => state.userList.isNotEmpty ? state.userList[0] : User(),
      );
      return _ReplyWidget(reply: reply, user: user);
    }
    if (state.error != null) {
      final colorScheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.resolve(context, Icons.cloud_off_outlined),
              size: 32,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              pid == null ? '加载主题失败' : '加载回复失败',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      );
    }
    if (state.isLoading || !state.hasLoaded) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [AppActivityIndicator()],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '未找到该楼层内容',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _ReplyWidget extends ConsumerStatefulWidget {
  final Reply reply;
  final User user;

  const _ReplyWidget({required this.reply, required this.user});

  @override
  ConsumerState<_ReplyWidget> createState() => _ReplyWidgetState();
}

class _ReplyWidgetState extends ConsumerState<_ReplyWidget> {
  bool _reacting = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;
    final timeConfig = ref.watch(
      interfaceSettingsProvider.select((s) => s.timeDisplayConfig),
    );
    final postDateText = formatReplyPostDate(
      timestampSeconds: widget.reply.postDateTimestamp,
      fallbackText: widget.reply.postDate,
      config: timeConfig,
    );
    final thumbBg = isApple
        ? colorScheme.surfaceContainerHigh
        : colorScheme.surfaceContainerHighest;
    final thumbFgActive = colorScheme.primary;
    final thumbFgInactive = colorScheme.onSurfaceVariant;
    final isLiked = widget.reply.recommend == 1;
    final isDisliked = widget.reply.recommend == -1;
    final reactionTapSize = isApple ? (isMac ? 32.0 : 44.0) : 48.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: AvatarWidget(
                widget.user.avatar,
                buffs: widget.user.buffs,
                size: 24,
                username: widget.user.username,
              ),
            ),
            Expanded(
              child: Text(
                name_utils.getShowName(widget.user.username ?? ''),
                style: textTheme.adaptiveTitleSmallEmphasized(
                  isApple: isApple,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            if (PostItemsBar.hasVisible(widget.reply.items))
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                  child: PostItemsBar(widget.reply.items),
                ),
              ),
          ],
        ),
        if (!code_utils.isStringEmpty(widget.reply.subject))
          SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
              child: Text(
                code_utils.unescapeHtml(widget.reply.subject),
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ),
        if (!code_utils.isStringEmpty(widget.reply.content))
          SizedBox(
            // HtmlWidget 宽度随内容收缩，不撑满会被外层 Column 居中。
            width: double.infinity,
            child: NgaHtmlContentWidget(
              content: widget.reply.content,
              authorId: widget.reply.authorId,
              tid: widget.reply.tid,
              pid: widget.reply.pid,
              horizontalPadding: 16,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Material(
                color: thumbBg,
                shape: isApple
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      )
                    : Dimen.shapeFull,
                clipBehavior: Clip.antiAlias,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: reactionTapSize,
                      height: reactionTapSize,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: reactionTapSize,
                          height: reactionTapSize,
                        ),
                        tooltip: '赞',
                        onPressed: _reacting ? null : _toggleLike,
                        icon: Icon(
                          isApple
                              ? (isLiked
                                    ? CupertinoIcons.hand_thumbsup_fill
                                    : CupertinoIcons.hand_thumbsup)
                              : (isLiked
                                    ? Icons.thumb_up
                                    : Icons.thumb_up_outlined),
                          color: isLiked ? thumbFgActive : thumbFgInactive,
                          size: 16,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        "${widget.reply.score}",
                        style: textTheme.bodySmall?.copyWith(
                          color: isLiked || isDisliked
                              ? thumbFgActive
                              : thumbFgInactive,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: reactionTapSize,
                      height: reactionTapSize,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: reactionTapSize,
                          height: reactionTapSize,
                        ),
                        tooltip: '踩',
                        onPressed: _reacting ? null : _toggleDislike,
                        icon: Icon(
                          isApple
                              ? (isDisliked
                                    ? CupertinoIcons.hand_thumbsdown_fill
                                    : CupertinoIcons.hand_thumbsdown)
                              : (isDisliked
                                    ? Icons.thumb_down
                                    : Icons.thumb_down_outlined),
                          color: isDisliked ? thumbFgActive : thumbFgInactive,
                          size: 16,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  postDateText,
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: Dimen.bodySmall,
                    color: isApple
                        ? Theme.of(context).textTheme.bodyMedium?.color
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _toggleLike() async {
    if (_reacting) return;
    setState(() => _reacting = true);
    try {
      final reaction = await Data().topicRepository.likeReply(
        widget.reply.tid,
        widget.reply.pid,
      );
      if (!mounted) return;
      setState(() {
        widget.reply.score += reaction.countChange;
        if (reaction.countChange > 0) {
          widget.reply.recommend = 1;
        } else if (reaction.countChange < 0) {
          widget.reply.recommend = 0;
        }
      });
      AppHaptics.reactionSucceeded();
      AppToast.success(reaction.message);
    } catch (err) {
      debugPrint(err.toString());
      AppToast.error(err);
    } finally {
      if (mounted) {
        setState(() => _reacting = false);
      }
    }
  }

  Future<void> _toggleDislike() async {
    if (_reacting) return;
    setState(() => _reacting = true);
    try {
      final reaction = await Data().topicRepository.dislikeReply(
        widget.reply.tid,
        widget.reply.pid,
      );
      if (!mounted) return;
      setState(() {
        widget.reply.score += reaction.countChange;
        if (reaction.countChange < 0) {
          widget.reply.recommend = -1;
        } else if (reaction.countChange > 0) {
          widget.reply.recommend = 0;
        }
      });
      AppHaptics.reactionSucceeded();
      AppToast.success(reaction.message);
    } catch (err) {
      debugPrint(err.toString());
      AppToast.error(err);
    } finally {
      if (mounted) {
        setState(() => _reacting = false);
      }
    }
  }
}
