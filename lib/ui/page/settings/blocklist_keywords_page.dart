import 'package:material_ui/material_ui.dart';

import 'blocklist_items_page.dart';

class BlocklistKeywordsPage extends StatelessWidget {
  const BlocklistKeywordsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocklistItemsPage(
      title: "屏蔽关键词",
      deleteAllTooltip: "删除所有屏蔽关键词",
      deleteAllTitle: "删除所有屏蔽关键词",
      deleteAllContent: "将清空全部屏蔽关键词并同步到账号，此操作不可恢复。",
      emptyIcon: Icons.block_outlined,
      emptyMessage: '暂无屏蔽关键词',
      keyPrefix: 'block-word-',
      removeMessageBuilder: (word) => '已移除屏蔽关键词「$word」',
      addTooltip: "添加屏蔽关键词",
      addDialogTitle: "添加屏蔽关键词",
      addDialogHint: "需要屏蔽的关键词",
      selectItems: (state) => state.blockWordList,
      hasPendingDeletion: (notifier) => notifier.hasPendingWordDeletion,
      commitAllDeletions: (notifier) =>
          notifier.commitAllPendingWordDeletions(),
      removeLocally: (notifier, word) => notifier.removeWordLocally(word),
      undoDeletion: (notifier, word) => notifier.undoWordDeletion(word),
      commitDeletion: (notifier, word) => notifier.commitWordDeletion(word),
      deleteAll: (notifier) => notifier.deleteAllWords(),
      addItem: (notifier, word) => notifier.addWord(word),
    );
  }
}
