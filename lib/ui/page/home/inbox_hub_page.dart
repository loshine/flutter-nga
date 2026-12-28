import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/conversation/conversation_list_page.dart';
import 'package:flutter_nga/ui/page/notification/notification_list_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';

/// 顶级「消息」Tab 聚合页：分段切换「短消息」与「提醒信息」，各自展示未读计数。
class InboxHubPage extends HookConsumerWidget {
  const InboxHubPage({super.key, this.showSegmentedBar = true});

  final bool showSegmentedBar;

  static List<AppSegment<int>> _buildSegments(WidgetRef ref) {
    final userInfo = ref.watch(homeDrawerHeaderProvider);
    ref.watch(unreadCountProvider);
    final unread = ref
        .read(unreadCountProvider.notifier)
        .countsFor(userInfo?.uid);
    return [
      AppSegment(
        value: 0,
        label: unread.messages > 0 ? '短消息 (${unread.messages})' : '短消息',
      ),
      AppSegment(
        value: 1,
        label: unread.notifications > 0 ? '提醒 (${unread.notifications})' : '提醒',
      ),
    ];
  }

  /// Apple 端嵌入 [AppTopBar.bottom] 的分段栏，使下方列表可从统一液态玻璃顶栏后滚过。
  static PreferredSizeWidget buildAppleBottomBar(
    BuildContext context,
    WidgetRef ref,
  ) {
    final tab = ref.watch(inboxHubTabProvider);
    final segments = _buildSegments(ref);
    return PreferredSize(
      preferredSize: const Size.fromHeight(44),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AppSegmentedControl<int>(
              segments: segments,
              selected: tab,
              onChanged: (next) =>
                  ref.read(inboxHubTabProvider.notifier).setTab(next),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(inboxHubTabProvider);
    final accountSession = ref.watch(accountSessionVersionProvider);
    // 拉取提醒会让服务端清零未读数，首次切到「提醒」后才加载，避免角标提前消失
    final notificationsSession = useRef<int?>(null);
    if (tab == 1) notificationsSession.value = accountSession;
    final colorScheme = Theme.of(context).colorScheme;
    final segments = showSegmentedBar ? _buildSegments(ref) : null;

    return Column(
      children: [
        if (segments != null) ...[
          Container(
            color: colorScheme.surface,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: AppSegmentedControl<int>(
                  segments: segments,
                  selected: tab,
                  onChanged: (next) =>
                      ref.read(inboxHubTabProvider.notifier).setTab(next),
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
              ConversationListPage(
                key: ValueKey('inbox-conversations-$accountSession'),
                embedded: true,
                showAppBar: false,
              ),
              if (notificationsSession.value == accountSession)
                NotificationListPage(
                  key: ValueKey('inbox-notifications-$accountSession'),
                  embedded: true,
                  showAppBar: false,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
