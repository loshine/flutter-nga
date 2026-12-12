import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/line_height_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/dimen.dart';

class InterfaceSettingsPage extends ConsumerWidget {
  const InterfaceSettingsPage({super.key, this.embedded = false});

  /// 是否作为大屏双栏设置页的右侧内嵌面板展示
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(interfaceSettingsProvider);
    final notifier = ref.read(interfaceSettingsProvider.notifier);
    final mediaPadding = MediaQuery.paddingOf(context);
    final metaLayout = state.topicCardMetaLayout;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppScaffold(
      embedded: embedded,
      title: const Text("界面设置"),
      body: ReadableListPadding(
        padding: EdgeInsets.fromLTRB(
          mediaPadding.left,
          8,
          mediaPadding.right,
          16 + mediaPadding.bottom,
        ),
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            _TypographyPreviewCard(state: state),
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
                  onChanged: notifier.setTitleSizeMultiple,
                ),
                _SliderSettingItem(
                  title: "帖子正文字体缩放",
                  subtitle: "控制帖子正文内容字体大小",
                  valueLabel:
                      "${state.contentSizeMultiple.toStringAsFixed(1)}x",
                  value: state.contentSizeMultiple,
                  min: 1.0,
                  max: 2.0,
                  divisions: 10,
                  onChanged: notifier.setContentSizeMultiple,
                ),
                M3SettingsTile(
                  icon: AppIcons.lineSpacing(context),
                  title: "帖子正文行间距",
                  subtitle: "控制帖子正文及列表标题的行间距",
                  trailing: Text(
                    state.lineHeight.nameWithSize,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w500,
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
                _RowCountSettingItem(
                  rowCount: metaLayout.rowCount,
                  onChanged: notifier.setTopicMetaRowCount,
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
                    onTap: () => _showSlotEditorSheet(
                      context,
                      slot: slot,
                      rowCount: metaLayout.rowCount,
                    ),
                  ),
                if (!metaLayout.isDefault)
                  M3SettingsTile(
                    icon: AppIcons.refresh(context),
                    title: "恢复默认布局",
                    subtitle: "恢复为两行经典样式（左作者，右回复数与时间）",
                    showChevron: false,
                    onTap: notifier.resetTopicCardMetaLayout,
                  ),
              ],
            ),
          ],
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
}

/// 实时排版与列表卡片布局预览：随字号、行距与卡片槽位变化即时更新。
class _TypographyPreviewCard extends StatelessWidget {
  const _TypographyPreviewCard({required this.state});

  final InterfaceSettingsState state;

  static const _previewTopic = Topic(
    tid: 0,
    fid: 0,
    author: '艾泽拉斯旅人',
    lastPoster: '热心骰娘',
    subject: '[讨论] 艾泽拉斯国家地理排版效果预览标题',
    postDate: 1765500000,
    lastPost: 1765548000,
    replies: 128,
    type: TOPIC_MASK_TYPE_ATTACHMENT,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isApple = context.isAppleStyle;

    return Padding(
      padding: EdgeInsets.fromLTRB(isApple ? 16 : 12, 8, isApple ? 16 : 12, 4),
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
            crossAxisAlignment: CrossAxisAlignment.start,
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
                ],
              ),
              const SizedBox(height: Dimen.spacingM),
              Text(
                _previewTopic.subject!,
                style: textTheme.titleMedium?.copyWith(
                  fontSize: Dimen.titleMedium * state.titleSizeMultiple,
                  height: state.lineHeight.size,
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: Dimen.spacingS),
              TopicMetaRows(
                topic: _previewTopic,
                layout: state.topicCardMetaLayout,
                colorScheme: colorScheme,
                textTheme: textTheme,
                isApple: isApple,
                appleCompact: context.isMacDesktopAppleStyle,
              ),
              const SizedBox(height: Dimen.spacingM),
              Divider(
                height: 1,
                thickness: isApple ? 0.5 : 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: Dimen.spacingS),
              Text(
                '拖动下方滑块、切换行间距或调整卡片槽位，可以实时观察帖子列表卡片与楼层正文的排版效果。',
                style: textTheme.bodyMedium?.copyWith(
                  fontSize: Dimen.bodyMedium * state.contentSizeMultiple,
                  height: state.lineHeight.size,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RowCountSettingItem extends StatelessWidget {
  const _RowCountSettingItem({required this.rowCount, required this.onChanged});

  final TopicMetaRowCount rowCount;
  final ValueChanged<TopicMetaRowCount> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '卡片显示行数',
                  style: textTheme.bodyLarge?.copyWith(
                    fontSize: isApple ? 15 : null,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  rowCount == TopicMetaRowCount.twoLines
                      ? '标题 + 1 行元信息（默认）'
                      : '标题 + 2 行元信息（可自由组合）',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Dimen.spacingS),
          SegmentedButton<TopicMetaRowCount>(
            showSelectedIcon: false,
            segments: [
              for (final count in TopicMetaRowCount.values)
                ButtonSegment<TopicMetaRowCount>(
                  value: count,
                  label: Text(count.label),
                ),
            ],
            selected: {rowCount},
            onSelectionChanged: (values) {
              if (values.isNotEmpty) onChanged(values.first);
            },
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
                                : textTheme.headlineSmall)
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
                            child: Material(
                              color: isApple
                                  ? colorScheme.primary.withValues(alpha: 0.10)
                                  : colorScheme.secondaryContainer.withValues(
                                      alpha: 0.65,
                                    ),
                              borderRadius: BorderRadius.circular(
                                Dimen.radiusM,
                              ),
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
                                        '${i + 1}',
                                        style: textTheme.labelSmall?.copyWith(
                                          color: colorScheme.onPrimary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        fields[i].label,
                                        style: textTheme.bodyMedium?.copyWith(
                                          color: colorScheme.onSurface,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_upward,
                                        size: 18,
                                      ),
                                      tooltip: '上移${fields[i].label}',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: i > 0
                                          ? () => move(i, -1)
                                          : null,
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.arrow_downward,
                                        size: 18,
                                      ),
                                      tooltip: '下移${fields[i].label}',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: i < fields.length - 1
                                          ? () => move(i, 1)
                                          : null,
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        AppIcons.close(context),
                                        size: 18,
                                      ),
                                      tooltip: '移除${fields[i].label}',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => removeAt(i),
                                    ),
                                  ],
                                ),
                              ),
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
