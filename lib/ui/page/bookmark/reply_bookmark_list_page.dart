import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/providers/topic/reply_bookmark_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/hooks/undo_snack_bar_hook.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';

typedef _SelectedBookmark = ({int pid, SelectedTopic topic, bool onlyPost});

enum _BookmarkRowAction { openAlternate, copyLink, openInBrowser, delete }

class ReplyBookmarkListPage extends HookConsumerWidget {
  const ReplyBookmarkListPage({
    super.key,
    this.embedded = false,
    this.showAppBar = true,
    this.leading,
  });

  final bool embedded;
  final bool showAppBar;
  final Widget? leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final loadStatus = useListLoadStatus();
    final selectedBookmark = useState<_SelectedBookmark?>(null);
    final bookmarkState = ref.watch(replyBookmarkListProvider);
    final notifier = ref.read(replyBookmarkListProvider.notifier);

    ref.listen(replyBookmarkListProvider, (_, next) {
      if (next.isEmpty) {
        selectedBookmark.value = null;
      }
    });

    // 若用户在帖子详情或单楼页里新增/移除了书签，自动同步刷新当前列表。
    ref.listen<Set<int>>(bookmarkedReplyIdsProvider, (previous, next) {
      if (previous == null || previous.length == next.length) return;
      if (notifier.hasPendingDeletion) return;
      notifier.refresh().catchError((_) => ReplyBookmarkListState.initial());
    });

