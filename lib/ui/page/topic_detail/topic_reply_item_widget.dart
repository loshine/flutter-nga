import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_signature.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_comment_item_widget.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/attachment_more_menu.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/blocked_content.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/dash.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/post_effect_background.dart';
import 'package:flutter_nga/ui/widget/post_items_bar.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/avatar_look.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/haptics.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/post_effect.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/time_display.dart';

/// 楼层右上角菜单项
enum ReplyMenuAction {
  quote('引用'),
  reply('回复'),
  edit('编辑'),
  bookmark('加入书签'),
  onlyAuthor('只看他'),
  copyContent('复制内容'),
  copyLink('复制楼层链接'),
  viewUser('查看用户'),
  blockUser('屏蔽该用户');

  const ReplyMenuAction(this.label);

  final String label;
}

class TopicReplyItemWidget extends ConsumerStatefulWidget {
  final Reply reply;
  final User? user;
  final Group? group;
  final List<Medal>? medalList;
  final Map<int, User>? usersByUid;

  /// 同页楼层引用正文缓存，Reply to 补原文
  final Map<int, String>? quoteBodyByPid;

  /// 评论占位楼层对应的真实评论（按 pid 关联），非评论楼层为 null
  final Reply? commentSource;

  /// 楼层被屏蔽时的展示模式，由页面通过 [BlockFilter] 判定；null 表示正常展示
  final BlockMode? blockMode;

  /// 与 [Reply.commentList] 一一对应的评论屏蔽模式；null 表示均不屏蔽
  final List<BlockMode?>? commentBlockModes;

  /// 是否为楼主发的楼层，用户名旁显示「楼主」标记
  final bool isTopicAuthor;

  /// 当前帖子详情页的作者筛选条件（非 null 表示正在「只看他」视图中）
  final int? filterAuthorId;

  /// 帖子级 tid / fid / subject 兜底（当楼层 `__R` 项未携带 tid / fid 时使用）
  final int? topicTid;
  final int? topicFid;
  final String? topicSubject;

  /// 单条回复页隐藏服务端占位的 `[0 楼]` 标记（`read.php?pid=...` 恒返回 `lou == 0`）。
  final bool hideFloorNumber;

  const TopicReplyItemWidget({
    super.key,
    required this.reply,
    this.topicTid,
    this.topicFid,
    this.topicSubject,
    this.user,
    this.group,
    this.medalList,
    this.usersByUid,
    this.quoteBodyByPid,
    this.commentSource,
    this.blockMode,
    this.commentBlockModes,
    this.isTopicAuthor = false,
    this.filterAuthorId,
    this.hideFloorNumber = false,
  });

  @override
  ConsumerState<TopicReplyItemWidget> createState() => _TopicReplyItemState();
}

class _TopicReplyItemState extends ConsumerState<TopicReplyItemWidget> {
  ValueNotifier<bool>? _quickActionsVisible;
  bool _hovered = false;
  bool _quickActionsFocused = false;
  bool _tapRevealed = false;
  Timer? _tapRevealTimer;

  /// 正文 SelectionArea 当前选中的纯文本，用于划词「引用回复」。
  String _selectedText = '';

  ValueNotifier<bool> get _quickActionsNotifier =>
      _quickActionsVisible ??= ValueNotifier<bool>(false);

  void _syncQuickActionsVisible() {
    final next = _hovered || _quickActionsFocused || _tapRevealed;
    if (_quickActionsNotifier.value != next) {
      _quickActionsNotifier.value = next;
    }
  }

  void _revealQuickActionsTemporarily() {
    _tapRevealTimer?.cancel();
    _tapRevealed = true;
    _syncQuickActionsVisible();
    _tapRevealTimer = Timer(const Duration(milliseconds: 3500), () {
      _tapRevealed = false;
      if (mounted) _syncQuickActionsVisible();
    });
  }

  @override
  void dispose() {
    _tapRevealTimer?.cancel();
    _quickActionsVisible?.dispose();
    super.dispose();
  }

  Object get _attachmentsStorageKey => (
    'nga_reply_attachments',
    _effectiveTid,
    widget.reply.pid,
    widget.reply.lou,
  );

  /// 匿名用户没有可访问的主页，也无法按用户名屏蔽。
  bool get _isAnonymous =>
      (widget.user?.username ?? '').startsWith('#anony_') ||
      (widget.user?.uid ?? 0) <= 0;

  int? get _effectiveTid => widget.reply.tid ?? widget.topicTid;

  int? get _effectiveFid => widget.reply.fid ?? widget.topicFid;

  bool get _isMainFloor =>
      widget.reply.isMainFloor(authorFiltered: widget.filterAuthorId != null);

  /// 是否有可用于编辑/引用的明确楼层目标（主楼或正数 pid），防止缺 pid 的普通楼层误改主楼。
  bool get _hasExplicitPostTarget =>
      _isMainFloor || (widget.reply.pid != null && widget.reply.pid! > 0);

