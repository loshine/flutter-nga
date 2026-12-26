import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/notification/background_notification_provider.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';

/// 选择后台检查未读消息的间隔。
class NotificationIntervalSelectionDialog extends ConsumerWidget {
  const NotificationIntervalSelectionDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const NotificationIntervalSelectionDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      backgroundNotificationProvider.select((s) => s.intervalMinutes),
    );
    return M3SelectionDialogFrame(
      embedded: true,
      topPadding: 20,
      child: M3SelectionSheet(
        title: '检查间隔',
        children: [
          for (final minutes in BackgroundNotificationNotifier.intervalOptions)
            M3SelectionOptionTile(
              title: '$minutes 分钟',
              selected: minutes == selected,
              onTap: () => ref
                  .read(backgroundNotificationProvider.notifier)
                  .setInterval(minutes),
            ),
        ],
      ),
    );
  }
}
