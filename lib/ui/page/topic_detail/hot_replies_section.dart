import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/route.dart';

/// 热点回复区块：标题 + 容器包裹的紧凑热评卡片列表
/// 点击「原帖」打开回复详情，缺失 pid 时回退到楼层跳转
class HotRepliesSection extends StatelessWidget {
  final List<Reply> replies;
  final List<User> userList;

  /// 跳转原楼层回调，参数为楼层号（lou）
  final ValueChanged<int>? onJumpToFloor;

  /// 同页楼层引用正文缓存
  final Map<int, String>? quoteBodyByPid;

  const HotRepliesSection({
    super.key,
    required this.replies,
    required this.userList,
    this.onJumpToFloor,
    this.quoteBodyByPid,
  });

  @override
  Widget build(BuildContext context) {
    if (replies.isEmpty) return const SizedBox.shrink();

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.whatshot, size: 18, color: colorScheme.primary),
              const SizedBox(width: 4),
              Text(
                '热点回复',
                style: textTheme.titleSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, reply) in replies.indexed) ...[
                  if (index > 0)
                    const Divider(height: 1, indent: 12, endIndent: 12),
                  _HotReplyItemCard(
                    reply: reply,
                    user: _findUser(reply.authorId),
                    onJumpToFloor: onJumpToFloor,
                    quoteBodyByPid: quoteBodyByPid,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  User? _findUser(int? authorId) {
    for (final user in userList) {
      if (user.uid == authorId) return user;
    }
    return null;
  }
}

/// 紧凑热评卡片：头像 + 作者 + 原帖入口 + 限高折叠内容
class _HotReplyItemCard extends StatefulWidget {
  final Reply reply;
  final User? user;
  final ValueChanged<int>? onJumpToFloor;
  final Map<int, String>? quoteBodyByPid;

  const _HotReplyItemCard({
    required this.reply,
    required this.user,
    this.onJumpToFloor,
    this.quoteBodyByPid,
  });

  @override
  State<_HotReplyItemCard> createState() => _HotReplyItemCardState();
}

class _HotReplyItemCardState extends State<_HotReplyItemCard> {
  /// 内容字符数超过该阈值才提供折叠
  static const _collapseThreshold = 240;

  /// 折叠态内容最大高度
  static const _collapsedHeight = 140.0;

  bool _expanded = false;

  Object get _expandStorageKey => (
    'nga_hot_reply_expanded',
    widget.reply.tid,
    widget.reply.pid,
    widget.reply.lou,
  );

  @override
  void initState() {
    super.initState();
    _restoreExpanded();
  }

  @override
  void didUpdateWidget(covariant _HotReplyItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = (
      'nga_hot_reply_expanded',
      oldWidget.reply.tid,
      oldWidget.reply.pid,
      oldWidget.reply.lou,
    );
    if (oldKey != _expandStorageKey) {
      _expanded = false;
      _restoreExpanded();
    }
  }

  void _restoreExpanded() {
    final saved = PageStorage.maybeOf(context)
        ?.readState(context, identifier: _expandStorageKey);
    if (saved == true) {
      _expanded = true;
    }
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    PageStorage.maybeOf(context)
        ?.writeState(context, _expanded, identifier: _expandStorageKey);
  }

  void _jumpToOriginal() {
    final pid = widget.reply.pid;
    if (pid != null && pid > 0) {
      Routes.onLinkTap(context, 'read.php?searchpost=1&pid=$pid');
      return;
    }

    final lou = widget.reply.lou ?? 0;
    if (lou > 0) widget.onJumpToFloor?.call(lou);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final reply = widget.reply;
    final pid = reply.pid ?? 0;
    final lou = reply.lou ?? 0;
    final canJump = pid > 0 || (lou > 0 && widget.onJumpToFloor != null);

    final contentWidget = SizedBox(
      width: double.infinity,
      child: NgaHtmlContentWidget(
        content: reply.content,
        authorId: reply.authorId,
        tid: reply.tid,
        pid: reply.pid,
        postDateTimestamp: reply.postDateTimestamp,
        quoteBodyByPid: widget.quoteBodyByPid,
        horizontalPadding: 12,
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                AvatarWidget(widget.user?.avatar, size: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: UsernameText(
                    username: widget.user?.username ?? '',
                    uid: widget.user?.uid ?? reply.authorId,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (lou > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '$lou楼',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                // pid 优先打开原回复，缺失时回退到楼层跳转
                if (canJump)
                  TextButton(
                    onPressed: _jumpToOriginal,
                    style: context.isAppleStyle
                        ? TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(48, 36),
                          )
                        : TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            minimumSize: const Size(48, 48),
                          ),
                    child: Text(
                      '[原帖]',
                      style: textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          reply.content.length > _collapseThreshold
              ? _buildCollapsibleContent(contentWidget, colorScheme)
              : contentWidget,
        ],
      ),
    );
  }

  Widget _buildCollapsibleContent(Widget content, ColorScheme colorScheme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRect(
          child: AnimatedSize(
            duration: Motion.resolveDuration(context, Motion.durationMedium2),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: _expanded ? double.infinity : _collapsedHeight,
              ),
              // 正文按自然高度布局，折叠时只裁剪可见区域。
              child: OverflowBox(
                alignment: Alignment.topCenter,
                fit: OverflowBoxFit.deferToChild,
                maxHeight: double.infinity,
                child: content,
              ),
            ),
          ),
        ),
        InkWell(
          onTap: _toggleExpanded,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: context.isAppleStyle ? 0 : 48,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _expanded ? '收起' : '展开全部',
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: colorScheme.primary),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
