import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_cupertino_refresh.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/app_snack_bar.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/link_actions.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';

typedef _SelectedBookmark = ({int pid, SelectedTopic topic, bool onlyPost});

enum _BookmarkRowAction { openAlternate, copyLink, openInBrowser, delete }

/// 共享的「清空书签」确认弹窗（供 `HomePage` 顶栏与 `ReplyBookmarkListPage` 共用）。
void showClearBookmarksDialog(BuildContext context, WidgetRef ref) {
  showDialog<void>(
    context: context,
    builder: (_) => M3ConfirmDialog(
      title: '清空书签',
      content: '确定移除全部本机保存的楼层书签吗？此操作无法撤销。',
      confirmText: '清空',
      destructive: true,
      onConfirm: () {
        ref.read(replyBookmarksProvider.notifier).clearAll().catchError((err) {
          AppToast.error(err);
          return 0;
        });
      },
    ),
  );
}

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
    final refreshController = useEasyRefreshController();
    final loadStatus = useListLoadStatus();
    final selectedBookmark = useState<_SelectedBookmark?>(null);
    final bookmarkState = ref.watch(replyBookmarksProvider);
    final openMode = ref.watch(
      interfaceSettingsProvider.select((s) => s.bookmarkOpenMode),
    );
    final notifier = ref.read(replyBookmarksProvider.notifier);

    ref.listen<ReplyBookmarksState>(replyBookmarksProvider, (_, next) {
      final currentPid = selectedBookmark.value?.pid;
      if (currentPid != null && !next.contains(currentPid)) {
        selectedBookmark.value = null;
      }
    });

    Future<void> onRefresh() async {
      try {
        await notifier.reload();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
      } catch (err) {
        if (!context.mounted) return;
        final hasData = !ref.read(replyBookmarksProvider).isEmpty;
        final shownInlineError =
            !context.isAppleStyle && loadStatus.fail(err, hasData: hasData);
        if (!shownInlineError) AppToast.error(err);
        refreshController.finishRefresh(IndicatorResult.fail);
      }
    }

    useInitialRefresh(refreshController);

    final isMacDesktop = context.isMacDesktopAppleStyle && showAppBar;
    final currentRoute = ModalRoute.of(context);
    final menuToken = useMemoized(Object.new);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      if (!isMacDesktop) {
        menuCommands.clearListPane(menuToken);
        return null;
      }
      menuCommands.setListPane(
        menuToken,
        MacListPaneMenuSlot(
          onRefresh: () => refreshController.callRefreshImmediately(),
          isActive: () => currentRoute?.isCurrent ?? true,
        ),
      );
      return null;
    }, [isMacDesktop, refreshController, currentRoute]);
    useEffect(() {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      return () => menuCommands.clearListPane(menuToken);
    }, const []);

    Future<void> remove(
      BuildContext hostContext,
      ReplyBookmark bookmark,
    ) async {
      if (selectedBookmark.value?.pid == bookmark.pid) {
        selectedBookmark.value = null;
      }
      try {
        final token = await notifier.removeBookmark(bookmark.pid);
        if (!hostContext.mounted) return;
        AppSnackBar.undo(
          hostContext,
          message: '已移除书签',
          onUndo: () {
            notifier.restoreBookmark(bookmark, expectedToken: token).catchError(
              (err) {
                AppToast.error(err);
                return false;
              },
            );
          },
          onCommit: () {},
        );
      } catch (err) {
        AppToast.error(err);
      }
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
        extendBodyBehindAppBar: true,
        title: const Text('书签'),
        actions: [
          IconButton(
            icon: Icon(AppIcons.delete(paneContext)),
            tooltip: '清空书签',
            onPressed: bookmarkState.isEmpty
                ? null
                : () => showClearBookmarksDialog(paneContext, ref),
          ),
        ],
        body: EasyRefresh(
          controller: refreshController,
          header: paneContext.isAppleStyle
              ? const AppCupertinoRefreshHeader()
              : null,
          onRefresh: onRefresh,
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
                itemBuilder: (context, index) {
                  final bookmark = bookmarkState.bookmarks[index];
                  return _buildBookmarkRow(
                    paneContext,
                    bookmark,
                    defaultOnlyPost: openMode == ReplyOpenMode.singleReply,
                    selected:
                        isTwoPane &&
                        selectedBookmark.value?.pid == bookmark.pid,
                    onOpen: (onlyPost) => openBookmark(
                      paneContext,
                      bookmark,
                      onlyPost: onlyPost,
                      isTwoPane: isTwoPane,
                    ),
                    onRemove: () => remove(paneContext, bookmark),
                  );
                },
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
    ReplyBookmark bookmark, {
    required bool defaultOnlyPost,
    required bool selected,
    required ValueChanged<bool> onOpen,
    required VoidCallback onRemove,
  }) {
    final subjectText = code_utils.unescapeHtml(bookmark.subject).trim();
    final titleText = subjectText.isNotEmpty
        ? subjectText
        : '主题 #${bookmark.tid}';

    Future<void> showMenu(Offset position) async {
      final action = await showAppActionMenu<_BookmarkRowAction>(
        context: context,
        title: bookmark.lou != null
            ? '$titleText · #${bookmark.lou} 楼'
            : titleText,
        globalPosition: position,
        actions: [
          AppMenuAction(
            value: _BookmarkRowAction.openAlternate,
            label: defaultOnlyPost ? '定位到原帖' : '仅看单条回复',
            icon: defaultOnlyPost
                ? AppIcons.article(context)
                : (context.isAppleStyle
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
            icon: AppIcons.browser(context),
          ),
          AppMenuAction(
            value: _BookmarkRowAction.delete,
            label: '移除书签',
            icon: AppIcons.delete(context),
            destructive: true,
          ),
        ],
      );
      if (action == null || !context.mounted) return;
      final ReplyBookmark(:tid, :pid) = bookmark;
      switch (action) {
        case _BookmarkRowAction.openAlternate:
          onOpen(!defaultOnlyPost);
        case _BookmarkRowAction.copyLink:
          await copyLink(
            replyWebUrl(tid: tid, pid: pid),
            label: '楼层链接',
          );
        case _BookmarkRowAction.openInBrowser:
          await openLinkInBrowser(replyWebUrl(tid: tid, pid: pid));
        case _BookmarkRowAction.delete:
          onRemove();
      }
    }

    return _ReplyBookmarkItemWidget(
      key: ValueKey('bookmark-${bookmark.pid}'),
      bookmark: bookmark,
      titleText: titleText,
      selected: selected,
      onTap: () => onOpen(defaultOnlyPost),
      onShowMenu: showMenu,
    );
  }
}

class _ReplyBookmarkItemWidget extends ConsumerWidget {
  const _ReplyBookmarkItemWidget({
    super.key,
    required this.bookmark,
    required this.titleText,
    required this.selected,
    required this.onTap,
    required this.onShowMenu,
  });

  static final DateFormat _timeFormat = DateFormat('MM-dd HH:mm');

  final ReplyBookmark bookmark;
  final String titleText;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset> onShowMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (titleSizeMultiple, titleFontWeight, lineHeight) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (s.titleSizeMultiple, s.titleFontWeight, s.lineHeight),
      ),
    );
    final theme = Theme.of(context);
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
        fontWeight: titleFontWeight.fontWeight,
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
        onShowMenu: onShowMenu,
        builder: buildContent,
      );
    }

    return AppleSelectableTopicRow(
      selected: selected,
      onTap: onTap,
      onShowMenu: onShowMenu,
      child: buildContent(theme.colorScheme, theme.textTheme),
    );
  }
}
