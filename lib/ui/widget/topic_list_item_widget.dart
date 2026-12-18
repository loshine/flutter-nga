import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/topic_meta_rows.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/time_display.dart';
import 'package:flutter_nga/utils/nga_links.dart';
import 'package:flutter_nga/utils/route.dart';

class TopicListItemWidget extends ConsumerWidget {
  const TopicListItemWidget({
    super.key,
    required this.topic,
    this.blockMode,
    this.onTap,
    this.selected = false,
    this.onLongPress,
    this.trailing,
  });

  final Topic topic;

  /// 主题被屏蔽时的展示模式，由页面通过 [BlockFilter] 判定；null 表示正常展示
  final BlockMode? blockMode;

  /// 自定义点击回调（如大屏双栏时在右侧打开详情）；为空则跳转到独立详情页
  final VoidCallback? onTap;

  /// 是否在大屏双栏列表中处于当前选中状态
  final bool selected;

  final GestureLongPressCallback? onLongPress;

  /// 行尾操作区（如「更多」菜单按钮），显示在标题右侧
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 隐藏模式：页面通常已通过 BlockFilter.visibleTopics 移除，这里兜底
    if (blockMode == BlockMode.GONE) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // 折叠模式
    if (blockMode == BlockMode.COLLAPSE) {
      return _buildCollapsedCard(context, colorScheme);
    }

    final (titleSizeMultiple, lineHeight, metaLayout, timeConfig) = ref.watch(
      interfaceSettingsProvider.select(
        (s) => (
          s.titleSizeMultiple,
          s.lineHeight,
          s.topicCardMetaLayout,
          s.timeDisplayConfig,
        ),
      ),
    );
    final textTheme = theme.textTheme;
    final topicSubject = code_utils.unescapeHtml(topic.subject);
    // select 只在本帖已读状态变化时重建，集合查找为 O(1)
    final isRead = ref.watch(
      readTopicIdsProvider.select((ids) => ids.contains(topic.tid)),
    );

    // 计算透明度
    final alpha = blockMode == BlockMode.ALPHA ? 0.38 : 1.0;

    if (context.isAppleStyle) {
      return _buildAppleItem(
        context,
        ref,
        topicSubject: topicSubject,
        titleSizeMultiple: titleSizeMultiple,
        lineHeight: lineHeight,
        metaLayout: metaLayout,
        timeConfig: timeConfig,
        colorScheme: colorScheme,
        textTheme: textTheme,
        isRead: isRead,
        alpha: alpha,
      );
    }

