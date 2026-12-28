import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart'
    show TopicAuthorBadge;
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/dash.dart';
import 'package:flutter_nga/ui/widget/line_height_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_meta_rows.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/time_display.dart';

enum _PreviewTab {
  list('列表'),
  detail('详情');

  const _PreviewTab(this.label);

  final String label;
}

class InterfaceSettingsPage extends HookConsumerWidget {
  const InterfaceSettingsPage({super.key, this.embedded = false});

  /// 是否作为大屏双栏设置页的右侧内嵌面板展示
  final bool embedded;

  /// 视口高度达到此阈值时将实时预览固定在顶部；横屏/矮屏退化为随列表滚动。
  static const double _pinnedPreviewMinHeight = 560;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final previewTab = useState(_PreviewTab.list);
    final state = ref.watch(interfaceSettingsProvider);
    final notifier = ref.read(interfaceSettingsProvider.notifier);
    final mediaPadding = MediaQuery.paddingOf(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final pinPreview = screenHeight >= _pinnedPreviewMinHeight;
    final metaLayout = state.topicCardMetaLayout;
    final timeConfig = state.timeDisplayConfig;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    void focusListPreview() => previewTab.value = _PreviewTab.list;
    void focusDetailPreview() => previewTab.value = _PreviewTab.detail;

    final previewCard = _TypographyPreviewCard(
      state: state,
      activeTab: previewTab.value,
      onTabChanged: (tab) => previewTab.value = tab,
    );

    final settingsGroups = <Widget>[
      M3SettingsGroup(
        title: "字号与行距",
        dividerIndent: 16,
        children: [
          _SliderSettingItem(
            title: "帖子列表标题缩放",
            subtitle: "控制帖子列表标题字体大小",
            valueLabel: "${state.titleSizeMultiple.toStringAsFixed(1)}x",
            value: state.titleSizeMultiple,
            min: 1.0,
            max: 2.0,
            divisions: 10,
            onChanged: (value) {
              focusListPreview();
              notifier.setTitleSizeMultiple(value);
            },
          ),
          _SelectionSettingTile<TopicTitleFontWeight>(
            key: const ValueKey('setting_title_font_weight'),
            title: "帖子列表标题粗细",
            options: [
              _SelectionOption(
                value: TopicTitleFontWeight.normal,
                label: TopicTitleFontWeight.normal.label,
                description: "常规字重，与服务端加粗标题区分更明显",
              ),
              _SelectionOption(
                value: TopicTitleFontWeight.medium,
                label: TopicTitleFontWeight.medium.label,
                description: "Medium 字重，标题层次更突出",
              ),
            ],
            selected: state.titleFontWeight,
            onChanged: (weight) {
              focusListPreview();
              notifier.setTitleFontWeight(weight);
            },
          ),
          _SliderSettingItem(
            title: "帖子正文字体缩放",
            subtitle: "控制帖子正文内容字体大小",
            valueLabel: "${state.contentSizeMultiple.toStringAsFixed(1)}x",
            value: state.contentSizeMultiple,
            min: 1.0,
            max: 2.0,
            divisions: 10,
            onChanged: (value) {
              focusDetailPreview();
              notifier.setContentSizeMultiple(value);
            },
          ),
          M3SettingsTile(
            title: "帖子正文行间距",
            subtitle: "控制帖子正文及列表标题的行间距",
            trailing: context.isAppleStyle
                ? Text(
                    state.lineHeight.nameWithSize,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  )
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      state.lineHeight.nameWithSize,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
            onTap: () => _showLineHeightSelectionDialog(context),
          ),
        ],
      ),
      M3SettingsGroup(
        title: "帖子列表卡片",
        dividerIndent: 16,
        children: [
          _SelectionSettingTile<TopicMetaRowCount>(
            key: const ValueKey('setting_topic_meta_row_count'),
            title: '卡片显示行数',
            options: [
              _SelectionOption(
                value: TopicMetaRowCount.twoLines,
                label: TopicMetaRowCount.twoLines.label,
                description: '标题 + 1 行元信息（默认）',
              ),
              _SelectionOption(
                value: TopicMetaRowCount.threeLines,
                label: TopicMetaRowCount.threeLines.label,
                description: '标题 + 2 行元信息（可自由组合）',
              ),
            ],
            selected: metaLayout.rowCount,
            onChanged: (count) {
              focusListPreview();
              notifier.setTopicMetaRowCount(count);
            },
          ),
          for (final slot in metaLayout.activeSlots)
            M3SettingsTile(
              title: slot.labelFor(metaLayout.rowCount),
              subtitle: metaLayout.summaryFor(slot),
              trailing: Text(
                '${metaLayout.fieldsFor(slot).length}/${TopicCardMetaLayout.maxFieldsPerSlot}',
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () {
                focusListPreview();
                _showSlotEditorSheet(
                  context,
                  slot: slot,
                  rowCount: metaLayout.rowCount,
                );
              },
            ),
          if (!metaLayout.isDefault)
            M3SettingsTile(
              icon: AppIcons.refresh(context),
              title: "恢复默认布局",
              subtitle: "恢复为两行经典样式（左作者，右回复数与时间）",
              showChevron: false,
              onTap: () {
                focusListPreview();
                notifier.resetTopicCardMetaLayout();
              },
            ),
        ],
      ),
      M3SettingsGroup(
        title: "帖子详情",
        dividerIndent: 16,
        children: [
          _SelectionSettingTile<ReplyOpenMode>(
            key: const ValueKey('setting_reply_open_mode'),
            title: "回复打开方式",
            options: [
              _SelectionOption(
                value: ReplyOpenMode.locateInTopic,
                label: ReplyOpenMode.locateInTopic.label,
                description: "点击发布的回复或回复链接时，直接进入原帖并定位楼层",
              ),
              _SelectionOption(
                value: ReplyOpenMode.singleReply,
                label: ReplyOpenMode.singleReply.label,
                description: "对齐网页端与 MNGA：先以单条回复页展示，再按需进入主题",
              ),
            ],
            selected: state.replyOpenMode,
            onChanged: notifier.setReplyOpenMode,
          ),
          _SelectionSettingTile<ReplyOpenMode>(
            key: const ValueKey('setting_bookmark_open_mode'),
            title: "书签打开方式",
            options: [
              _SelectionOption(
                value: ReplyOpenMode.singleReply,
                label: ReplyOpenMode.singleReply.label,
                description: "点击书签时先以单条回复页展示，可随时点击「进入主题」定位原楼",
              ),
              _SelectionOption(
                value: ReplyOpenMode.locateInTopic,
                label: ReplyOpenMode.locateInTopic.label,
                description: "点击书签时直接打开原帖并滚动定位至该楼层",
              ),
            ],
            selected: state.bookmarkOpenMode,
            onChanged: notifier.setBookmarkOpenMode,
          ),
          _SelectionSettingTile<ReadingResumeMode>(
            key: const ValueKey('setting_reading_resume_mode'),
            title: "断点续读",
            options: [
              _SelectionOption(
                value: ReadingResumeMode.prompt,
                label: ReadingResumeMode.prompt.label,
                description: "重新进入已读帖子时，在底部展示轻提示条一键继续阅读",
              ),
              _SelectionOption(
                value: ReadingResumeMode.auto,
                label: ReadingResumeMode.auto.label,
                description: "重新进入已读帖子时，直接跳转到上次阅读页码与楼层",
              ),
              _SelectionOption(
                value: ReadingResumeMode.off,
                label: ReadingResumeMode.off.label,
                description: "不自动跳转也不弹提示，仅在浏览历史中展示阅读进度",
              ),
            ],
            selected: state.readingResumeMode,
            onChanged: notifier.setReadingResumeMode,
          ),
          M3SettingsSwitchTile(
            title: "楼层底栏快捷操作",
            subtitle: state.replyBottomActionsEnabled
                ? "操作入口收口在楼底（回复与更多），发帖时间移至楼顶右侧"
                : "经典样式：楼顶右上角显示操作菜单，楼底右侧显示发帖时间",
            value: state.replyBottomActionsEnabled,
            onChanged: (enabled) {
              focusDetailPreview();
              notifier.setReplyBottomActionsEnabled(enabled);
            },
          ),
          M3SettingsSwitchTile(
            title: "用户名首字彩色背景",
            subtitle: "为楼层、贴条与引用中的用户名首字显示彩色背景，关闭后以纯文本显示",
            value: state.usernameInitialBackgroundEnabled,
            onChanged: (enabled) {
              focusDetailPreview();
              notifier.setUsernameInitialBackgroundEnabled(enabled);
            },
          ),
          M3SettingsSwitchTile(
            title: "显示用户签名",
            subtitle: "在楼层底部显示用户签名，过长的签名会折叠；与网页版一致，内容很短的楼层不显示",
            value: state.showSignature,
            onChanged: (enabled) {
              focusDetailPreview();
              notifier.setShowSignature(enabled);
            },
          ),
          if (!context.isMacDesktopAppleStyle)
            M3SettingsSwitchTile(
              title: "左右滑动翻页",
              subtitle: "在帖子详情页左右滑动切换上一页/下一页（可能与边缘返回或宽表格横滑冲突）",
              value: state.swipePageTurnEnabled,
              onChanged: notifier.setSwipePageTurnEnabled,
            ),
          M3SettingsSwitchTile(
            title: "上拉自动翻页",
            subtitle: "底部上拉加载更多时自动翻到下一页，关闭后仅刷新当前页",
            value: state.pullUpAutoNextPage,
            onChanged: notifier.setPullUpAutoNextPage,
          ),
        ],
      ),
      M3SettingsGroup(
        title: "时间显示",
        dividerIndent: 16,
        children: [
          _SelectionSettingTile<TimeDisplayMode>(
            key: const ValueKey('setting_time_display_mode'),
            title: "显示方式",
            sheetTitle: "时间显示方式",
            options: [
              _SelectionOption(
                value: TimeDisplayMode.social,
                label: TimeDisplayMode.social.label,
                description: "2 天内显示相对时间（如 5 分钟前），超过后按格式显示",
              ),
              _SelectionOption(
                value: TimeDisplayMode.absolute,
                label: TimeDisplayMode.absolute.label,
                description: "始终按下方格式完整显示具体时间",
              ),
            ],
            selected: timeConfig.mode,
            onChanged: notifier.setTimeDisplayMode,
          ),
          M3SettingsTile(
            title: "时间格式",
            subtitle: "列表与详情页显示具体日期/时间时采用的格式",
            trailing: Text(
              timeConfig.exampleForPattern(timeConfig.pattern),
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
            onTap: () => _showTimePatternSheet(context),
          ),
          M3SettingsSwitchTile(
            title: "当年显示年份",
            subtitle: timeConfig.showCurrentYear
                ? "始终显示完整年份（如 ${timeConfig.exampleForPattern(timeConfig.pattern)}）"
                : "当年时间默认省略年份，跨年时间始终显示年份",
            value: timeConfig.showCurrentYear,
            onChanged: notifier.setTimeShowCurrentYear,
          ),
        ],
      ),
    ];

    return AppScaffold(
      embedded: embedded,
      title: const Text("界面设置"),
      body: pinPreview
          ? Column(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    border: Border(
                      bottom: BorderSide(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.6,
                        ),
                        width: context.isAppleStyle ? 0.5 : 1,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      mediaPadding.left,
                      4,
                      mediaPadding.right,
                      8,
                    ),
                    child: ReadableWidth(
                      alignment: Alignment.topCenter,
                      child: previewCard,
                    ),
                  ),
                ),
                Expanded(
                  child: ReadableListPadding(
                    padding: EdgeInsets.fromLTRB(
                      mediaPadding.left,
                      0,
                      mediaPadding.right,
                      16 + mediaPadding.bottom,
                    ),
                    builder: (context, padding) =>
                        ListView(padding: padding, children: settingsGroups),
                  ),
                ),
              ],
            )
          : ReadableListPadding(
              padding: EdgeInsets.fromLTRB(
                mediaPadding.left,
                8,
                mediaPadding.right,
                16 + mediaPadding.bottom,
              ),
              builder: (context, padding) => ListView(
                padding: padding,
                children: [previewCard, ...settingsGroups],
              ),
            ),
    );
  }

  void _showLineHeightSelectionDialog(BuildContext context) {
    LineHeightSelectionDialog.show(context);
  }

  Future<void> _showSlotEditorSheet(
    BuildContext context, {
    required TopicMetaSlot slot,
    required TopicMetaRowCount rowCount,
  }) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => _TopicMetaSlotEditorSheet(
        title: '配置${slot.labelFor(rowCount)}',
        slot: slot,
      ),
    );
  }

  Future<void> _showTimePatternSheet(BuildContext context) {
    return showM3SelectionSheet<void>(
      context: context,
      builder: (_) => const _TimePatternSelectionSheet(),
    );
  }
}