  /// 当前楼层是否属于已登录用户本人（评论占位楼层、匿名楼层及缺 pid 普通楼层不支持编辑）。
  bool get _canEdit {
    if (_isAnonymous ||
        widget.commentSource != null ||
        widget.reply.isCommentPlaceholder) {
      return false;
    }
    if (_effectiveTid == null || !_hasExplicitPostTarget) return false;
    final currentUid = ref.read(currentLoginUidProvider).asData?.value;
    return currentUid != null &&
        currentUid > 0 &&
        widget.reply.authorId == currentUid;
  }

  /// 是否可加入楼层书签（需要有效 tid 与正整数 pid；0 楼主楼代表主题本身，直接走帖子收藏）。
  bool get _canBookmark =>
      _effectiveTid != null &&
      _effectiveTid! > 0 &&
      widget.reply.pid != null &&
      widget.reply.pid! > 0;

  bool get _isBookmarked {
    final pid = widget.reply.pid;
    if (pid == null || pid <= 0) return false;
    return ref.read(replyBookmarksProvider).contains(pid);
  }

  List<ReplyMenuAction> get _actions => [
    if (_effectiveTid != null && _hasExplicitPostTarget) ...[
      ReplyMenuAction.quote,
      ReplyMenuAction.reply,
    ],
    if (_canEdit) ReplyMenuAction.edit,
    if (_canBookmark) ReplyMenuAction.bookmark,
    if (_effectiveTid != null &&
        widget.reply.authorId != null &&
        widget.reply.authorId != widget.filterAuthorId)
      ReplyMenuAction.onlyAuthor,
    ReplyMenuAction.copyContent,
    ReplyMenuAction.copyLink,
    if (!_isAnonymous) ...[ReplyMenuAction.viewUser, ReplyMenuAction.blockUser],
  ];

  String _labelForAction(ReplyMenuAction a, {required bool isBookmarked}) {
    if (a == ReplyMenuAction.bookmark) {
      return isBookmarked ? '移除书签' : '加入书签';
    }
    return a.label;
  }

  Future<void> _openAppleFloorMenu(
    BuildContext context, {
    Offset? globalPosition,
  }) async {
    final isBookmarked = _isBookmarked;
    IconData iconFor(ReplyMenuAction a) => switch (a) {
      ReplyMenuAction.quote => CupertinoIcons.quote_bubble,
      ReplyMenuAction.reply => CupertinoIcons.reply,
      ReplyMenuAction.edit => CupertinoIcons.pencil,
      ReplyMenuAction.bookmark =>
        isBookmarked ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
      ReplyMenuAction.onlyAuthor => CupertinoIcons.person_crop_circle,
      ReplyMenuAction.copyContent => CupertinoIcons.doc_on_doc,
      ReplyMenuAction.copyLink => CupertinoIcons.link,
      ReplyMenuAction.viewUser => CupertinoIcons.person,
      ReplyMenuAction.blockUser => CupertinoIcons.nosign,
    };
    final selected = await showAppActionMenu<ReplyMenuAction>(
      context: context,
      title: widget.hideFloorNumber ? '单条回复' : '第 ${widget.reply.lou} 楼',
      globalPosition: globalPosition,
      actions: [
        for (final action in _actions)
          AppMenuAction(
            value: action,
            label: _labelForAction(action, isBookmarked: isBookmarked),
            icon: iconFor(action),
            destructive: action == ReplyMenuAction.blockUser,
          ),
      ],
    );
    if (selected != null && mounted) _onMenuSelected(selected);
  }

