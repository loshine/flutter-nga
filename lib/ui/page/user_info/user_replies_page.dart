import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/user/user_replies_provider.dart';
import 'package:flutter_nga/ui/page/user_info/user_reply_list_item_widget.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';

class UserRepliesPage extends HookConsumerWidget {
  final int uid;
  final String username;

  const UserRepliesPage({super.key, required this.uid, required this.username});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController(controlFinishLoad: true);
    final loadStatus = useListLoadStatus();
    final selectedReply =
        useValueNotifier<({SelectedTopic topic, int? pid, bool onlyPost})?>(
          null,
        );
    final state = ref.watch(userRepliesProvider(uid));
    final notifier = ref.read(userRepliesProvider(uid).notifier);

    Future<void> onRefresh() async {
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
        refreshController.resetFooter();
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishRefresh(IndicatorResult.fail);
        final hasData = ref.read(userRepliesProvider(uid)).list.isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
      }
    }

    Future<void> onLoading() async {
      try {
        final next = await notifier.loadMore();
        if (!context.mounted) return;
        if (next.list.length == next.page * next.size) {
          refreshController.finishLoad();
        } else {
          refreshController.finishLoad(IndicatorResult.noMore);
        }
      } catch (err, stack) {
        if (!context.mounted) return;
        AppToast.error(err);
        debugPrintStack(stackTrace: stack);
        refreshController.finishLoad(IndicatorResult.fail);
      }
    }

    useInitialRefresh(refreshController);

    void selectReply(Topic topic, {bool locateReply = true}) {
      final tid = topic.tid;
      if (tid == null) return;
      final pid = locateReply ? topic.reply?.validPid : null;
      final replyOpenMode = ref.read(interfaceSettingsProvider).replyOpenMode;
      selectedReply.value = (
        topic: (
          tid: tid,
          fid: topic.fid,
          subject: topic.subject,
          authorid: null,
        ),
        pid: pid,
        onlyPost: pid != null && replyOpenMode == ReplyOpenMode.singleReply,
      );
    }

    return MasterDetailLayout(
      masterBuilder: (context, isTwoPane) => AppScaffold(
        title: Text("$username发布的回复"),
        body: EasyRefresh(
          controller: refreshController,
          triggerAxis: Axis.vertical,
          onRefresh: onRefresh,
          onLoad: state.enablePullUp ? onLoading : null,
          child: ListStatusSwitcher(
            status: loadStatus,
            isEmpty: state.list.isEmpty,
            emptyMessage: '暂无回复',
            emptyIcon: Icons.chat_bubble_outline,
            onRetry: refreshController.callRefreshImmediately,
            child: ReadableListPadding(
              builder: (context, padding) => ListView.builder(
                padding: padding,
                itemCount: state.list.length,
                itemBuilder: (context, index) {
                  final topic = state.list[index];
                  if (!isTwoPane) {
                    return UserReplyListItemWidget(topic: topic);
                  }
                  final itemPid = topic.reply?.validPid;
                  return ValueListenableBuilder(
                    valueListenable: selectedReply,
                    builder: (context, current, _) {
                      final isSelected =
                          current != null &&
                          current.topic.tid == topic.tid &&
                          current.pid == itemPid;
                      return UserReplyListItemWidget(
                        topic: topic,
                        selected: isSelected,
                        onTap: () => selectReply(topic),
                        onOpenTopic: () =>
                            selectReply(topic, locateReply: false),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
      detailBuilder: (context) => ValueListenableBuilder(
        valueListenable: selectedReply,
        builder: (context, current, _) => TopicDetailPane(
          selected: current?.topic,
          initialPage: current != null && current.pid == null ? 1 : null,
          targetPid: current?.pid,
          onlyPost: current?.onlyPost ?? false,
          emptySubtitle: '从左侧选择一条回复查看详情',
          onClose: () => selectedReply.value = null,
        ),
      ),
    );
  }
}
