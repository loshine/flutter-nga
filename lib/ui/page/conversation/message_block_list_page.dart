import 'package:easy_refresh/easy_refresh.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/message/message_block_list_provider.dart';
import 'package:flutter_nga/providers/message/send_message_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/send_message/contact_edit_dialog.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/route.dart';

/// 短消息屏蔽列表：被屏蔽的用户无法与你对话。
class MessageBlockListPage extends HookConsumerWidget {
  const MessageBlockListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refreshController = useEasyRefreshController();
    final loadStatus = useListLoadStatus();
    final users = ref.watch(messageBlockListProvider);
    final notifier = ref.read(messageBlockListProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;

    Future<void> onRefresh() async {
      try {
        await notifier.refresh();
        if (!context.mounted) return;
        loadStatus.succeed();
        refreshController.finishRefresh();
      } catch (err) {
        if (!context.mounted) return;
        refreshController.finishRefresh(IndicatorResult.fail);
        final hasData = ref.read(messageBlockListProvider).isNotEmpty;
        if (!loadStatus.fail(err, hasData: hasData)) AppToast.error(err);
      }
    }

    void add() {
      showDialog<void>(
        context: context,
        builder: (_) => ContactEditDialog(
          title: '屏蔽用户',
          callback: (text) async {
            final input = splitMessageUsers(text);
            if (input.isEmpty) {
              throw '请输入有效的 UID 或用户名';
            }
            final message = await notifier.add(input);
            AppToast.success(message ?? '已屏蔽');
          },
        ),
      );
    }

    useInitialRefresh(refreshController);

    return AppScaffold(
      title: const Text('屏蔽用户'),
      body: EasyRefresh(
        controller: refreshController,
        onRefresh: onRefresh,
        child: ListStatusSwitcher(
          status: loadStatus,
          isEmpty: users.isEmpty,
          emptyMessage: '未屏蔽任何用户\n被屏蔽的用户无法与你发起或回复对话',
          emptyIcon: Icons.person_off_outlined,
          onRetry: refreshController.callRefreshImmediately,
          child: ReadableListPadding(
            builder: (context, padding) => ListView.separated(
              padding: AppScaffold.applyMaterialFabClearance(
                context,
                isApple
                    ? padding
                    : padding +
                          const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
              ),
              itemCount: users.length,
              separatorBuilder: (_, _) => isApple
                  ? Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 16,
                      color: colorScheme.outlineVariant,
                    )
                  : const SizedBox(height: kM3SegmentedCardGap),
              itemBuilder: (context, index) {
                final user = users[index];
                Future<void> unblock() async {
                  try {
                    final message = await notifier.remove(user);
                    AppToast.success(message ?? '已解除屏蔽');
                  } catch (err) {
                    AppToast.error(err);
                  }
                }

                final tile = ListTile(
                  title: Text(user.username),
                  subtitle: Text('UID: ${user.uid}'),
                  onTap: () => Routes.navigateTo(
                    context,
                    "${Routes.USER}?uid=${user.uid}",
                  ),
                  trailing: isApple
                      ? TextButton(
                          onPressed: unblock,
                          child: const Text('解除屏蔽'),
                        )
                      : FilledButton.tonal(
                          onPressed: unblock,
                          child: const Text('解除屏蔽'),
                        ),
                );
                if (isApple) return tile;
                return M3SegmentedCardItem(
                  index: index,
                  count: users.length,
                  child: tile,
                );
              },
            ),
          ),
        ),
      ),
      primaryAction: AppPrimaryAction(
        tooltip: '屏蔽用户',
        onPressed: add,
        icon: const Icon(Icons.person_off_outlined),
        appleIcon: Icon(AppIcons.add(context)),
      ),
    );
  }
}