  @override
  Widget build(BuildContext context) {
    // 保持对当前登录 UID 的订阅（切账号自动刷新），但不触发楼层整棵子树重建。
    ref.listen<AsyncValue<int?>>(currentLoginUidProvider, (_, _) {});
    // 评论楼层使用真实评论内容渲染
    final contentReply = widget.commentSource ?? widget.reply;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final blockDecoration = widget.blockMode == BlockMode.DELETE_LINE
        ? TextDecoration.lineThrough
        : null;
    final visibleComments = _visibleComments();
    final effect = PostEffect.of(widget.reply.items);
    final effectTextColor = effect?.textColor(Theme.of(context).brightness);
    // 与网页版一致，贴条不加后缀。
    final content = widget.commentSource == null
        ? '${contentReply.content}${morphContentSuffix(widget.user!.buffs)}'
        : contentReply.content;
    final headerStats = replyHeaderStats(widget.user, widget.group);
    final (showBottomActions, timeConfig) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.replyBottomActionsEnabled, s.timeDisplayConfig),
      ),
    );
    final postDateText = formatReplyPostDate(
      timestampSeconds: widget.reply.postDateTimestamp,
      fallbackText: widget.reply.postDate,
      config: timeConfig,
    );

    final floor = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.all(16),
              child: AvatarWidget(
                widget.user!.avatar,
                buffs: widget.user!.buffs,
                username: widget.user!.username,
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  top: showBottomActions ? 14 : 4,
                  right: showBottomActions ? 16 : 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap:
                                context.isMacDesktopAppleStyle &&
                                    !showBottomActions
                                ? _revealQuickActionsTemporarily
                                : null,
                            child: Row(
                              children: [
                                Flexible(
                                  child: UsernameText(
                                    username: widget.user!.username ?? '',
                                    uid: widget.user!.uid,
                                    style: textTheme
                                        .adaptiveTitleSmallEmphasized(
                                          isApple: isApple,
                                          color: colorScheme.onSurface,
                                          decoration: blockDecoration,
                                        ),
                                  ),
                                ),
                                if (widget.isTopicAuthor) ...[
                                  const SizedBox(width: 6),
                                  const TopicAuthorBadge(),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (showBottomActions) ...[
                          if (postDateText.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              postDateText,
                              maxLines: 1,
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ] else if (context.isAppleStyle)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (context.isMacDesktopAppleStyle)
                                Focus(
                                  canRequestFocus: false,
                                  skipTraversal: true,
                                  onFocusChange: (hasFocus) {
                                    _quickActionsFocused = hasFocus;
                                    _syncQuickActionsVisible();
                                  },
                                  child: ValueListenableBuilder<bool>(
                                    valueListenable: _quickActionsNotifier,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_effectiveTid != null &&
                                            _hasExplicitPostTarget) ...[
                                          IconButton(
                                            tooltip: '引用',
                                            icon: const Icon(
                                              CupertinoIcons.quote_bubble,
                                              size: 15,
                                            ),
                                            onPressed: () => _onMenuSelected(
                                              ReplyMenuAction.quote,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '回复',
                                            icon: const Icon(
                                              CupertinoIcons.reply,
                                              size: 15,
                                            ),
                                            onPressed: () => _onMenuSelected(
                                              ReplyMenuAction.reply,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    builder: (context, visible, child) =>
                                        IgnorePointer(
                                          ignoring: !visible,
                                          child: AnimatedOpacity(
                                            key: const ValueKey(
                                              'mac_floor_quick_actions_opacity',
                                            ),
                                            opacity: visible ? 1.0 : 0.0,
                                            duration: Motion.resolveDuration(
                                              context,
                                              Motion.durationShort2,
                                            ),
                                            child: child,
                                          ),
                                        ),
                                  ),
                                ),
                              _buildFloorMenuButton(
                                context,
                                appleCompactSize: 20,
                                materialIcon: const Icon(Icons.more_vert),
                              ),
                            ],
                          )
                        else
                          _buildFloorMenuButton(
                            context,
                            appleCompactSize: 20,
                            materialIcon: const Icon(Icons.more_vert),
                          ),
                      ],
                    ),
                    if (headerStats.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(
                          top: showBottomActions ? 4 : 0,
                        ),
                        child: Wrap(
                          children: [
                            for (final stat in headerStats)
                              Padding(
                                padding: const EdgeInsets.only(right: 16),
                                child: Text(
                                  stat,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (widget.medalList?.isNotEmpty ?? false)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 12),
                        child: Wrap(children: _getMedalListWidgets()),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Text(
                widget.hideFloorNumber ? '[单条回复]' : '[${widget.reply.lou} 楼]',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.reply.pid != null && widget.reply.pid! > 0)
                _ReplyBookmarkBadge(pid: widget.reply.pid!),
              // 评论楼层标识
              if (widget.commentSource != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 0,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    "评论",
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
              if (PostItemsBar.hasVisible(widget.reply.items)) ...[
                const SizedBox(width: 8),
                Expanded(child: PostItemsBar(widget.reply.items)),
              ],
            ],
          ),
        ),
        // 评论楼层隐藏"对主题发表了一条评论"占位标题
        if (widget.commentSource == null &&
            !code_utils.isStringEmpty(widget.reply.subject))
          SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
              // 与正文分开选择：全选只选中标题，正文的「引用回复」也不会带上标题。
              child: SelectionArea(
                child: Text(
                  code_utils.unescapeHtml(widget.reply.subject),
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: effectTextColor ?? colorScheme.onSurface,
                    decoration: blockDecoration,
                  ),
                ),
              ),
            ),
          ),
        if (!code_utils.isStringEmpty(content))
          SizedBox(
            // HtmlWidget 宽度随内容收缩，不撑满会被外层 Column 居中。
            width: double.infinity,
            // 长按选择、复制正文或划词引用回复；链接、图片、折叠块等点击手势照常生效。
            // 左右 16dp 留白交给 NgaHtmlContentWidget 内部处理，使宽表格横向滚动可滑到边缘。
            child: SelectionArea(
              onSelectionChanged: (selected) {
                _selectedText = selected?.plainText ?? '';
              },
              contextMenuBuilder: (menuContext, selectableRegionState) {
                final items = List<ContextMenuButtonItem>.from(
                  selectableRegionState.contextMenuButtonItems,
                );
                final selected = _selectedText.trim();
                if (selected.isNotEmpty &&
                    _effectiveTid != null &&
                    _hasExplicitPostTarget) {
                  items.insert(
                    0,
                    ContextMenuButtonItem(
                      label: '引用回复',
                      onPressed: () {
                        selectableRegionState.hideToolbar();
                        _openPartialQuote(selected);
                      },
                    ),
                  );
                }
                return AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: selectableRegionState.contextMenuAnchors,
                  buttonItems: items,
                );
              },
              child: NgaHtmlContentWidget(
                content: content,
                authorId: contentReply.authorId,
                tid: contentReply.tid,
                pid: contentReply.pid,
                textColor: effectTextColor,
                quoteBodyByPid: widget.quoteBodyByPid,
                textDecoration: blockDecoration,
                horizontalPadding: 16,
              ),
            ),
          ),
        if (visibleComments.isNotEmpty)
          SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: _buildCommentList(visibleComments, timeConfig),
            ),
          ),
        if (widget.reply.attachmentList.isNotEmpty)
          _ReplyAttachmentsSection(
            attachments: widget.reply.attachmentList,
            storageKey: _attachmentsStorageKey,
          ),
        // 放在正文的 SelectionArea 之外，复制和划词引用不带签名。
        if (!_isAnonymous &&
            widget.blockMode == null &&
            widget.commentSource == null)
          ReplySignature(
            reply: widget.reply,
            user: widget.user!,
            quoteBodyByPid: widget.quoteBodyByPid,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(8, 4, showBottomActions ? 4 : 16, 4),
          child: Row(
            children: [
              _ReplyReactionBar(
                reply: widget.reply,
                contentReply: contentReply,
              ),
              const Spacer(),
              if (showBottomActions)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_effectiveTid != null && _hasExplicitPostTarget)
                      IconButton(
                        tooltip: '回复此楼',
                        icon: Icon(
                          AppIcons.reply(context),
                          size: 16,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        onPressed: () => _onMenuSelected(ReplyMenuAction.reply),
                      ),
                    _buildFloorMenuButton(
                      context,
                      appleCompactSize: 18,
                      materialIcon: Icon(
                        Icons.more_horiz,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                )
              else if (postDateText.isNotEmpty)
                Text(
                  postDateText,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        Divider(
          height: context.isAppleStyle ? 0.5 : 1,
          thickness: context.isAppleStyle ? 0.5 : 1,
        ),
      ],
    );

    Widget wrapped = PostEffectBackground(
      imageUrl: effect?.backgroundUrl,
      child: floor,
    );
    if (context.isMacDesktopAppleStyle) {
      wrapped = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: (d) =>
            _openAppleFloorMenu(context, globalPosition: d.globalPosition),
        child: wrapped,
      );
      if (!showBottomActions) {
        wrapped = MouseRegion(
          onEnter: (_) {
            _hovered = true;
            _syncQuickActionsVisible();
          },
          onExit: (_) {
            _hovered = false;
            _syncQuickActionsVisible();
          },
          child: wrapped,
        );
      }
    }

    return BlockedContent(
      mode: widget.blockMode,
      storageKey: ('reply', _effectiveTid, widget.reply.pid, widget.reply.lou),
      child: wrapped,
    );
  }

  Widget _buildFloorMenuButton(
    BuildContext context, {
    required double appleCompactSize,
    required Widget materialIcon,
  }) {
    if (context.isAppleStyle) {
      final colorScheme = Theme.of(context).colorScheme;
      return Builder(
        builder: (btnContext) => IconButton(
          tooltip: '楼层操作',
          icon: Icon(
            AppIcons.more(context),
            size: context.isMacDesktopAppleStyle ? 16 : appleCompactSize,
            color: colorScheme.onSurfaceVariant,
          ),
          onPressed: () {
            final box = btnContext.findRenderObject() as RenderBox?;
            final pos = box?.localToGlobal(
              Offset(box.size.width, box.size.height),
            );
            _openAppleFloorMenu(context, globalPosition: pos);
          },
        ),
      );
    }
    IconData materialIconFor(ReplyMenuAction a, {required bool isBookmarked}) =>
        switch (a) {
          ReplyMenuAction.quote => Icons.format_quote_outlined,
          ReplyMenuAction.reply => Icons.reply_outlined,
          ReplyMenuAction.edit => Icons.edit_outlined,
          ReplyMenuAction.bookmark =>
            isBookmarked ? Icons.bookmark : Icons.bookmark_border,
          ReplyMenuAction.onlyAuthor => Icons.person_search_outlined,
          ReplyMenuAction.copyContent => Icons.content_copy_outlined,
          ReplyMenuAction.copyLink => Icons.link_outlined,
          ReplyMenuAction.viewUser => Icons.person_outline,
          ReplyMenuAction.blockUser => Icons.block_outlined,
        };
    return AppMoreMenuButton<ReplyMenuAction>(
      tooltip: '楼层操作',
      icon: materialIcon,
      onSelected: _onMenuSelected,
      actionsBuilder: () {
        final isBookmarked = _isBookmarked;
        return [
          for (final action in _actions)
            AppMenuAction(
              value: action,
              label: _labelForAction(action, isBookmarked: isBookmarked),
              icon: materialIconFor(action, isBookmarked: isBookmarked),
              destructive: action == ReplyMenuAction.blockUser,
            ),
        ];
      },
    );
  }

  /// 隐藏模式的评论直接移除，其余评论连同各自的屏蔽模式一起返回
  List<(Reply, BlockMode?)> _visibleComments() {
    final modes = widget.commentBlockModes;
    return [
      for (final (index, comment) in widget.reply.commentList.indexed)
        if (modes == null || index >= modes.length)
          (comment, null)
        else if (modes[index] != BlockMode.GONE)
          (comment, modes[index]),
    ];
  }

  List<Widget> _getMedalListWidgets() {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return widget.medalList!.map((medal) {
      final medalUrl = "$ngaImage4Origin/ngabbs/medal/${medal.image}";
      return Padding(
        padding: EdgeInsets.only(right: 4),
        child: CachedNetworkImage(
          imageUrl: medalUrl,
          width: 12,
          height: 12,
          fit: BoxFit.cover,
          memCacheWidth: picture_utils.resolveImageMemCacheExtent(
            18,
            dpr,
            url: medalUrl,
          ),
        ),
      );
    }).toList();
  }

  Future<void> _openPostEditor(PostAction action, {Object? extra}) async {
    final replyTid = _effectiveTid;
    if (replyTid == null || !_hasExplicitPostTarget) return;
    final replyFid = _effectiveFid;
    final replyPid = widget.reply.pid;
    await Routes.navigateTo(
      context,
      Routes.TOPIC_PUBLISH,
      queryParams: {
        'action': action.value,
        'tid': '$replyTid',
        if (replyFid != null && replyFid != 0) 'fid': '$replyFid',
        if (replyPid != null && replyPid > 0) 'pid': '$replyPid',
      },
      extra: extra,
    );
  }

  Future<void> _openPartialQuote(String selectedText) async {
    final replyTid = _effectiveTid;
    if (replyTid == null || !_hasExplicitPostTarget) return;
    final quoteUbb = buildPartialQuoteUbb(
      selectedText: selectedText,
      tid: replyTid,
      pid: widget.reply.pid,
      isMainFloor: _isMainFloor,
      uid: widget.user?.uid,
      username: widget.user?.username,
      postDate: widget.reply.postDate,
    );
    await _openPostEditor(PostAction.quote, extra: quoteUbb);
  }

  void _onMenuSelected(ReplyMenuAction action) {
    switch (action) {
      case ReplyMenuAction.quote:
        _openPostEditor(PostAction.quote);
      case ReplyMenuAction.reply:
        _openPostEditor(PostAction.reply);
      case ReplyMenuAction.edit:
        _openPostEditor(PostAction.modify);
      case ReplyMenuAction.bookmark:
        _toggleBookmark();
      case ReplyMenuAction.onlyAuthor:
        final tid = _effectiveTid;
        final targetAuthorId = widget.reply.authorId;
        if (tid == null || targetAuthorId == null) return;
        final topicSubject = ref
            .read(
              topicDetailProvider((tid: tid, authorid: widget.filterAuthorId)),
            )
            .displaySubject;
        Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
          'tid': '$tid',
          if (_effectiveFid != null) 'fid': '$_effectiveFid',
          'authorid': '$targetAuthorId',
          'subject': ?topicSubject,
        });
      case ReplyMenuAction.copyContent:
        _copyContent();
      case ReplyMenuAction.copyLink:
        _copyToClipboard(
          replyWebUrl(tid: widget.reply.tid, pid: widget.reply.pid),
          '已复制楼层链接',
        );
      case ReplyMenuAction.viewUser:
        Routes.navigateTo(
          context,
          Routes.USER,
          queryParams: {'uid': '${widget.user!.uid}'},
        );
      case ReplyMenuAction.blockUser:
        _confirmBlockUser(name_utils.getShowName(widget.user!.username ?? ''));
    }
  }

  Future<void> _toggleBookmark() async {
    final tid = _effectiveTid;
    final pid = widget.reply.pid;
    if (tid == null || tid <= 0 || pid == null || pid <= 0) return;
    final detailSubject = ref
        .read(topicDetailProvider((tid: tid, authorid: widget.filterAuthorId)))
        .displaySubject;
    final rawSubject =
        (widget.topicSubject != null && widget.topicSubject!.trim().isNotEmpty)
        ? widget.topicSubject!
        : (detailSubject ?? '');
    final contentReply = widget.commentSource ?? widget.reply;
    final bookmark = ReplyBookmark(
      pid: pid,
      tid: tid,
      fid: _effectiveFid,
      lou: widget.hideFloorNumber ? null : widget.reply.lou,
      subject: rawSubject,
      author: widget.user?.username,
      excerpt: ngaContentToExcerpt(
        contentReply.content,
        authorId: contentReply.authorId,
        tid: contentReply.tid,
        pid: contentReply.pid,
      ),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final added = await ref
          .read(replyBookmarksProvider.notifier)
          .toggleBookmark(bookmark);
      AppHaptics.selectionChanged();
      AppToast.success(added ? '已加入书签' : '已移除书签');
    } catch (err) {
      AppToast.error(err);
    }
  }

  void _copyContent() {
    final contentReply = widget.commentSource ?? widget.reply;
    final text = ngaContentToPlainText(
      contentReply.content,
      authorId: contentReply.authorId,
      tid: contentReply.tid,
      pid: contentReply.pid,
    );
    if (text.isEmpty) {
      AppToast.info('该楼层没有可复制的文字');
      return;
    }
    _copyToClipboard(text, '已复制楼层内容');
  }

  Future<void> _copyToClipboard(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    AppToast.success(message);
  }

  void _confirmBlockUser(String displayName) {
    final username = widget.user!.username ?? '';
    if (username.isEmpty) return;
    showDialog(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: '屏蔽用户',
        content: '确定屏蔽「$displayName」吗？屏蔽名单与网页版同步，可在「设置 - 屏蔽设置」中移除。',
        confirmText: '屏蔽',
        destructive: true,
        onConfirm: () => _blockUser(username),
      ),
    );
  }

  Future<void> _blockUser(String username) async {
    final notifier = ref.read(blocklistSettingsProvider.notifier);
    try {
      // 名单整体提交到服务端，先同步一次，避免用本地旧名单覆盖网页端的改动。
      await notifier.load();
      final settings = ref.read(blocklistSettingsProvider);
      final matcher = BlockMatcher(users: settings.blockUserList, words: []);
      if (matcher.matchesUser(uid: widget.user?.uid, username: username)) {
        AppToast.info('该用户已在屏蔽名单中');
        return;
      }
      final message = await notifier.addUser(username);
      final enabled = ref.read(blocklistSettingsProvider).clientBlockEnabled;
      AppToast.success(enabled ? message : '$message（客户端屏蔽未开启，开启后生效）');
    } catch (err) {
      AppToast.error(err);
    }
  }

  Widget _buildCommentList(
    List<(Reply, BlockMode?)> comments,
    TimeDisplayConfig timeConfig,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    Widget buildCommentTile(int index, Reply comment, BlockMode? mode) {
      return BlockedContent(
        mode: mode,
        maskBorderRadius: isApple ? null : BorderRadius.zero,
        storageKey: (
          'comment',
          _effectiveTid,
          widget.reply.pid,
          comment.pid ?? index,
        ),
        child: TopicReplyCommentItemWidget(
          comment,
          widget.usersByUid?[comment.authorId],
          textDecoration: mode == BlockMode.DELETE_LINE
              ? TextDecoration.lineThrough
              : null,
          timeConfig: timeConfig,
        ),
      );
    }

    if (!isApple) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Row(
                children: [
                  Icon(
                    AppIcons.reply(context),
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    "评论 ${comments.length}",
                    style: textTheme.titleSmallEmphasizedOrSemiBold?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            M3SegmentedCardColumn(
              children: [
                for (final (index, (comment, mode)) in comments.indexed)
                  buildCommentTile(index, comment, mode),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(
              children: [
                Icon(
                  AppIcons.reply(context),
                  size: 16,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  "评论 ${comments.length}",
                  style: textTheme.titleSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          for (final (index, (comment, mode)) in comments.indexed) ...[
            if (index > 0)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 12,
                endIndent: 12,
                color: colorScheme.outlineVariant,
              ),
            buildCommentTile(index, comment, mode),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// 独立的楼层点赞 / 点踩胶囊组件，点击时仅局部重建自身而不波及正文 HTML 树。
class _ReplyReactionBar extends StatefulWidget {
  const _ReplyReactionBar({required this.reply, required this.contentReply});

  final Reply reply;
  final Reply contentReply;

  @override
  State<_ReplyReactionBar> createState() => _ReplyReactionBarState();
}

class _ReplyReactionBarState extends State<_ReplyReactionBar> {
  /// 点赞 / 点踩请求进行中，期间忽略重复点击。
  bool _reacting = false;

  Widget _reactionButton({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 14),
      color: color,
      style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.padded),
    );
  }

  Future<void> _toggleReaction({required bool isLike}) async {
    if (_reacting) return;
    _reacting = true;
    try {
      final repo = Data().topicRepository;
      final reaction = isLike
          ? await repo.likeReply(widget.reply.tid, widget.reply.pid)
          : await repo.dislikeReply(widget.reply.tid, widget.reply.pid);
      if (!mounted) return;
      final direction = isLike ? 1 : -1;
      setState(() {
        widget.reply.score += reaction.countChange;
        if (reaction.countChange != 0) {
          widget.reply.recommend = reaction.countChange * direction > 0
              ? direction
              : 0;
        }
      });
      AppHaptics.reactionSucceeded();
      AppToast.success(reaction.message);
    } catch (err) {
      debugPrint(err.toString());
      AppToast.error(err);
    } finally {
      _reacting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final thumbBg = colorScheme.surfaceContainerHigh;
    final thumbFgActive = colorScheme.primary;
    final thumbFgInactive = colorScheme.onSurfaceVariant;
    final isLiked = widget.reply.recommend == 1;
    final isDisliked = widget.reply.recommend == -1;

    // 按钮保留 48dp 触控区，底色胶囊只画在图标与分数周围，外观保持紧凑。
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          left: 8,
          right: 8,
          top: 13,
          bottom: 13,
          child: DecoratedBox(
            decoration: context.isAppleStyle
                ? BoxDecoration(
                    color: thumbBg,
                    borderRadius: BorderRadius.circular(4),
                  )
                : ShapeDecoration(color: thumbBg, shape: Dimen.shapeFull),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _reactionButton(
              tooltip: "点赞",
              icon: AppIcons.thumbUp(context, filled: isLiked),
              color: isLiked ? thumbFgActive : thumbFgInactive,
              onPressed: () => _toggleReaction(isLike: true),
            ),
            Text(
              "${widget.contentReply.score}",
              style: textTheme.bodySmall?.copyWith(
                color: isLiked || isDisliked ? thumbFgActive : thumbFgInactive,
              ),
            ),
            _reactionButton(
              tooltip: "点踩",
              icon: AppIcons.thumbDown(context, filled: isDisliked),
              color: isDisliked ? thumbFgActive : thumbFgInactive,
              onPressed: () => _toggleReaction(isLike: false),
            ),
          ],
        ),
      ],
    );
  }
}

/// 独立的楼层附件区组件，展开 / 收起仅局部重建自身而不波及正文 HTML 树。
class _ReplyAttachmentsSection extends StatefulWidget {
  const _ReplyAttachmentsSection({
    required this.attachments,
    required this.storageKey,
  });

  final List<Attachment> attachments;
  final Object storageKey;

  @override
  State<_ReplyAttachmentsSection> createState() =>
      _ReplyAttachmentsSectionState();
}

class _ReplyAttachmentsSectionState extends State<_ReplyAttachmentsSection> {
  bool _expanded = false;
  final _slot = PageStorageSlot<bool>();

  @override
  void initState() {
    super.initState();
    _expanded = _slot.init(context, widget.storageKey) == true;
  }

  @override
  void didUpdateWidget(covariant _ReplyAttachmentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _slot.sync(
      context,
      widget.storageKey,
      onChanged: (saved) => _expanded = saved == true,
    );
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    _slot.write(context, _expanded);
  }

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    final columnWidgets = <Widget>[
      FilledButton.tonal(
        onPressed: _toggleExpanded,
        style: isApple
            ? FilledButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.all(16),
                visualDensity: VisualDensity.compact,
              )
            : null,
        child: Text(
          _expanded ? "收起附件" : "展开附件",
          style: TextStyle(fontSize: Dimen.labelLarge),
        ),
      ),
    ];

    if (_expanded) {
      final imageAttachments = <Attachment>[];
      final nonImageAttachments = <Attachment>[];
      for (final attachment in widget.attachments) {
        if (attachment.isImage) {
          imageAttachments.add(attachment);
        } else {
          nonImageAttachments.add(attachment);
        }
      }

      if (imageAttachments.isNotEmpty) {
        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
        columnWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: imageAttachments.map((attachment) {
                final imageUrl = attachment.realUrl;
                final tile = Stack(
                  fit: StackFit.expand,
                  children: [
                    DarkMediaDimmer(
                      child: CachedNetworkImage(
                        imageUrl: imageUrl,
                        fit: BoxFit.cover,
                        memCacheWidth: picture_utils.resolveImageMemCacheExtent(
                          180,
                          dpr,
                          url: imageUrl,
                        ),
                        placeholder: (context, url) =>
                            const AttachmentPlaceholder(),
                        errorWidget: (context, url, err) =>
                            const AttachmentPlaceholder(failed: true),
                      ),
                    ),
                    // 水波纹盖在图片上方，点击查看大图。
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: () => Routes.openPhotoPreview(context, imageUrl),
                      ),
                    ),
                  ],
                );
                return SizedBox(
                  width: 120,
                  height: 120,
                  child: isApple
                      ? tile
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(Dimen.radiusM),
                          child: tile,
                        ),
                );
              }).toList(),
            ),
          ),
        );
      }

      if (nonImageAttachments.isNotEmpty) {
        columnWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: nonImageAttachments
                  .map(
                    (attachment) => _ReplyFileAttachmentCard(
                      attachment: attachment,
                      onTap: () =>
                          Routes.onLinkTap(context, attachment.realUrl),
                    ),
                  )
                  .toList(),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Dash(
            dashColor: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '附件',
            style: TextStyle(
              color: Theme.of(context).textTheme.bodyMedium?.color,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: columnWidgets,
          ),
        ),
      ],
    );
  }
}

