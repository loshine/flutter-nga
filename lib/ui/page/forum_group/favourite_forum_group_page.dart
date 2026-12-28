import 'dart:math' as math;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/forum_grid_item_widget.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/scroll_to_top.dart';

class FavouriteForumGroupPage extends StatefulHookConsumerWidget {
  const FavouriteForumGroupPage({super.key, this.scrollToTop, this.onForumTap});

  final ScrollToTopSignal? scrollToTop;
  final ValueChanged<Forum>? onForumTap;

  @override
  ConsumerState<FavouriteForumGroupPage> createState() =>
      _FavouriteForumGroupState();
}

class _FavouriteForumGroupState extends ConsumerState<FavouriteForumGroupPage> {
  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(favouriteForumListProvider.notifier);
    final scrollController = useScrollToTopController(widget.scrollToTop);
    usePostFrameEffect(() {
      notifier.refresh().catchError(AppToast.error);
    });

    final state = ref.watch(favouriteForumListProvider);
    final forums = state.forums;
    final mediaPadding = MediaQuery.paddingOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= kCompactBreakpoint;
        final useAppleCards = context.isAppleStyle && isWide;
        final baseHorizontal = useAppleCards
            ? 20.0
            : (isWide ? Dimen.spacingL : 0.0);
        final showStatusView =
            !context.isAppleStyle &&
            forums.isEmpty &&
            state.isInitialized &&
            !state.isSyncing;
        return Stack(
          children: [
            EasyRefresh.builder(
              header: context.isAppleStyle
                  ? const CupertinoHeader()
                  : const M3ExpressiveRefreshHeader(),
              footer: const NotLoadFooter(),
              onRefresh: () async {
                try {
                  await notifier.refresh();
                } catch (error) {
                  AppToast.error(error);
                }
              },
              childBuilder: (context, physics) => showStatusView
                  ? CustomScrollView(
                      controller: scrollController,
                      physics: physics,
                      slivers: [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: EdgeInsets.only(
                              bottom:
                                  mediaPadding.bottom +
                                  AppScaffold.materialFabClearance,
                            ),
                            child: state.error != null
                                ? ListStatusView.error(
                                    state.error!,
                                    onRetry: () => notifier
                                        .refresh()
                                        .catchError(AppToast.error),
                                  )
                                : const ListStatusView(
                                    icon: Icons.star_outline,
                                    message: '暂无收藏版块\n可在版块页点击星标收藏或点右下角添加',
                                  ),
                          ),
                        ),
                      ],
                    )
                  : context.isAppleStyle
                  ? CustomScrollView(
                      controller: scrollController,
                      physics: physics,
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            math.max(baseHorizontal, mediaPadding.left),
                            useAppleCards ? 16 : (isWide ? Dimen.spacingS : 0),
                            math.max(baseHorizontal, mediaPadding.right),
                            mediaPadding.bottom + 16,
                          ),
                          sliver: SliverAppleForumGrid(
                            availableWidth: constraints.maxWidth,
                            contentWidth: math.max(
                              0.0,
                              constraints.maxWidth -
                                  math.max(baseHorizontal, mediaPadding.left) -
                                  math.max(baseHorizontal, mediaPadding.right),
                            ),
                            useAppleCards: useAppleCards,
                            itemCount: forums.length,
                            itemBuilder: (_, index) => ForumGridItemWidget(
                              forums[index],
                              cardStyle: useAppleCards,
                              onTap: widget.onForumTap != null
                                  ? () => widget.onForumTap!(forums[index])
                                  : null,
                              onLongPress: () =>
                                  _showDeleteDialog(notifier, forums[index]),
                              onSecondaryTapDown: (_) =>
                                  _showDeleteDialog(notifier, forums[index]),
                            ),
                          ),
                        ),
                      ],
                    )
                  : GridView.builder(
                      controller: scrollController,
                      physics: physics,
                      padding: EdgeInsets.fromLTRB(
                        math.max(baseHorizontal, mediaPadding.left),
                        isWide ? Dimen.spacingS : 0,
                        math.max(baseHorizontal, mediaPadding.right),
                        mediaPadding.bottom + AppScaffold.materialFabClearance,
                      ),
                      gridDelegate: buildForumGridDelegate(
                        availableWidth: constraints.maxWidth,
                        isWide: isWide,
                        useAppleCards: false,
                        textScaler: MediaQuery.textScalerOf(context),
                      ),
                      itemCount: forums.length,
                      itemBuilder: (_, index) => ForumGridItemWidget(
                        forums[index],
                        cardStyle: false,
                        onTap: widget.onForumTap != null
                            ? () => widget.onForumTap!(forums[index])
                            : null,
                        onLongPress: () =>
                            _showDeleteDialog(notifier, forums[index]),
                        onSecondaryTapDown: (_) =>
                            _showDeleteDialog(notifier, forums[index]),
                      ),
                    ),
            ),
            if (state.isSyncing && forums.isEmpty)
              const Center(child: AppActivityIndicator()),
          ],
        );
      },
    );
  }

  void _showDeleteDialog(FavouriteForumListNotifier notifier, Forum forum) {
    showDialog(
      context: context,
      builder: (dialogContext) => Consumer(
        builder: (context, ref, _) {
          final isBusy = ref.watch(favouriteForumBusyProvider(forum.identity));
          final colorScheme = Theme.of(context).colorScheme;
          return M3Dialog(
            title: '移除收藏版块',
            content: Text(
              '确定从我的收藏中移除「${forum.name}」吗？',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            actions: [
              TextButton(
                onPressed: isBusy
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.error,
                  foregroundColor: colorScheme.onError,
                ),
                onPressed: isBusy
                    ? null
                    : () async {
                        try {
                          await notifier.delete(forum);
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop();
                          }
                        } catch (error) {
                          AppToast.error(error);
                        }
                      },
                child: const Text('移除'),
              ),
            ],
          );
        },
      ),
    );
  }
}
