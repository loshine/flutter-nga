import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/money_span.dart';

/// 匿名发布的费用，以铜币计。
const anonymousTopicCost = 5000;
const anonymousReplyCost = 100;

/// 开启匿名前的确认弹窗：说明费用与处罚规则，并实时查询当前账号的铜币余额。
///
/// 余额不足时不能开启；查询失败时仍可开启，由服务端在提交时判断。
class AnonymousConfirmDialog extends HookConsumerWidget {
  const AnonymousConfirmDialog({super.key, required this.isNewTopic});

  final bool isNewTopic;

  /// 确认开启时返回 `true`。
  static Future<bool> show(
    BuildContext context, {
    required bool isNewTopic,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AnonymousConfirmDialog(isNewTopic: isNewTopic),
    );
    return confirmed ?? false;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = useFuture(useMemoized(() => _loadBalance(ref)));
    final cost = isNewTopic ? anonymousTopicCost : anonymousReplyCost;
    final money = balance.data;
    final loading = balance.connectionState != ConnectionState.done;
    final insufficient = money != null && money < cost;

    final balanceSpans = switch (money) {
      _ when loading => const [TextSpan(text: '当前余额查询中…')],
      null => const [TextSpan(text: '余额获取失败，铜币不足时会发布失败。')],
      _ => [
        TextSpan(text: insufficient ? '铜币不足，当前余额 ' : '当前余额 '),
        moneySpan(money),
        TextSpan(text: insufficient ? '，无法开启匿名。' : '。'),
      ],
    };

    return M3ConfirmDialog.rich(
      title: '开启匿名？',
      contentSpan: TextSpan(
        children: [
          TextSpan(text: '匿名${isNewTopic ? '发布主题' : '回复'}需要 '),
          coinSpan(cost, Coin.copper),
          const TextSpan(text: '。\n'),
          TextSpan(
            children: balanceSpans,
            style: insufficient
                ? TextStyle(color: Theme.of(context).colorScheme.error)
                : null,
          ),
          // 处罚提醒与网页版编辑器的原文一致。
          const TextSpan(text: '\n\n匿名发布的内容如果违反版规将会加重处罚\n\n因为很重要所以再说一次，'),
          const TextSpan(
            text: '加 重 处 罚',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      confirmText: '开启',
      confirmEnabled: !loading && !insufficient,
    );
  }

  static Future<int> _loadBalance(WidgetRef ref) async {
    final repository = ref.read(userRepositoryProvider);
    final user = await repository.getDefaultUser();
    if (user == null) throw StateError('未登录');
    final money = (await repository.getUserInfoByUid(user.uid)).money;
    if (money == null) throw const FormatException('用户信息缺少铜币余额');
    return money;
  }
}
