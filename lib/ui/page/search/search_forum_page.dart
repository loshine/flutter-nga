import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/search/search_forum_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

class SearchForumPage extends StatelessWidget {
  const SearchForumPage(this.keyword, {super.key});

  final String keyword;

  @override
  Widget build(BuildContext context) {
    return _SearchForumBody(key: ValueKey(keyword), keyword: keyword);
  }
}

class _SearchForumBody extends HookConsumerWidget {
  const _SearchForumBody({super.key, required this.keyword});

  final String keyword;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController();
    final loadStatus = useListLoadStatus();
    final forums = ref.watch(searchForumProvider(keyword));
    final notifier = ref.read(searchForumProvider(keyword).notifier);

    Future<void> onRefresh() async {
      try {
        await notifier.search();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishRefresh(IndicatorResult.fail);
        final hasData = ref.read(searchForumProvider(keyword)).isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
      }
    }

    useInitialRefresh(refreshController);

    return AppScaffold(
      title: Text("搜索版块: $keyword"),
      body: EasyRefresh(
        controller: refreshController,
        onRefresh: onRefresh,
        child: ListStatusSwitcher(
          status: loadStatus,
          isEmpty: forums.isEmpty,
          emptyMessage: '暂无匹配的版块',
          emptyIcon: Icons.search_off_outlined,
          onRetry: refreshController.callRefreshImmediately,
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= kCompactBreakpoint) {
                final bottomPadding = MediaQuery.paddingOf(context).bottom;
                final padding = readableListPadding(
                  constraints.maxWidth,
                  base: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomPadding),
                  maxWidth: 1120,
                );
                final gridMainAxisExtent = context.isAppleStyle
                    ? 64.0
                    : math.max(
                        64.0,
                        MediaQuery.textScalerOf(context)
                                    .scale(Dimen.bodyLarge) *
                                1.5 +
                            40.0,
                      );
                return GridView.builder(
                  padding: padding,
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisExtent: gridMainAxisExtent,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: forums.length,
                  itemBuilder: (_, index) =>
                      _buildForumCard(context, forums[index]),
                );
              }
              final isApple = context.isAppleStyle;
              return ReadableListPadding(
                builder: (context, padding) => ListView.separated(
                  padding: isApple
                      ? padding
                      : padding.add(
                          const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                  separatorBuilder: (_, _) => isApple
                      ? const SizedBox.shrink()
                      : const SizedBox(height: kM3SegmentedCardGap),
                  itemBuilder: (_, index) => _buildForumWidget(
                    context,
                    forums[index],
                    index: index,
                    count: forums.length,
                  ),
                  itemCount: forums.length,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildForumCard(BuildContext context, Forum forum) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: context.isAppleStyle
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(
        context.isAppleStyle ? Dimen.radiusM : Dimen.radiusL,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openForum(context, forum),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _ForumIcon(forum, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  forum.name,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(
                AppIcons.chevronRight(context),
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildForumWidget(
    BuildContext context,
    Forum forum, {
    required int index,
    required int count,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final nameStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w500,
      color: colorScheme.onSurface,
    );
    if (!context.isAppleStyle) {
      return M3SegmentedCardItem(
        index: index,
        count: count,
        child: ListTile(
          leading: _ForumIcon(forum, size: 40),
          title: Text(forum.name, style: nameStyle),
          trailing: Icon(
            AppIcons.chevronRight(context),
            color: colorScheme.onSurfaceVariant,
          ),
          onTap: () => _openForum(context, forum),
        ),
      );
    }
    return InkWell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                _ForumIcon(forum, size: 36, radius: 8),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    forum.name,
                    style: nameStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  AppIcons.chevronRight(context),
                  size: 16,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
                ),
              ],
            ),
          ),
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: 64,
            color: colorScheme.outlineVariant,
          ),
        ],
      ),
      onTap: () => _openForum(context, forum),
    );
  }

  void _openForum(BuildContext context, Forum forum) {
    Routes.navigateToWithParams(context, Routes.FORUM_DETAIL, {
      'fid': '${forum.fid}',
      'name': forum.name,
      'type': '${forum.type}',
    });
  }
}

class _ForumIcon extends StatelessWidget {
  const _ForumIcon(this.forum, {required this.size, this.radius = 10});

  final Forum forum;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final iconUrl = forum.getIconUrl();
    final fallback = Image.asset(
      'images/default_forum_icon.png',
      width: size,
      height: size,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        width: size,
        height: size,
        fit: BoxFit.cover,
        imageUrl: iconUrl,
        memCacheWidth: picture_utils.resolveImageMemCacheExtent(
          size,
          dpr,
          url: iconUrl,
        ),
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}
