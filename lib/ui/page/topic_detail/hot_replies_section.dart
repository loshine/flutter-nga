import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/inline_audio_dock.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/post_items_bar.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';
import 'package:flutter_nga/utils/post_effect.dart';
import 'package:flutter_nga/utils/route.dart';

/// 热点回复区块：标题 + 容器包裹的紧凑热评卡片列表
/// 点击「原帖」打开回复详情，缺失 pid 时回退到楼层跳转
class HotRepliesSection extends StatelessWidget {
  final List<Reply> replies;
  final Map<int, User> usersByUid;

  /// 跳转原楼层回调，参数为楼层号（lou）
  final ValueChanged<int>? onJumpToFloor;

  /// 同页楼层引用正文缓存
  final Map<int, String>? quoteBodyByPid;

  const HotRepliesSection({
    super.key,
    required this.replies,
    required this.usersByUid,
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
                style:
                    (context.isAppleStyle
                            ? textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              )
                            : textTheme.titleSmallEmphasizedOrSemiBold)
                        ?.copyWith(color: colorScheme.primary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.isAppleStyle)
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
                    InlineAudioFloorScope(
                      // 热评的原楼层可能在其他页，跳转时再按楼层号推算页码。
                      floor: (page: null, pid: reply.pid, lou: reply.lou),
                      child: _HotReplyItemCard(
                        reply: reply,
                        user: usersByUid[reply.authorId],
                        onJumpToFloor: onJumpToFloor,
                        quoteBodyByPid: quoteBodyByPid,
                      ),
                    ),
                  ],
                ],
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, reply) in replies.indexed) ...[
                  if (index > 0) const SizedBox(height: kM3SegmentedCardGap),
                  M3SegmentedCardItem(
                    index: index,
                    count: replies.length,
                    child: InlineAudioFloorScope(
                      floor: (page: null, pid: reply.pid, lou: reply.lou),
                      child: _HotReplyItemCard(
                        reply: reply,
                        user: usersByUid[reply.authorId],
                        onJumpToFloor: onJumpToFloor,
                        quoteBodyByPid: quoteBodyByPid,
                      ),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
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

  final _expandedSlot = PageStorageSlot<bool>();
  bool _expanded = false;

  Object? get _expandStorageKey {
    if (widget.reply.content.length <= _collapseThreshold) return null;
    return (
      'nga_hot_reply_expanded',
      widget.reply.tid,
      widget.reply.pid,
      widget.reply.lou,
    );
  }

  @override
  void initState() {
    super.initState();
    _expanded = _expandedSlot.init(context, _expandStorageKey) == true;
  }

  @override
  void didUpdateWidget(covariant _HotReplyItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _expandedSlot.sync(
      context,
      _expandStorageKey,
      onChanged: (saved) => _expanded = saved == true,
    );
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    _expandedSlot.write(context, _expanded);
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
        quoteBodyByPid: widget.quoteBodyByPid,
        textColor: PostEffect.of(reply.items)
            ?.textColor(Theme.of(context).brightness),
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
                AvatarWidget(
                  widget.user?.avatar,
                  buffs: widget.user?.buffs,
                  size: 28,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: UsernameText(
                    username: widget.user?.username ?? '',
                    uid: widget.user?.uid ?? reply.authorId,
                    style:
                        (context.isAppleStyle
                                ? textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  )
                                : textTheme.titleSmallEmphasizedOrSemiBold)
                            ?.copyWith(color: colorScheme.onSurface),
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
          if (PostItemsBar.hasVisible(reply.items))
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerRight,
                child: PostItemsBar(reply.items),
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
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: Motion.resolveDuration(
                      context,
                      Motion.expressiveFastEffectsDuration,
                    ),
                    curve: Motion.expressiveFastEffectsCurve,
                    child: Icon(
                      Icons.expand_more,
                      size: 18,
                      color: colorScheme.primary,
                    ),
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
