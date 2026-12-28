import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/ui/page/bookmark/reply_bookmark_list_page.dart';
import 'package:flutter_nga/ui/page/favourite_topic_list/favourite_topic_list_page.dart';
import 'package:flutter_nga/ui/page/history/topic_history_list_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';

const _librarySegments = [
  AppSegment(value: 0, label: '帖子收藏'),
  AppSegment(value: 1, label: '书签'),
  AppSegment(value: 2, label: '浏览历史'),
];

/// Apple 端嵌入 [AppTopBar.bottom] 的「收藏」分段栏；独立订阅 provider，避免驱动首页整页重建。
class LibraryHubBottomBar extends ConsumerWidget
    implements PreferredSizeWidget {
  const LibraryHubBottomBar({super.key});

  @override
  Size get preferredSize =>
      const Size.fromHeight(AppSegmentedTopBarBottom.barHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref
        .watch(libraryHubTabProvider)
        .clamp(0, _librarySegments.length - 1);
    return AppSegmentedTopBarBottom<int>(
      segments: _librarySegments,
      selected: tab,
      onChanged: (next) =>
          ref.read(libraryHubTabProvider.notifier).setTab(next),
    );
  }
}

/// 顶级「收藏」Tab 聚合页：分段切换「帖子收藏」「书签」与「浏览历史」。
class LibraryHubPage extends ConsumerWidget {
  const LibraryHubPage({super.key, this.showSegmentedBar = true});

  final bool showSegmentedBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref
        .watch(libraryHubTabProvider)
        .clamp(0, _librarySegments.length - 1);
    final accountSession = ref.watch(accountSessionVersionProvider);

    return Column(
      children: [
        if (showSegmentedBar)
          AppSegmentedHeaderBar<int>(
            segments: _librarySegments,
            selected: tab,
            onChanged: (next) =>
                ref.read(libraryHubTabProvider.notifier).setTab(next),
          ),
        Expanded(
          child: IndexedStack(
            index: tab,
            children: [
              FavouriteTopicListPage(
                key: ValueKey('library-fav-topics-$accountSession'),
                embedded: true,
                showAppBar: false,
              ),
              const ReplyBookmarkListPage(embedded: true, showAppBar: false),
              const TopicHistoryListPage(embedded: true, showAppBar: false),
            ],
          ),
        ),
      ],
    );
  }
}
