import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/hooks/list_load_status.dart';
import 'package:flutter_nga/utils/route.dart';

/// 列表空状态 / 加载失败状态：图标 + 文案 + 可选操作按钮（默认重试，未登录时跳转登录）。
class ListStatusView extends StatelessWidget {
  const ListStatusView({
    super.key,
    required this.icon,
    required this.message,
    this.onRetry,
    this.actionLabel,
    this.onAction,
    this.scrollable = false,
  }) : _isAuthError = false;

  /// 首次加载失败：展示错误原因；未登录错误展示「去登录」，其余错误展示「重试」。
  ListStatusView.error(
    Object error, {
    super.key,
    this.onRetry,
    this.onAction,
    this.scrollable = false,
  }) : _isAuthError = isAuthRequiredError(error),
       icon = isAuthRequiredError(error)
           ? Icons.lock_outline
           : Icons.cloud_off_outlined,
       message = errorMessage(error, fallback: '加载失败'),
       actionLabel = isAuthRequiredError(error) ? '去登录' : '重试';

  final IconData icon;
  final String message;
  final VoidCallback? onRetry;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool scrollable;
  final bool _isAuthError;

  Future<void> _handleDefaultLogin(BuildContext context) async {
    await Routes.navigateTo(context, Routes.LOGIN);
    if (context.mounted) {
      onRetry?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final VoidCallback? effectiveAction = _isAuthError
        ? (onAction ?? () => _handleDefaultLogin(context))
        : (onAction ?? onRetry);
    final label = actionLabel ?? (_isAuthError ? '去登录' : '重试');

    final content = Center(
      child: Padding(
        padding: const EdgeInsets.all(Dimen.spacingXL),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isApple)
              Icon(
                AppIcons.resolve(context, icon),
                size: 56,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              )
            else
              Container(
                width: 80,
                height: 80,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: colorScheme.secondaryContainer,
                  shape: MaterialShapeBorder(shape: MaterialShapes.softBurst),
                ),
                child: Icon(
                  AppIcons.resolve(context, icon),
                  size: 36,
                  color: colorScheme.onSecondaryContainer,
                ),
              ),
            const SizedBox(height: Dimen.spacingL),
            Text(
              message,
              textAlign: TextAlign.center,
              style: isApple
                  ? textTheme.bodyLarge?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    )
                  : textTheme.titleMediumEmphasizedOrBold?.copyWith(
                      color: colorScheme.onSurface,
                    ),
            ),
            if (effectiveAction != null) ...[
              const SizedBox(height: Dimen.spacingL),
              if (_isAuthError)
                FilledButton.icon(
                  onPressed: effectiveAction,
                  icon: Icon(AppIcons.login(context)),
                  label: Text(label),
                )
              else
                FilledButton.tonal(
                  onPressed: effectiveAction,
                  child: Text(label),
                ),
            ],
          ],
        ),
      ),
    );
    if (!scrollable) return content;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight
                ? math.max(0, constraints.maxHeight - bottomPadding)
                : 0,
          ),
          child: content,
        ),
      ),
    );
  }
}

/// 在列表与空 / 错误状态之间切换，用作 `EasyRefresh` 的 child。
///
/// - 有数据：显示 [child]；
/// - 首次加载失败（[ListLoadStatus.error] 非空且无数据）：显示错误与重试/去登录；
/// - 加载完成但没有数据：显示 [emptyMessage]，同样可重试；
/// - 首次加载中：显示 [child]（空列表），由下拉刷新头提示进度。
///
/// 状态视图放在可滚动容器里并撑满剩余高度，仍可下拉刷新。
class ListStatusSwitcher extends StatelessWidget {
  const ListStatusSwitcher({
    super.key,
    required this.status,
    required this.isEmpty,
    required this.emptyMessage,
    this.emptyIcon = Icons.inbox_outlined,
    this.onRetry,
    this.onLogin,
    required this.child,
  });

  final ListLoadStatus status;
  final bool isEmpty;
  final String emptyMessage;
  final IconData emptyIcon;
  final VoidCallback? onRetry;
  final VoidCallback? onLogin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isEmpty) return child;
    final error = status.error;
    final Widget view;
    if (error != null) {
      view = ListStatusView.error(error, onRetry: onRetry, onAction: onLogin);
    } else if (status.loaded) {
      view = ListStatusView(
        icon: emptyIcon,
        message: emptyMessage,
        onRetry: onRetry,
      );
    } else {
      return child;
    }
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    // 不显式覆写 physics，保留外层 EasyRefresh 通过 ScrollConfiguration 注入的
    // _ERScrollPhysics，确保空态/错误态支持下拉刷新与「重试」触发 callRefreshImmediately。
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomPadding),
            child: view,
          ),
        ),
      ],
    );
  }
}