    final effectiveColorScheme = selected
        ? colorScheme.copyWith(
            onSurface: colorScheme.onSecondaryContainer,
            onSurfaceVariant: colorScheme.onSecondaryContainer.withValues(
              alpha: 0.8,
            ),
          )
        : colorScheme;
    final effectiveTextTheme = selected
        ? textTheme.apply(
            bodyColor: colorScheme.onSecondaryContainer,
            displayColor: colorScheme.onSecondaryContainer,
          )
        : textTheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: selected
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
              : EdgeInsets.zero,
          child: Material(
            color: selected
                ? colorScheme.secondaryContainer
                : Colors.transparent,
            borderRadius: selected
                ? BorderRadius.circular(Dimen.radiusL)
                : BorderRadius.zero,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _handleTap(context, topic, ref),
              onLongPress: onLongPress,
              child: Opacity(
                opacity: alpha,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    selected ? 8 : 16,
                    selected ? 14 : 16,
                    trailing == null ? (selected ? 8 : 16) : 4,
                    selected ? 14 : 16,
                  ),
                  child: _withTrailing(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 标题
                        TopicTitleText(
                          subject: topicSubject,
                          miscStyle: topic.miscStyle,
                          titleSizeMultiple: titleSizeMultiple,
                          lineHeight: lineHeight,
                          textTheme: effectiveTextTheme,
                          colorScheme: effectiveColorScheme,
                          parentName: topic.parent?.name,
                          locked: topic.locked(),
                          isAssemble: topic.isAssemble(),
                          isRead: isRead,
                          blockMode: blockMode,
                        ),

                        const SizedBox(height: 8),

                        // 元信息行（默认两行经典样式，可自定义为三行与左右槽位）
                        TopicMetaRows(
                          topic: topic,
                          layout: metaLayout,
                          timeConfig: timeConfig,
                          colorScheme: effectiveColorScheme,
                          textTheme: effectiveTextTheme,
                          blockMode: blockMode,
                        ),
                      ],
                    ),
                    trailingColor: selected
                        ? colorScheme.onSecondaryContainer
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (!selected) const Divider(height: 1),
      ],
    );
  }

  Widget _withTrailing(Widget content, {Color? trailingColor}) {
    final trailing = this.trailing;
    if (trailing == null) return content;
    final styledTrailing = trailingColor == null
        ? trailing
        : IconTheme.merge(
            data: IconThemeData(color: trailingColor),
            child: trailing,
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: content),
        styledTrailing,
      ],
    );
  }

  Widget _buildCollapsedCard(BuildContext context, ColorScheme colorScheme) {
    final isApple = context.isAppleStyle;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          color: colorScheme.surfaceContainerLow.withValues(alpha: 0.5),
          child: Text(
            "折叠的屏蔽内容",
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
        ),
        if (isApple)
          Divider(
            height: 1,
            thickness: 1,
            color: colorScheme.surfaceContainerHighest,
          )
        else
          const Divider(height: 1),
      ],
    );
  }

  Widget _buildAppleItem(
    BuildContext context,
    WidgetRef ref, {
    required String topicSubject,
    required double titleSizeMultiple,
    required CustomLineHeight lineHeight,
    required TopicCardMetaLayout metaLayout,
    required TimeDisplayConfig timeConfig,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required bool isRead,
    required double alpha,
  }) {
    final isMac = context.isMacDesktopAppleStyle;
    final selectedBg = isMac
        ? colorScheme.primary.withValues(alpha: 0.14)
        : colorScheme.primary.withValues(alpha: 0.10);

    Future<void> showContextMenu(Offset? position) async {
      final tid = topic.tid;
      if (tid == null) return;
      final action = await showAppActionMenu<String>(
        context: context,
        globalPosition: position,
        title: topicSubject,
        actions: const [
          AppMenuAction(
            value: 'copy_link',
            label: '复制帖子链接',
            icon: CupertinoIcons.link,
          ),
          AppMenuAction(
            value: 'open_browser',
            label: '在浏览器中打开',
            icon: CupertinoIcons.compass,
          ),
        ],
      );
      if (action == null) return;
      final url = topicWebUrl(tid);
      if (action == 'copy_link') {
        await Clipboard.setData(ClipboardData(text: url));
        AppToast.success('已复制帖子链接');
      } else if (action == 'open_browser') {
        final opened = await openInExternalBrowser(Uri.parse(url));
        if (!opened) AppToast.error('无法打开浏览器');
      }
    }

    final rowBody = Opacity(
      opacity: alpha,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isMac ? 10 : 16,
          isMac ? 9 : 12,
          trailing == null ? (isMac ? 10 : 16) : 4,
          isMac ? 9 : 12,
        ),
        child: _withTrailing(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TopicTitleText(
                subject: topicSubject,
                miscStyle: topic.miscStyle,
                titleSizeMultiple: titleSizeMultiple,
                lineHeight: lineHeight,
                textTheme: textTheme,
                colorScheme: colorScheme,
                parentName: topic.parent?.name,
                locked: topic.locked(),
                isAssemble: topic.isAssemble(),
                isRead: isRead,
                blockMode: blockMode,
                appleCompact: isMac,
              ),
              SizedBox(height: isMac ? 5 : 6),
              TopicMetaRows(
                topic: topic,
                layout: metaLayout,
                timeConfig: timeConfig,
                colorScheme: colorScheme,
                textTheme: textTheme,
                isApple: true,
                appleCompact: isMac,
                blockMode: blockMode,
              ),
            ],
          ),
        ),
      ),
    );

    if (isMac) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: GestureDetector(
              onSecondaryTapDown: (d) => showContextMenu(d.globalPosition),
              child: Material(
                color: selected ? selectedBg : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _handleTap(context, topic, ref),
                  onLongPress: onLongPress,
                  child: rowBody,
                ),
              ),
            ),
          ),
          if (!selected)
            Divider(
              height: 0.5,
              thickness: 0.5,
              indent: 18,
              endIndent: 18,
              color: colorScheme.outlineVariant,
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onSecondaryTapDown: (d) => showContextMenu(d.globalPosition),
          onLongPressStart: onLongPress != null
              ? null
              : (d) => showContextMenu(d.globalPosition),
          child: Material(
            color: selected ? selectedBg : Colors.transparent,
            child: InkWell(
              onTap: () => _handleTap(context, topic, ref),
              onLongPress: onLongPress,
              child: rowBody,
            ),
          ),
        ),
        Divider(
          height: 0.5,
          thickness: 0.5,
          indent: 16,
          color: colorScheme.outlineVariant,
        ),
      ],
    );
  }

  void _handleTap(BuildContext context, Topic topic, WidgetRef ref) {
    if (topic.tid == null) return;
    if (topic.fid != null) {
      ref
          .read(topicHistoryProvider.notifier)
          .insertHistory(topic.createHistory());
    }
    if (onTap != null) {
      onTap!();
      return;
    }
    Routes.navigateToWithParams(context, Routes.TOPIC_DETAIL, {
      'tid': '${topic.tid}',
      'fid': '${topic.fid}',
      if (topic.subject != null) 'subject': topic.subject!,
    });
  }
}