/// 实时预览卡片：支持切换「列表 / 详情」两种形态，随字号、行距、卡片槽位、
/// 楼层底栏样式、用户名首字背景与时间显示设置实时刷新。
class _TypographyPreviewCard extends StatelessWidget {
  const _TypographyPreviewCard({
    required this.state,
    required this.activeTab,
    required this.onTabChanged,
  });

  final InterfaceSettingsState state;
  final _PreviewTab activeTab;
  final ValueChanged<_PreviewTab> onTabChanged;

  static Topic _buildPreviewTopic(DateTime now) {
    return Topic(
      tid: 0,
      fid: 0,
      author: '艾泽拉斯旅人',
      lastPoster: '热心骰娘',
      subject: '[讨论] 艾泽拉斯国家地理排版效果预览标题',
      postDate:
          now.subtract(const Duration(days: 10)).millisecondsSinceEpoch ~/ 1000,
      lastPost:
          now.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch ~/
          1000,
      replies: 128,
      type: TOPIC_MASK_TYPE_ATTACHMENT,
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;

    return Padding(
      padding: EdgeInsets.fromLTRB(isApple ? 16 : 12, 4, isApple ? 16 : 12, 0),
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
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Dimen.spacingL,
            Dimen.spacingM,
            Dimen.spacingL,
            Dimen.spacingM,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    AppIcons.visibility(context),
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: Dimen.spacingXS),
                  Text(
                    '实时预览',
                    style: textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  AppSegmentedControl<_PreviewTab>(
                    expand: false,
                    showSelectedIcon: false,
                    segments: [
                      for (final tab in _PreviewTab.values)
                        AppSegment(value: tab, label: tab.label),
                    ],
                    selected: activeTab,
                    onChanged: onTabChanged,
                  ),
                ],
              ),
              const SizedBox(height: Dimen.spacingM),
              AnimatedSize(
                duration: Motion.resolveDuration(
                  context,
                  Motion.durationShort4,
                ),
                curve: Motion.standard,
                alignment: Alignment.topCenter,
                child: activeTab == _PreviewTab.list
                    ? _buildListPreview(context, now)
                    : _buildDetailPreview(context, now),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListPreview(BuildContext context, DateTime now) {
    final previewTopic = _buildPreviewTopic(now);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;

    return Column(
      key: const ValueKey('preview_list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          previewTopic.subject!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleMedium?.copyWith(
            fontSize: Dimen.titleMedium * state.titleSizeMultiple,
            height: state.lineHeight.size,
            color: colorScheme.onSurface,
            fontWeight: state.titleFontWeight.fontWeight,
          ),
        ),
        const SizedBox(height: Dimen.spacingS),
        TopicMetaRows(
          topic: previewTopic,
          layout: state.topicCardMetaLayout,
          timeConfig: state.timeDisplayConfig,
          colorScheme: colorScheme,
          textTheme: textTheme,
          isApple: isApple,
          appleCompact: context.isMacDesktopAppleStyle,
        ),
      ],
    );
  }