class _ReplyFileAttachmentCard extends StatelessWidget {
  const _ReplyFileAttachmentCard({
    required this.attachment,
    required this.onTap,
  });

  final Attachment attachment;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isApple = context.isAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(isApple ? 10 : 8);
    final sizeText = attachment.formattedSize;
    final dscp = attachment.dscp?.trim() ?? '';
    final tail = [
      if (sizeText != null) '($sizeText)',
      if (dscp.isNotEmpty) dscp,
    ].join(' ');

    if (!isApple) {
      final materialRadius = BorderRadius.circular(Dimen.radiusM);
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320, minHeight: 48),
        child: Material(
          color: colorScheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: materialRadius,
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: InkWell(
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            attachment.isAudio
                                ? AppIcons.audio(context)
                                : AppIcons.attachmentFile(context),
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              attachment.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                          if (tail.isNotEmpty) ...[
                            const SizedBox(width: 5),
                            Text(
                              tail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              AttachmentMoreMenuButton(
                url: attachment.realUrl,
                fileName: attachment.displayName,
                iconSize: 18,
                buttonSize: 48,
                iconColor: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isApple
              ? colorScheme.surfaceContainerLow
              : colorScheme.surfaceContainerHighest,
          borderRadius: radius,
          border: Border.all(
            color: colorScheme.outlineVariant,
            width: isApple ? 0.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: radius,
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          attachment.isAudio
                              ? AppIcons.audio(context)
                              : AppIcons.attachmentFile(context),
                          size: 16,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            attachment.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                        if (tail.isNotEmpty) ...[
                          const SizedBox(width: 5),
                          Text(
                            tail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: AttachmentMoreMenuButton(
                url: attachment.realUrl,
                fileName: attachment.displayName,
                iconSize: 16,
                buttonSize: 28,
                iconColor: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 楼层头部的「级别 / 威望 / 发帖」，没有数据的项不显示。
List<String> replyHeaderStats(User? user, Group? group) {
  final groupName = group?.name?.trim() ?? '';
  return [
    if (groupName.isNotEmpty) '级别: $groupName',
    if (user?.rvrc != null) '威望: ${user!.getShowReputation()}',
    if (user?.postNum != null) '发帖: ${user!.postNum}',
  ];
}

/// 按 NGA 标准引用格式拼装划词局部引用 UBB，与服务端 `preparePost` 格式一致。
@visibleForTesting
String buildPartialQuoteUbb({
  required String selectedText,
  required int tid,
  int? pid,
  required bool isMainFloor,
  int? uid,
  String? username,
  String? postDate,
}) {
  final trimmed = selectedText.trim();
  final target = !isMainFloor && pid != null && pid > 0
      ? '[pid=$pid,$tid,1]Reply[/pid]'
      : '[tid=$tid]Topic[/tid]';
  final rawName = (username ?? '').trim();
  final author =
      uid != null &&
          uid > 0 &&
          rawName.isNotEmpty &&
          !rawName.startsWith('#anony_')
      ? '[uid=$uid]$rawName[/uid]'
      : (rawName.isNotEmpty ? name_utils.getShowName(rawName) : '匿名用户');
  final trimmedDate = (postDate ?? '').trim();
  final datePart = trimmedDate.isNotEmpty ? ' ($trimmedDate)' : '';
  return '[quote]$target [b]Post by $author$datePart:[/b]\n\n$trimmed[/quote]\n';
}

/// 附件缩略图的加载 / 失败占位：中性底色加图片图标。
class AttachmentPlaceholder extends StatelessWidget {
  const AttachmentPlaceholder({super.key, this.failed = false});

  /// 加载失败时显示破损图片图标。
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          failed ? Icons.broken_image_outlined : Icons.image_outlined,
          size: 32,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 楼主标记：主题色描边小标签
class TopicAuthorBadge extends StatelessWidget {
  const TopicAuthorBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.primary),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '楼主',
        style: TextStyle(
          color: colorScheme.primary,
          fontSize: Dimen.labelSmall,
          height: 1.4,
        ),
      ),
    );
  }
}

/// 仅订阅当前楼层 [pid] 的书签状态，增删书签时不触发整层重建。
class _ReplyBookmarkBadge extends ConsumerWidget {
  const _ReplyBookmarkBadge({required this.pid});

  final int pid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarked = ref.watch(
      replyBookmarksProvider.select((s) => s.contains(pid)),
    );
    if (!bookmarked) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Tooltip(
        message: '已加入书签',
        child: Icon(
          AppIcons.bookmark(context, filled: true),
          size: 13,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
