import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoColors, CupertinoDynamicColor;
import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/player_cache_provider.dart';
import 'package:flutter_nga/providers/notification/background_notification_provider.dart';
import 'package:flutter_nga/providers/settings/auto_check_in_provider.dart';
import 'package:flutter_nga/providers/settings/base_url_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/providers/settings/user_agent_settings_provider.dart';
import 'package:flutter_nga/ui/page/account_management/account_management_page.dart';
import 'package:flutter_nga/ui/page/settings/about_page.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_settings_page.dart';
import 'package:flutter_nga/ui/page/settings/interface_settings_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/base_url_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/check_in_button.dart';
import 'package:flutter_nga/ui/widget/design_style_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/notification_interval_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/theme_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/user_agent_selection_dialog.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/theme_builder.dart';
import 'package:flutter_nga/utils/deep_link_service.dart';
import 'package:flutter_nga/utils/hooks/easy_refresh_hooks.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/unread_notification_service.dart';

/// 双栏设置页当前选中的右侧面板（内存级持久化，便于 macOS 再次打开设置窗回到上次位置）。
enum SettingsDetailPane {
  account('账号管理'),
  interface('界面设置'),
  blocklist('屏蔽设置'),
  about('关于');

  const SettingsDetailPane(this.label);

  final String label;
}

class SettingsSelectedPaneNotifier extends Notifier<SettingsDetailPane> {
  @override
  SettingsDetailPane build() => SettingsDetailPane.interface;

  void select(SettingsDetailPane pane) => state = pane;
}

final settingsSelectedPaneProvider =
    NotifierProvider<SettingsSelectedPaneNotifier, SettingsDetailPane>(
      SettingsSelectedPaneNotifier.new,
    );

class SettingsPage extends HookConsumerWidget {
  const SettingsPage({super.key, this.embedded = false, this.onClose});

  final bool embedded;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAndroid =
        !kIsWeb && Theme.of(context).platform == TargetPlatform.android;
    final appLinksStatus = useState<AppLinksStatus>(AppLinksStatus.unsupported);

    Future<void> refreshAppLinksStatus() async {
      if (!isAndroid) return;
      final status = await DeepLinkService.getAppLinksStatus();
      if (context.mounted) {
        appLinksStatus.value = status;
      }
    }

    usePostFrameEffect(() {
      ref.read(themeProvider.notifier).refresh();
      ref.read(baseUrlSettingsProvider.notifier).init();
      ref.read(userAgentSettingsProvider.notifier).init();
      unawaited(ref.read(playerCacheStatsProvider.notifier).refresh());
      refreshAppLinksStatus();
    });

    useOnAppLifecycleStateChange((_, current) {
      if (current == AppLifecycleState.resumed) {
        refreshAppLinksStatus();
      }
    });