  Widget _buildDetailPreview(BuildContext context, DateTime now) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;
    final showBottomActions = state.replyBottomActionsEnabled;
    final mainPostDate = state.timeDisplayConfig.formatDateTime(
      now.subtract(const Duration(days: 10)),
      now: now,
    );
    final recentCommentDate = state.timeDisplayConfig.formatDateTime(
      now.subtract(const Duration(minutes: 30)),
      now: now,
    );
    final thumbBg = isApple
        ? colorScheme.surfaceContainerHighest
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.75);

    return IgnorePointer(
      key: const ValueKey('preview_detail'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: colorScheme.primaryContainer,
                child: Text(
                  '旅',
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: UsernameText(
                            username: '艾泽拉斯旅人',
                            uid: 1,
                            style:
                                (isApple
                                        ? textTheme.titleSmall?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          )
                                        : textTheme
                                              .titleSmallEmphasizedOrSemiBold)
                                    ?.copyWith(color: colorScheme.onSurface),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const TopicAuthorBadge(),
                      ],
                    ),
                    Text(
                      '[1 楼]  级别: 旅人  威望: 1.5',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (showBottomActions)
                Text(
                  mainPostDate,
                  maxLines: 1,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                )
              else
                Icon(
                  AppIcons.more(context),
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
            ],
          ),
          const SizedBox(height: Dimen.spacingS),
          Text(
            '拖动字号、行距或切换楼层底栏与时间设置，可在此实时预览帖子详情楼层的阅读效果。',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(
              fontSize: Dimen.bodyMedium * state.contentSizeMultiple,
              height: state.lineHeight.size,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: colorScheme.surface.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '热心骰娘：赞同导游的这次判定！',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  recentCommentDate,
                  maxLines: 1,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (state.showSignature) ...[
            const SizedBox(height: Dimen.spacingS),
            const Dash(dashLength: 3),
            const SizedBox(height: 4),
            Text(
              '为了艾泽拉斯！',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Dimen.bodySmall * state.contentSizeMultiple,
                height: state.lineHeight.size,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: Dimen.spacingS),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: thumbBg,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      AppIcons.thumbUp(context),
                      size: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '12',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      AppIcons.thumbDown(context),
                      size: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (showBottomActions) ...[
                Icon(
                  AppIcons.reply(context),
                  size: 15,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Icon(
                  isApple ? AppIcons.more(context) : Icons.more_horiz,
                  size: 17,
                  color: colorScheme.onSurfaceVariant,
                ),
              ] else
                Text(
                  mainPostDate,
                  maxLines: 1,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TopicMetaSlotEditorSheet extends ConsumerWidget {
  const _TopicMetaSlotEditorSheet({required this.title, required this.slot});

  final String title;
  final TopicMetaSlot slot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fields = ref.watch(
      interfaceSettingsProvider.select(
        (s) => s.topicCardMetaLayout.fieldsFor(slot),
      ),
    );
    final notifier = ref.read(interfaceSettingsProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final reachedLimit = fields.length >= TopicCardMetaLayout.maxFieldsPerSlot;
    final available = TopicMetaField.values
        .where((f) => !fields.contains(f))
        .toList();

    void move(int index, int delta) {
      final target = index + delta;
      if (target < 0 || target >= fields.length) return;
      final next = [...fields];
      final item = next.removeAt(index);
      next.insert(target, item);
      notifier.setTopicMetaSlot(slot, next);
    }

    void removeAt(int index) {
      final next = [...fields]..removeAt(index);
      notifier.setTopicMetaSlot(slot, next);
    }

    void addField(TopicMetaField field) {
      if (reachedLimit || fields.contains(field)) return;
      notifier.setTopicMetaSlot(slot, [...fields, field]);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style:
                        (isApple
                                ? textTheme.titleMedium
                                : textTheme.headlineSmallEmphasizedOrDefault)
                            ?.copyWith(
                              color: colorScheme.onSurface,
                              fontWeight: isApple ? FontWeight.w600 : null,
                            ),
                  ),
                ),
                Text(
                  '${fields.length}/${TopicCardMetaLayout.maxFieldsPerSlot}',
                  style: textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (fields.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: () => notifier.setTopicMetaSlot(slot, const []),
                    child: const Text('清空'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '已选顺序（从左到右展示）',
                    style: textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (fields.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(Dimen.radiusM),
                      ),
                      child: Text(
                        '当前留空，点击下方控件添加（最多 ${TopicCardMetaLayout.maxFieldsPerSlot} 个）',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < fields.length; i++)
                          Padding(
                            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                            child: _SelectedFieldTile(
                              order: i + 1,
                              field: fields[i],
                              onMoveUp: i > 0 ? () => move(i, -1) : null,
                              onMoveDown: i < fields.length - 1
                                  ? () => move(i, 1)
                                  : null,
                              onRemove: () => removeAt(i),
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 16),
                  Text(
                    reachedLimit
                        ? '已达上限（每槽最多 ${TopicCardMetaLayout.maxFieldsPerSlot} 个）'
                        : '可添加控件',
                    style: textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final field in available)
                        ActionChip(
                          avatar: Icon(AppIcons.add(context), size: 16),
                          label: Text(field.label),
                          onPressed: reachedLimit
                              ? null
                              : () => addField(field),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedFieldTile extends StatelessWidget {
  const _SelectedFieldTile({
    required this.order,
    required this.field,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final int order;
  final TopicMetaField field;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Material(
      color: isApple
          ? colorScheme.primary.withValues(alpha: 0.10)
          : colorScheme.secondaryContainer.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(Dimen.radiusM),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colorScheme.primary,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$order',
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                field.label,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.arrow_upward, size: 18),
              tooltip: '上移${field.label}',
              visualDensity: isApple ? VisualDensity.compact : null,
              onPressed: onMoveUp,
            ),
            IconButton(
              icon: const Icon(Icons.arrow_downward, size: 18),
              tooltip: '下移${field.label}',
              visualDensity: isApple ? VisualDensity.compact : null,
              onPressed: onMoveDown,
            ),
            IconButton(
              icon: Icon(AppIcons.close(context), size: 18),
              tooltip: '移除${field.label}',
              visualDensity: isApple ? VisualDensity.compact : null,
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectionOption<T extends Object> {
  const _SelectionOption({
    required this.value,
    required this.label,
    required this.description,
  });

  final T value;
  final String label;
  final String description;
}

class _SelectionSettingTile<T extends Object> extends StatelessWidget {
  const _SelectionSettingTile({
    super.key,
    required this.title,
    this.sheetTitle,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final String? sheetTitle;
  final List<_SelectionOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final current = options.firstWhere(
      (option) => option.value == selected,
      orElse: () => options.first,
    );

    return M3SettingsTile(
      title: title,
      subtitle: current.description,
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 140),
        child: Text(
          current.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.primary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      onTap: () => showM3SelectionSheet<void>(
        context: context,
        builder: (sheetContext) => M3SelectionSheet(
          title: sheetTitle ?? title,
          selectOnArrowNavigation: false,
          children: [
            for (final option in options)
              M3SelectionOptionTile(
                title: option.label,
                subtitle: option.description,
                selected: option.value == selected,
                onTap: () {
                  onChanged(option.value);
                  Navigator.of(sheetContext).pop();
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _SliderSettingItem extends StatelessWidget {
  const _SliderSettingItem({
    required this.title,
    required this.subtitle,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: textTheme.bodyLarge?.copyWith(
                        fontSize: context.isAppleStyle ? 15 : null,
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
              Text(
                valueLabel,
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimen.spacingXS),
          AppSlider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            label: valueLabel,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _TimePatternSelectionSheet extends ConsumerWidget {
  const _TimePatternSelectionSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeConfig = ref.watch(
      interfaceSettingsProvider.select((s) => s.timeDisplayConfig),
    );
    final notifier = ref.read(interfaceSettingsProvider.notifier);
    final sample = DateTime.now();

    return M3SelectionSheet(
      title: '选择时间格式',
      selectOnArrowNavigation: false,
      children: [
        for (final pattern in TimeDisplayPattern.values)
          M3SelectionOptionTile(
            title: pattern.label,
            subtitle: timeConfig.exampleForPattern(pattern, sample: sample),
            selected: timeConfig.pattern == pattern,
            onTap: () {
              notifier.setTimeDisplayPattern(pattern);
              Navigator.of(context).pop();
            },
          ),
      ],
    );
  }
}
