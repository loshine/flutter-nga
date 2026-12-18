import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/providers/user/user_info_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';
import 'package:flutter_nga/ui/widget/info_widget.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/route.dart';

final _registerDateFormat = DateFormat('yyyy-MM-dd');

/// 用户主页：头部展示用户组与统计，入口卡直达发布的主题/回复
class UserInfoPage extends StatefulHookConsumerWidget {
  final String? username;
  final String? uid;

  const UserInfoPage({this.username, this.uid, super.key});

  @override
  ConsumerState<UserInfoPage> createState() => _UserInfoPageState();
}

class _UserInfoPageState extends ConsumerState<UserInfoPage> {
  UserInfoKey get _query => (uid: widget.uid, username: widget.username);

  @override
  Widget build(BuildContext context) {
    final query = _query;
    final loadFinished = useState(false);
    usePostFrameEffect(() {
      loadFinished.value = false;
      ref
          .read(userInfoProvider(query).notifier)
          .load()
          .catchError((err) {
            if (mounted) AppToast.error(err);
            return UserInfoState.initial();
          })
          .whenComplete(() {
            if (mounted) loadFinished.value = true;
          });
    }, [widget.uid, widget.username]);

    final userInfo = ref.watch(userInfoProvider(query));
    final currentUid = ref.watch(currentLoginUidProvider).asData?.value;
    final isApple = context.isAppleStyle;
    final targetUid = userInfo.uid;
    final canSendMessage =
        !userInfo.isLoading &&
        targetUid != null &&
        targetUid > 0 &&
        currentUid != targetUid;
    final showMaterialLoading =
        !isApple &&
        (userInfo.isLoading || (!loadFinished.value && (targetUid ?? 0) <= 0));
    final entryGroup = isApple
        ? _EntryGroup(
            title: '发布',
            children: [
              _EntryTile(
                icon: AppIcons.article(context),
                colorIndex: 0,
                title: '发布的主题',
                subtitle: '查看该用户发布的主题',
                onTap: () => _navigateToList(userInfo, Routes.USER_TOPICS),
              ),
              _EntryTile(
                icon: AppIcons.reply(context),
                colorIndex: 1,
                title: '发布的回复',
                subtitle: '查看该用户发布的回复',
                onTap: () => _navigateToList(userInfo, Routes.USER_REPLIES),
              ),
            ],
          )
        : M3SettingsGroup(
            title: '发布',
            children: [
              M3SettingsTile(
                icon: AppIcons.article(context),
                title: '发布的主题',
                subtitle: '查看该用户发布的主题',
                onTap: () => _navigateToList(userInfo, Routes.USER_TOPICS),
              ),
              M3SettingsTile(
                icon: AppIcons.reply(context),
                title: '发布的回复',
                subtitle: '查看该用户发布的回复',
                onTap: () => _navigateToList(userInfo, Routes.USER_REPLIES),
              ),
            ],
          );

    return AppScaffold(
      title: Text(userInfo.username ?? ""),
      actions: [
        if (canSendMessage)
          IconButton(
            tooltip: '发送短消息',
            icon: Icon(AppIcons.mail(context)),
            onPressed: () => Routes.navigateToWithParams(
              context,
              Routes.SEND_MESSAGE,
              {'mid': '0', 'to': '$targetUid'},
            ),
          ),
      ],
      // 应用栏保持全宽，其余内容在大屏下分左右两栏，中小屏居中收窄。
      body: showMaterialLoading
          ? const Center(child: AppActivityIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= kExpandedBreakpoint;
                final mediaPadding = MediaQuery.paddingOf(context);
                final padding = readableListPadding(
                  constraints.maxWidth,
                  base: isApple ? EdgeInsets.zero : mediaPadding,
                  maxWidth: isWide ? 1120 : kReadableMaxWidth,
                );
                return CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: padding,
                      sliver: isWide
                          ? SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Dimen.spacingS,
                                  vertical: Dimen.spacingS,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 360,
                                      child: Column(
                                        children: [
                                          _HeaderCard(userInfo: userInfo),
                                          entryGroup,
                                          const SizedBox(
                                            height: Dimen.spacingXXL,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: Dimen.spacingS),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: _getBodyWidgets(userInfo),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: _HeaderCard(userInfo: userInfo),
                                ),
                                SliverToBoxAdapter(child: entryGroup),
                                SliverList(
                                  delegate: SliverChildListDelegate(
                                    _getBodyWidgets(userInfo),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  void _navigateToList(UserInfoState userInfo, String route) {
    Routes.navigateTo(
      context,
      "$route?uid=${userInfo.uid}&username=${code_utils.encodeParam(userInfo.username ?? "")}",
    );
  }

  List<Widget> _getBodyWidgets(UserInfoState userInfo) {
    final widgets = <Widget>[
      _SectionCard(
        title: '签名',
        children: [NgaHtml(userInfo.signature ?? "", decorateBlocks: false)],
      ),
      _SectionCard(
        title: '声望',
        subtitle: '表示与 论坛/某版块/某用户 的关系',
        children: _getReputationWidgets(userInfo),
      ),
      _SectionCard(
        title: '管理权限',
        subtitle: '在以下版块担任版主',
        children: _getAdminForumWidgets(userInfo),
      ),
    ];

    if (userInfo.personalForum != null && userInfo.personalForum!.isNotEmpty) {
      widgets.add(
        _SectionCard(
          title: '个人版块',
          subtitle: '个人版块是由用户自己管理的版块',
          children: [
            Builder(
              builder: (context) {
                final entry = userInfo.personalForum!.entries.first;
                return Wrap(
                  spacing: Dimen.spacingS,
                  runSpacing: Dimen.spacingXS,
                  children: [
                    ActionChip(
                      avatar: Icon(AppIcons.forum(context), size: 16),
                      label: Text(entry.value),
                      onPressed: () => Routes.navigateToWithParams(
                        context,
                        Routes.FORUM_DETAIL,
                        {'fid': '${entry.key}', 'name': entry.value},
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      );
    }

    widgets.add(const SizedBox(height: 40));
    return widgets;
  }

  List<Widget> _getAdminForumWidgets(UserInfoState userInfo) {
    if (userInfo.moderatorForums != null &&
        userInfo.moderatorForums!.isNotEmpty) {
      return [
        Builder(
          builder: (context) => Wrap(
            spacing: Dimen.spacingS,
            runSpacing: Dimen.spacingXS,
            children: [
              for (final entry in userInfo.moderatorForums!.entries)
                ActionChip(
                  avatar: Icon(AppIcons.shield(context), size: 16),
                  label: Text(entry.value),
                  onPressed: () => Routes.navigateToWithParams(
                    context,
                    Routes.FORUM_DETAIL,
                    {'fid': '${entry.key}', 'name': entry.value},
                  ),
                ),
            ],
          ),
        ),
      ];
    }
    return [const InfoWidget(title: "", subTitle: "无管理版块")];
  }

  List<Widget> _getReputationWidgets(UserInfoState userInfo) {
    if (userInfo.reputationMap == null) return [];
    return userInfo.reputationMap!.entries
        .map(
          (entry) => InfoWidget(title: "${entry.key}: ", subTitle: entry.value),
        )
        .toList();
  }
}

/// 头部卡片：头像、用户名、用户组与威望/财富/注册时间统计
class _HeaderCard extends StatelessWidget {
  final UserInfoState userInfo;

  const _HeaderCard({required this.userInfo});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Padding(
      padding: EdgeInsets.fromLTRB(isApple ? 16 : 12, 8, isApple ? 16 : 12, 8),
      child: Material(
        color: isApple
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            isApple ? Dimen.radiusM : Dimen.radiusL,
          ),
          side: isApple
              ? BorderSide(color: colorScheme.outlineVariant, width: 0.5)
              : BorderSide.none,
        ),
        child: Padding(
          padding: const EdgeInsets.all(Dimen.spacingL),
          child: Column(
            children: [
              Row(
                children: [
                  AvatarWidget(userInfo.avatar, size: 64),
                  const SizedBox(width: Dimen.spacingL),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!code_utils.isStringEmpty(userInfo.username))
                          _buildCopyable(
                            context,
                            tooltip: '点击复制用户名',
                            text: userInfo.username!,
                            label: '用户名',
                            child: Text(
                              userInfo.username!,
                              style: isApple
                                  ? textTheme.titleMedium?.copyWith(
                                      color: colorScheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    )
                                  : textTheme.titleMediumEmphasizedOrBold
                                        ?.copyWith(
                                          color: colorScheme.onSurface,
                                        ),
                            ),
                          ),
                        if (isApple) const SizedBox(height: Dimen.spacingXS),
                        Wrap(
                          spacing: Dimen.spacingS,
                          runSpacing: Dimen.spacingXS,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (!code_utils.isStringEmpty(userInfo.group))
                              _GroupChip(label: userInfo.group!),
                            _buildUidWidget(context),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimen.spacingL),
              Divider(height: 1, color: colorScheme.outlineVariant),
              const SizedBox(height: Dimen.spacingM),
              Row(
                children: [
                  Expanded(
                    child: _StatItem(
                      label: '威望',
                      value: _formatFame(userInfo.fame),
                    ),
                  ),
                  Expanded(
                    child: _StatItem(
                      label: '财富',
                      value: _formatMoney(userInfo.money),
                    ),
                  ),
                  Expanded(
                    child: _StatItem(
                      label: '注册时间',
                      value: _formatRegisterDate(userInfo.registerDate),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCopyable(
    BuildContext context, {
    required String tooltip,
    required String text,
    required String label,
    required Widget child,
  }) {
    final isApple = context.isAppleStyle;
    final content = isApple
        ? child
        : ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: child,
              ),
            ),
          );
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(isApple ? 4 : Dimen.radiusS),
        onTap: () => _copyText(text, label),
        child: content,
      ),
    );
  }

  Widget _buildUidWidget(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    final uidStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: colorScheme.onSurfaceVariant);
    final uid = userInfo.uid;
    if (uid == null || uid <= 0) {
      return Text('UID: -', style: uidStyle);
    }
    return _buildCopyable(
      context,
      tooltip: '点击复制 UID',
      text: '$uid',
      label: 'UID',
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: isApple ? 2 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('UID: $uid', style: uidStyle),
            const SizedBox(width: 4),
            Icon(
              AppIcons.copy(context),
              size: 13,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    AppToast.success('已复制$label');
  }

  String _formatFame(int? fame) {
    final value = fame ?? 0;
    return value % 10 == 0 ? '${value ~/ 10}' : '${value / 10}';
  }

  /// 财富以铜为单位存储，统计行空间有限，按量级压缩显示
  String _formatMoney(int? money) {
    final value = money ?? 0;
    if (value >= 10000) {
      final gold = value / 10000;
      return gold == gold.truncate()
          ? '${gold.truncate()}金'
          : '${gold.toStringAsFixed(1)}金';
    } else if (value >= 100) {
      return '${value ~/ 100}银';
    } else {
      return '$value铜';
    }
  }

  String _formatRegisterDate(int? registerDate) {
    if (registerDate == null) return '-';
    return _registerDateFormat.format(
      DateTime.fromMillisecondsSinceEpoch(registerDate * 1000),
    );
  }
}

/// 用户组标签
class _GroupChip extends StatelessWidget {
  final String label;

  const _GroupChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Dimen.spacingS,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(Dimen.radiusFull),
      ),
      child: Text(
        label,
        style: textTheme.labelSmall?.copyWith(
          color: colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

/// 头部卡片统计项
class _StatItem extends StatelessWidget {
  final String label;
  final String value;

  const _StatItem({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: isApple
              ? textTheme.titleMedium?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                )
              : textTheme.titleMediumEmphasizedOrBold?.copyWith(
                  color: colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 入口分组：组内条目包裹在一张圆角卡片中，呈分组列表样式
class _EntryGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _EntryGroup({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: isApple
              ? const EdgeInsets.fromLTRB(28, 18, 16, 6)
              : const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            title,
            style: isApple
                ? textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                  )
                : textTheme.titleSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: isApple ? 16 : 12),
          child: Material(
            color: colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                isApple ? Dimen.radiusM : Dimen.radiusL,
              ),
              side: isApple
                  ? BorderSide(color: colorScheme.outlineVariant, width: 0.5)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: _buildItems(colorScheme, isApple)),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildItems(ColorScheme colorScheme, bool isApple) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(
          Divider(
            height: isApple ? 0.5 : 1,
            thickness: isApple ? 0.5 : 1,
            indent: isApple ? 58 : 72,
            endIndent: isApple ? 0 : 16,
            color: colorScheme.outlineVariant,
          ),
        );
      }
      items.add(children[i]);
    }
    return items;
  }
}

/// 入口项，图标容器颜色按 [colorIndex] 在三组容器色间循环
class _EntryTile extends StatelessWidget {
  final IconData icon;
  final int colorIndex;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _EntryTile({
    required this.icon,
    required this.colorIndex,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final containerColors = [
      colorScheme.primaryContainer,
      colorScheme.secondaryContainer,
      colorScheme.tertiaryContainer,
    ];
    final contentColors = [
      colorScheme.onPrimaryContainer,
      colorScheme.onSecondaryContainer,
      colorScheme.onTertiaryContainer,
    ];
    final index = colorIndex % containerColors.length;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: isApple ? 10 : 12,
        ),
        child: Row(
          children: [
            Container(
              width: isApple ? 30 : 40,
              height: isApple ? 30 : 40,
              decoration: BoxDecoration(
                color: isApple
                    ? colorScheme.primary.withValues(alpha: 0.14)
                    : containerColors[index],
                borderRadius: BorderRadius.circular(
                  isApple ? 7 : Dimen.radiusFull,
                ),
              ),
              child: Icon(
                icon,
                color: isApple ? colorScheme.primary : contentColors[index],
                size: isApple ? 17 : Dimen.iconSmall,
              ),
            ),
            SizedBox(width: isApple ? 12 : Dimen.spacingL),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: textTheme.bodyLarge?.copyWith(
                      fontSize: isApple ? 15 : null,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              AppIcons.chevronRight(context),
              size: isApple ? 16 : 24,
              color: colorScheme.onSurfaceVariant.withValues(
                alpha: isApple ? 0.65 : 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 信息分组卡片：M3 / Apple 自适应圆角卡片 + 分组标题与可选说明
class _SectionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;

  const _SectionCard({
    required this.title,
    this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Padding(
      padding: EdgeInsets.fromLTRB(isApple ? 16 : 12, 8, isApple ? 16 : 12, 8),
      child: Material(
        color: isApple
            ? colorScheme.surfaceContainerLow
            : colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            isApple ? Dimen.radiusM : Dimen.radiusL,
          ),
          side: isApple
              ? BorderSide(color: colorScheme.outlineVariant, width: 0.5)
              : BorderSide.none,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.all(Dimen.spacingL),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: isApple
                      ? textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        )
                      : textTheme.titleSmallEmphasizedOrSemiBold?.copyWith(
                          color: colorScheme.primary,
                        ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: Dimen.spacingXS),
                  Text(
                    subtitle!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: Dimen.spacingS),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