    final selectedPane = ref.watch(settingsSelectedPaneProvider);
    final selectedPaneNotifier = ref.read(
      settingsSelectedPaneProvider.notifier,
    );
    final isApple = context.isAppleStyle;
    final themeSummary = ref.watch(
      themeProvider.select(
        (s) => (
          modeName: s.modeName,
          colorName: s.colorDisplayNameFor(isAppleStyle: isApple),
          seedColor: s.seedColor,
          effectiveSeedColor: s.effectiveSeedColor,
        ),
      ),
    );
    final darkMediaDimEnabled = ref.watch(
      themeProvider.select((s) => s.darkMediaDimEnabled),
    );
    final designStyleState = ref.watch(designStyleProvider);
    final baseUrlState = ref.watch(baseUrlSettingsProvider);
    final userAgentState = ref.watch(userAgentSettingsProvider);
    final backgroundNotification = ref.watch(backgroundNotificationProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final accountTint = CupertinoDynamicColor.resolve(
      CupertinoColors.systemBlue,
      context,
    );
    final notificationTint = CupertinoDynamicColor.resolve(
      CupertinoColors.systemRed,
      context,
    );
    final networkTint = CupertinoDynamicColor.resolve(
      CupertinoColors.systemTeal,
      context,
    );
    final appearanceTint = CupertinoDynamicColor.resolve(
      CupertinoColors.systemIndigo,
      context,
    );
    final contentTint = CupertinoDynamicColor.resolve(
      CupertinoColors.systemOrange,
      context,
    );

    Future<void> toggleBackgroundNotification(bool enabled) async {
      final notifier = ref.read(backgroundNotificationProvider.notifier);
      if (!enabled) return notifier.disable();
      if (await notifier.enable() || !context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => M3ConfirmDialog(
          title: '需要通知权限',
          content: '请在系统设置中允许 FNGA 发送通知，再回来开启。',
          confirmText: '去设置',
          onConfirm: () async {
            if (!await UnreadNotificationService.openSettings()) {
              AppToast.error('无法打开系统设置');
            }
          },
        ),
      );
    }

    Future<void> handleClearPlayerCache() async {
      final playerCacheStats = ref.read(playerCacheStatsProvider);
      if (playerCacheStats.isClearing) return;
      if (playerCacheStats.sizeBytes <= 0) {
        AppToast.info('暂无可清理的播放缓存');
        return;
      }
      final formattedSize = formatPlayerCacheBytes(playerCacheStats.sizeBytes);
      await showDialog<void>(
        context: context,
        builder: (_) => M3ConfirmDialog(
          title: '清理播放缓存',
          content: '将清理已缓存的媒体文件（$formattedSize），正在播放的内容不会受影响，下次播放时将重新加载。',
          confirmText: '清理',
          destructive: true,
          onConfirm: () {
            unawaited(
              ref.read(playerCacheStatsProvider.notifier).clear().then((ok) {
                if (ok) {
                  AppToast.success('已清理播放缓存');
                } else {
                  AppToast.error('清理播放缓存失败');
                }
              }),
            );
          },
        ),
      );
    }

    return MasterDetailLayout(
      masterBuilder: (context, isTwoPane) => AppScaffold(
        embedded: embedded,
        extendBodyBehindAppBar: true,
        leading: onClose != null
            ? IconButton(
                tooltip: '关闭',
                icon: Icon(AppIcons.close(context)),
                onPressed: onClose,
              )
            : null,
        title: Text(
          embedded && isTwoPane && context.isMacDesktopAppleStyle
              ? '设置 — ${selectedPane.label}'
              : '设置',
        ),
        body: Builder(
          builder: (bodyContext) {
            final bodyPadding = MediaQuery.paddingOf(bodyContext);
            return ReadableListPadding(
              padding: EdgeInsets.fromLTRB(
                bodyPadding.left,
                8 + bodyPadding.top,
                isTwoPane ? 0 : bodyPadding.right,
                16 + bodyPadding.bottom,
              ),
              builder: (context, padding) => ListView(
                padding: padding,
                children: [
                  M3SettingsGroup(
                    title: "账户",
                    children: [
                      M3SettingsTile(
                        icon: AppIcons.person(context),
                        appleIconColor: accountTint,
                        title: "账号管理",
                        subtitle: "管理您的账号",
                        selected:
                            isTwoPane &&
                            selectedPane == SettingsDetailPane.account,
                        showChevron: !isTwoPane,
                        onTap: () {
                          if (isTwoPane) {
                            selectedPaneNotifier.select(
                              SettingsDetailPane.account,
                            );
                          } else {
                            Routes.navigateTo(
                              context,
                              Routes.ACCOUNT_MANAGEMENT,
                            );
                          }
                        },
                      ),
                      M3SettingsSwitchTile(
                        icon: AppIcons.checkIn(context),
                        appleIconColor: accountTint,
                        title: "自动签到",
                        subtitle: "打开 App、回到前台或切换账号时，为当前账号签到",
                        value: ref.watch(autoCheckInProvider),
                        onChanged: (enabled) {
                          ref
                              .read(autoCheckInProvider.notifier)
                              .setEnabled(enabled);
                          if (enabled) runAutoCheckIn(ref);
                        },
                      ),
                    ],
                  ),
                  if (isAndroid)
                    M3SettingsGroup(
                      title: "通知",
                      children: [
                        M3SettingsSwitchTile(
                          icon: AppIcons.notifications(context),
                          appleIconColor: notificationTint,
                          title: "后台消息通知",
                          subtitle: "App 在后台时定时检查，有新的提醒或短消息时通知",
                          value: backgroundNotification.enabled,
                          onChanged: toggleBackgroundNotification,
                        ),
                        if (backgroundNotification.enabled)
                          M3SettingsTile(
                            icon: AppIcons.history(context),
                            appleIconColor: notificationTint,
                            title: "检查间隔",
                            subtitle:
                                "${backgroundNotification.intervalMinutes} 分钟 · "
                                "系统可能推迟，收不到时请允许自启动和后台运行",
                            onTap: () =>
                                NotificationIntervalSelectionDialog.show(
                                  context,
                                ),
                          ),
                      ],
                    ),
                  M3SettingsGroup(
                    title: "网络",
                    children: [
                      M3SettingsTile(
                        icon: AppIcons.server(context),
                        appleIconColor: networkTint,
                        title: "服务器设置",
                        subtitle: "当前: ${baseUrlState.currentConfig.name}",
                        onTap: () => BaseUrlSelectionDialog.show(context),
                      ),
                      M3SettingsTile(
                        icon: AppIcons.devices(context),
                        appleIconColor: networkTint,
                        title: "User-Agent 设置",
                        subtitle: "当前: ${userAgentState.currentConfig.name}",
                        onTap: () => UserAgentSelectionDialog.show(context),
                      ),
                      if (isAndroid)
                        M3SettingsTile(
                          icon: AppIcons.link(context),
                          appleIconColor: networkTint,
                          title: "默认打开链接",
                          subtitle: appLinksStatus.value.subtitle,
                          trailingIcon: AppIcons.openInNew(context),
                          onTap: () async {
                            final opened =
                                await DeepLinkService.openAppLinksSettings();
                            if (!opened) {
                              AppToast.error('无法打开系统设置');
                            }
                          },
                        ),
                    ],
                  ),
                  M3SettingsGroup(
                    title: "外观",
                    children: [
                      M3SettingsTile(
                        icon: AppIcons.palette(context),
                        appleIconColor: appearanceTint,
                        title: "主题与配色",
                        subtitle:
                            "${themeSummary.modeName} · ${themeSummary.colorName}",
                        trailing: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: isApple
                                ? ThemeBuilder.resolveAppleAccentColor(
                                    themeSummary.seedColor,
                                    brightness: Theme.of(context).brightness,
                                    isHighContrast: MediaQuery.highContrastOf(
                                      context,
                                    ),
                                  )
                                : themeSummary.effectiveSeedColor,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colorScheme.outlineVariant,
                              width: 1.5,
                            ),
                          ),
                        ),
                        onTap: () => ThemeSelectionDialog.show(context),
                      ),
                      M3SettingsSwitchTile(
                        icon: AppIcons.darkMode(context),
                        appleIconColor: appearanceTint,
                        title: "深色模式图片与视频调暗",
                        subtitle: "深色模式下为图片和视频叠加暗化遮罩，减轻夜间刺眼",
                        value: darkMediaDimEnabled,
                        onChanged: (enabled) => ref
                            .read(themeProvider.notifier)
                            .setDarkMediaDimEnabled(enabled),
                      ),
                      if (darkMediaDimEnabled)
                        Consumer(
                          builder: (context, ref, _) {
                            final opacity = ref.watch(
                              themeProvider.select(
                                (s) => s.darkMediaDimOpacity,
                              ),
                            );
                            return M3SettingsSliderTile(
                              icon: AppIcons.autoBrightness(context),
                              appleIconColor: appearanceTint,
                              title: "调暗程度",
                              subtitle: "调整遮罩不透明度，数值越大画面越暗",
                              valueLabel: "${(opacity * 100).round()}%",
                              value: opacity,
                              min: kMinDarkMediaDimOpacity,
                              max: kMaxDarkMediaDimOpacity,
                              divisions: kDarkMediaDimDivisions,
                              onChanged: (value) => ref
                                  .read(themeProvider.notifier)
                                  .setDarkMediaDimOpacity(
                                    value,
                                    persist: false,
                                  ),
                              onChangeEnd: (value) => ref
                                  .read(themeProvider.notifier)
                                  .setDarkMediaDimOpacity(value),
                            );
                          },
                        ),
                      M3SettingsTile(
                        icon: AppIcons.style(context),
                        appleIconColor: appearanceTint,
                        title: "界面风格",
                        subtitle: designStyleState.displaySummary(
                          Theme.of(context).platform,
                        ),
                        onTap: () => DesignStyleSelectionDialog.show(context),
                      ),
                      M3SettingsTile(
                        icon: AppIcons.textFields(context),
                        appleIconColor: appearanceTint,
                        title: "界面设置",
                        subtitle: "文字大小、行间距等阅读排版",
                        selected:
                            isTwoPane &&
                            selectedPane == SettingsDetailPane.interface,
                        showChevron: !isTwoPane,
                        onTap: () {
                          if (isTwoPane) {
                            selectedPaneNotifier.select(
                              SettingsDetailPane.interface,
                            );
                          } else {
                            Routes.navigateTo(
                              context,
                              Routes.INTERFACE_SETTINGS,
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  M3SettingsGroup(
                    title: "内容",
                    children: [
                      M3SettingsTile(
                        icon: AppIcons.block(context),
                        appleIconColor: contentTint,
                        title: "屏蔽设置",
                        subtitle: "屏蔽用户、关键词",
                        selected:
                            isTwoPane &&
                            selectedPane == SettingsDetailPane.blocklist,
                        showChevron: !isTwoPane,
                        onTap: () {
                          if (isTwoPane) {
                            selectedPaneNotifier.select(
                              SettingsDetailPane.blocklist,
                            );
                          } else {
                            Routes.navigateTo(
                              context,
                              Routes.BLOCKLIST_SETTINGS,
                            );
                          }
                        },
                      ),
                      Consumer(
                        builder: (context, ref, _) {
                          final playerCacheStats = ref.watch(
                            playerCacheStatsProvider,
                          );
                          return M3SettingsTile(
                            icon: AppIcons.storage(context),
                            appleIconColor: contentTint,
                            title: "播放缓存",
                            subtitle: playerCacheStats.isClearing
                                ? "正在清理…"
                                : playerCacheStats.isLoading
                                ? "正在统计…"
                                : playerCacheStats.sizeBytes > 0
                                ? "已占用 ${formatPlayerCacheBytes(playerCacheStats.sizeBytes)} · 点按清理"
                                : "暂无缓存",
                            onTap: handleClearPlayerCache,
                          );
                        },
                      ),
                    ],
                  ),
                  M3SettingsGroup(
                    title: "关于",
                    children: [
                      M3SettingsTile(
                        icon: AppIcons.info(context),
                        title: "关于",
                        subtitle: "版本信息、相关链接与开源许可",
                        selected:
                            isTwoPane &&
                            selectedPane == SettingsDetailPane.about,
                        showChevron: !isTwoPane,
                        onTap: () {
                          if (isTwoPane) {
                            selectedPaneNotifier.select(
                              SettingsDetailPane.about,
                            );
                          } else {
                            Routes.navigateTo(context, Routes.ABOUT);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
      detailBuilder: (context) => switch (selectedPane) {
        SettingsDetailPane.account => const AccountManagementPage(
          key: ValueKey('settings-pane-account'),
          embedded: true,
        ),
        SettingsDetailPane.interface => const InterfaceSettingsPage(
          key: ValueKey('settings-pane-interface'),
          embedded: true,
        ),
        SettingsDetailPane.blocklist => const BlocklistSettingsPage(
          key: ValueKey('settings-pane-blocklist'),
          embedded: true,
        ),
        SettingsDetailPane.about => const AboutPage(
          key: ValueKey('settings-pane-about'),
          embedded: true,
        ),
      },
    );
  }
}
