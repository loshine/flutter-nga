import 'package:material_ui/material_ui.dart';

import 'blocklist_items_page.dart';

class BlocklistUsersPage extends StatelessWidget {
  const BlocklistUsersPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocklistItemsPage(
      title: "屏蔽用户",
      deleteAllTooltip: "删除所有屏蔽用户",
      deleteAllTitle: "删除所有屏蔽用户",
      deleteAllContent: "将清空全部屏蔽用户并同步到账号，此操作不可恢复。",
      emptyIcon: Icons.person_off_outlined,
      emptyMessage: '暂无屏蔽用户',
      keyPrefix: 'block-user-',
      removeMessageBuilder: (user) => '已移除屏蔽用户「$user」',
      addTooltip: "添加屏蔽用户",
      addDialogTitle: "添加屏蔽用户",
      addDialogHint: "UID 或 用户名",
      selectItems: (state) => state.blockUserList,
      hasPendingDeletion: (notifier) => notifier.hasPendingUserDeletion,
      commitAllDeletions: (notifier) =>
          notifier.commitAllPendingUserDeletions(),
      removeLocally: (notifier, user) => notifier.removeUserLocally(user),
      undoDeletion: (notifier, user) => notifier.undoUserDeletion(user),
      commitDeletion: (notifier, user) => notifier.commitUserDeletion(user),
      deleteAll: (notifier) => notifier.deleteAllUsers(),
      addItem: (notifier, user) => notifier.addUser(user),
    );
  }
}