    Future<void> onRefresh() async {
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
        refreshController.resetFooter();
      } catch (err) {
        if (!context.mounted) return;
        final hasData = !ref.read(replyBookmarkListProvider).isEmpty;
        final shownInlineError =
            !context.isAppleStyle && loadStatus.fail(err, hasData: hasData);
        if (!shownInlineError) AppToast.error(err);
        refreshController.finishRefresh(IndicatorResult.fail);
      }
    }

    Future<void> onLoading() async {
      try {
        final next = await notifier.loadMore();
        if (!context.mounted) return;
        if (next.enablePullUp) {
          refreshController.finishLoad();
        } else {
          refreshController.finishLoad(IndicatorResult.noMore);
        }
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishLoad(IndicatorResult.fail);
        AppToast.error(err);
      }
    }

    useInitialRefresh(refreshController);

    final showUndo = useUndoSnackBar(
      hasPending: () => notifier.hasPendingDeletion,
      commitAll: notifier.commitAllDeletions,
      keys: [notifier],
    );

    void remove(BuildContext hostContext, ReplyBookmark bookmark) {
      if (selectedBookmark.value?.pid == bookmark.pid) {
        selectedBookmark.value = null;
      }
      notifier.removeLocally(bookmark);
      showUndo(
        hostContext,
        message: '已移除书签',
        onUndo: () => notifier.undoDeletion(bookmark.pid),
        onCommit: () => notifier.commitDeletion(bookmark.pid),
      );
    }

    void openBookmark(
      BuildContext hostContext,
      ReplyBookmark bookmark, {
      required bool onlyPost,
      required bool isTwoPane,
    }) {
      if (isTwoPane) {
        selectedBookmark.value = (
          pid: bookmark.pid,
          topic: (
            tid: bookmark.tid,
            fid: bookmark.fid,
            subject: bookmark.subject,
            authorid: null,
          ),
          onlyPost: onlyPost,
        );
        return;
      }
      Routes.navigateToWithParams(hostContext, Routes.TOPIC_DETAIL, {
        'tid': '${bookmark.tid}',
        if (bookmark.fid != null) 'fid': '${bookmark.fid}',
        if (bookmark.subject.isNotEmpty) 'subject': bookmark.subject,
        'pid': '${bookmark.pid}',
        if (onlyPost) 'onlyPost': '1',
      });
    }

    return MasterDetailLayout(
      masterBuilder: (paneContext, isTwoPane) => AppScaffold(
        embedded: embedded,
        showAppBar: showAppBar,
        leading: leading,
        title: const Text('书签'),
        actions: [
          IconButton(
            icon: Icon(AppIcons.delete(paneContext)),
            tooltip: '清空书签',
            onPressed: bookmarkState.isEmpty
                ? null
                : () => _showCleanDialog(
                    paneContext,
                    notifier,
                    refreshController,
                  ),
          ),
        ],
        body: EasyRefresh(
          controller: refreshController,
          onRefresh: onRefresh,
          onLoad: bookmarkState.enablePullUp ? onLoading : null,
          child: ListStatusSwitcher(
            status: loadStatus,
            isEmpty: bookmarkState.isEmpty,
            emptyMessage: '暂无书签',
            emptyIcon: AppIcons.bookmark(paneContext),
            onRetry: refreshController.callRefreshImmediately,
            child: ReadableListPadding(
              builder: (context, padding) => ListView.builder(
                padding: padding,
                itemCount: bookmarkState.bookmarks.length,
                itemBuilder: (context, index) => _buildBookmarkRow(
                  paneContext,
                  ref,
                  bookmarkState.bookmarks[index],
                  isTwoPane: isTwoPane,
                  selected:
                      isTwoPane &&
                      selectedBookmark.value?.pid ==
                          bookmarkState.bookmarks[index].pid,
                  onOpen: (onlyPost) => openBookmark(
                    paneContext,
                    bookmarkState.bookmarks[index],
                    onlyPost: onlyPost,
                    isTwoPane: isTwoPane,
                  ),
                  onRemove: () =>
                      remove(paneContext, bookmarkState.bookmarks[index]),
                ),
              ),
            ),
          ),
        ),
      ),
      detailBuilder: (context) {
        final current = selectedBookmark.value;
        return TopicDetailPane(
          selected: current?.topic,
          targetPid: current?.pid,
          onlyPost: current?.onlyPost ?? true,
          emptyTitle: '选择一条书签查看',
          emptySubtitle: '点击左侧书签即可快速浏览对应楼层',
          onClose: () => selectedBookmark.value = null,
        );
      },
    );
  }

  Widget _buildBookmarkRow(
    BuildContext context,
    WidgetRef ref,
    ReplyBookmark bookmark, {
    required bool isTwoPane,
    required bool selected,
    required ValueChanged<bool> onOpen,
    required VoidCallback onRemove,
  }) {
    final openMode = ref.watch(
      interfaceSettingsProvider.select((s) => s.bookmarkOpenMode),
    );
    final defaultOnlyPost = openMode == ReplyOpenMode.singleReply;
    final subjectText = code_utils.unescapeHtml(bookmark.subject).trim();
    final titleText = subjectText.isNotEmpty
        ? subjectText
        : '主题 #${bookmark.tid}';

    Future<void> handleAction(_BookmarkRowAction action) async {
      final url = replyWebUrl(tid: bookmark.tid, pid: bookmark.pid);
      switch (action) {
        case _BookmarkRowAction.openAlternate:
          onOpen(!defaultOnlyPost);
        case _BookmarkRowAction.copyLink:
          await Clipboard.setData(ClipboardData(text: url));
          AppToast.success('已复制楼层链接');
        case _BookmarkRowAction.openInBrowser:
          final opened = await openInExternalBrowser(Uri.parse(url));
          if (!opened) AppToast.error('无法打开浏览器');
        case _BookmarkRowAction.delete:
          onRemove();
      }
    }

    final isApple = context.isAppleStyle;
    return AppMoreMenuAnchor<_BookmarkRowAction>(
      key: ValueKey('bookmark-${bookmark.pid}'),
      titleBuilder: () =>
          bookmark.lou != null ? '$titleText · #${bookmark.lou} 楼' : titleText,
      onSelected: handleAction,
      actions: [
        AppMenuAction(
          value: _BookmarkRowAction.openAlternate,
          label: defaultOnlyPost ? '定位到原帖' : '仅看单条回复',
          icon: defaultOnlyPost
              ? AppIcons.article(context)
              : (isApple
                    ? CupertinoIcons.doc_plaintext
                    : Icons.short_text_outlined),
        ),
        AppMenuAction(
          value: _BookmarkRowAction.copyLink,
          label: '复制楼层链接',
          icon: AppIcons.link(context),
        ),
        AppMenuAction(
          value: _BookmarkRowAction.openInBrowser,
          label: '在浏览器中打开',
          icon: isApple ? CupertinoIcons.compass : Icons.open_in_browser,
        ),
        AppMenuAction(
          value: _BookmarkRowAction.delete,
          label: '移除书签',
          icon: AppIcons.delete(context),
          destructive: true,
        ),
      ],
      builder: (context, showMenu, menuButton) => _ReplyBookmarkItemWidget(
        bookmark: bookmark,
        titleText: titleText,
        selected: selected,
        onTap: () => onOpen(defaultOnlyPost),
        onLongPress: showMenu,
        trailing: menuButton,
      ),
    );
  }

  void _showCleanDialog(
    BuildContext context,
    ReplyBookmarkListNotifier notifier,
    EasyRefreshController refreshController,
  ) {
    showDialog<void>(
      context: context,
      builder: (_) => M3ConfirmDialog(
        title: '清空书签',
        content: '确定移除全部本地楼层书签吗？此操作无法撤销。',
        confirmText: '清空',
        destructive: true,
        onConfirm: () {
          notifier
              .clean()
              .then((_) {
                if (context.mounted) {
                  refreshController.resetFooter();
                }
              })
              .catchError((err) {
                AppToast.error(err);
              });
        },
      ),
    );
  }
}

