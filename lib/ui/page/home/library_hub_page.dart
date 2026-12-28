import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/bookmark/reply_bookmark_list_page.dart';
import 'package:flutter_nga/ui/page/favourite_topic_list/favourite_topic_list_page.dart';
import 'package:flutter_nga/ui/page/history/topic_history_list_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';

/// 顶级「收藏」Tab 聚合页：分段切换「帖子收藏」「书签」与「浏览历史」。
class LibraryHubPage extends ConsumerWidget {
  const LibraryHubPage({super.key, this.showSegmentedBar = true});

  final bool showSegmentedBar;

  static const _segments = [
    AppSegment(value: 0, label: '帖子收藏'),
    AppSegment(value: 1, label: '书签'),
    AppSegment(value: 2, label: '浏览历史'),
  ];

  /// Apple 端嵌入 [AppTopBar.bottom] 的分段栏，使下方列表可从统一液态玻璃顶栏后滚过。
  static PreferredSizeWidget buildAppleBottomBar(
    BuildContext context,
    WidgetRef ref,
  ) {
    final tab = ref.watch(libraryHubTabProvider).clamp(0, _segments.length - 1);
    return PreferredSize(
      preferredSize: const Size.fromHeight(44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AppSegmentedControl<int>(
              segments: _segments,
              selected: tab,
              onChanged: (next) =>
                  ref.read(libraryHubTabProvider.notifier).setTab(next),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(libraryHubTabProvider).clamp(0, _segments.length - 1);
    final accountSession = ref.watch(accountSessionVersionProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        if (showSegmentedBar) ...[
          Container(
            color: colorScheme.surface,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AppSegmentedControl<int>(
                  segments: _segments,
                  selected: tab,
                  onChanged: (next) =>
                      ref.read(libraryHubTabProvider.notifier).setTab(next),
                ),
              ),
            ),
          ),
          if (!context.isAppleStyle) const Divider(height: 1),
        ],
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
