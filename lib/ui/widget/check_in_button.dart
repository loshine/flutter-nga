import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/providers/user/check_in_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 手动签到并提示结果。
Future<void> _checkInManually(WidgetRef ref) async {
  try {
    final result = await ref.read(checkInProvider.notifier).checkIn();
    if (result == null) return;
    if (result.alreadyCheckedIn) {
      AppToast.info('今天已经签到过了');
    } else {
      _showSuccess(result.record);
    }
  } catch (err) {
    AppToast.error(err);
  }
}

/// 已开启自动签到时签到，只在签到成功时提示。
Future<void> runAutoCheckIn(WidgetRef ref) async {
  final result = await ref.read(checkInProvider.notifier).autoCheckIn();
  if (result != null && !result.alreadyCheckedIn) _showSuccess(result.record);
}

void _showSuccess(CheckInRecord record) {
  final days = record.continuedDays;
  AppToast.success(days == null ? '签到成功' : '签到成功，已连续 $days 天');
}

/// 用户卡片上的签到按钮；未登录时不显示。
class CheckInButton extends ConsumerWidget {
  const CheckInButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checkIn = ref.watch(checkInProvider);
    if (checkIn.user == null) return const SizedBox.shrink();
    if (checkIn.isCheckingIn) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: Dimen.spacingL),
        child: _CheckInProgress(size: 20),
      );
    }
    if (checkIn.isCheckedIn) {
      final theme = Theme.of(context);
      final color = theme.colorScheme.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Dimen.spacingS),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.check(context), size: 16, color: color),
            const SizedBox(width: Dimen.spacingXS),
            Text(
              '已签到',
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ],
        ),
      );
    }
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: Dimen.spacingL),
        visualDensity: VisualDensity.compact,
      ),
      onPressed: () => _checkInManually(ref),
      child: const Text('签到'),
    );
  }
}

/// 桌面侧边栏的签到图标按钮；未登录时不显示。
class CheckInIconButton extends ConsumerWidget {
  const CheckInIconButton({super.key});

  static const double _iconSize = 17;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checkIn = ref.watch(checkInProvider);
    if (checkIn.user == null) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    final isIdle = !checkIn.isCheckingIn && !checkIn.isCheckedIn;
    return IconButton(
      tooltip: checkIn.isCheckingIn
          ? '签到中'
          : checkIn.isCheckedIn
          ? '已签到'
          : '签到',
      icon: checkIn.isCheckingIn
          ? const _CheckInProgress(size: _iconSize)
          : Icon(
              AppIcons.checkIn(context, done: checkIn.isCheckedIn),
              size: _iconSize,
              color: checkIn.isCheckedIn
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
      onPressed: isIdle ? () => _checkInManually(ref) : null,
    );
  }
}

class _CheckInProgress extends StatelessWidget {
  const _CheckInProgress({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '签到中',
    child: AppActivityIndicator(radius: size / 2, strokeWidth: 2),
  );
}