class _ReplyBookmarkItemWidget extends ConsumerWidget {
  const _ReplyBookmarkItemWidget({
    required this.bookmark,
    required this.titleText,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  static final DateFormat _timeFormat = DateFormat('MM-dd HH:mm');

  final ReplyBookmark bookmark;
  final String titleText;
  final bool selected;
  final VoidCallback onTap;
  final GestureLongPressCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (titleSizeMultiple, lineHeight) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.titleSizeMultiple, s.lineHeight),
      ),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;

    final authorName = name_utils.getShowName(bookmark.author ?? '');
    final timeText = bookmark.createdAt > 0
        ? _timeFormat.format(
            DateTime.fromMillisecondsSinceEpoch(bookmark.createdAt),
          )
        : '';

    Widget buildContent(
      ColorScheme effectiveColorScheme,
      TextTheme effectiveTextTheme,
    ) {
      final metaColor = effectiveColorScheme.onSurfaceVariant;
      final baseTitleStyle = effectiveTextTheme.titleMedium?.copyWith(
        fontSize:
            (effectiveTextTheme.titleMedium?.fontSize ?? 16) *
            titleSizeMultiple *
            (isMac ? 0.92 : 1.0),
        height: lineHeight.size,
        color: effectiveColorScheme.onSurface,
        fontWeight: FontWeight.w500,
      );
      final metaStyle = effectiveTextTheme.bodySmall?.copyWith(
        fontSize: isMac ? 11.5 : 12,
        color: metaColor,
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titleText,
            style: baseTitleStyle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (bookmark.excerpt.isNotEmpty) ...[
            SizedBox(height: isMac ? 4 : 6),
            Text(
              bookmark.excerpt,
              style: effectiveTextTheme.bodySmall?.copyWith(
                color: metaColor,
                height: 1.4,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          SizedBox(height: isMac ? 5 : 8),
          Row(
            children: [
              Icon(
                AppIcons.bookmark(context, filled: true),
                size: 13,
                color: effectiveColorScheme.primary,
              ),
              if (bookmark.lou != null) ...[
                const SizedBox(width: 4),
                Text(
                  '#${bookmark.lou} 楼',
                  style: metaStyle?.copyWith(
                    color: effectiveColorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              if (authorName.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    authorName,
                    style: metaStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ] else
                const Spacer(),
              if (timeText.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(timeText, style: metaStyle),
              ],
            ],
          ),
        ],
      );
    }

    if (!isApple) {
      return M3SelectableTopicRow(
        selected: selected,
        onTap: onTap,
        onLongPress: onLongPress,
        trailing: trailing,
        builder: buildContent,
      );
    }

    final selectedBg = isMac
        ? colorScheme.primary.withValues(alpha: 0.14)
        : colorScheme.primary.withValues(alpha: 0.10);
    final body = Padding(
      padding: EdgeInsets.fromLTRB(
        isMac ? 10 : 16,
        isMac ? 9 : 12,
        trailing == null ? (isMac ? 10 : 16) : 4,
        isMac ? 9 : 12,
      ),
      child: trailing == null
          ? buildContent(colorScheme, textTheme)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: buildContent(colorScheme, textTheme)),
                trailing!,
              ],
            ),
    );

    if (isMac) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Material(
              color: selected ? selectedBg : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: body,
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
        Material(
          color: selected ? selectedBg : Colors.transparent,
          child: InkWell(onTap: onTap, onLongPress: onLongPress, child: body),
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
}
