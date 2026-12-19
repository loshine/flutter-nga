import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_detail_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// Material 3 Medium 断点：平板竖屏 / 折叠屏展开态，启用 NavigationRail
const double kCompactBreakpoint = 600.0;

/// Material 3 Expanded 断点：平板横屏 / 桌面窗口，启用展开式侧边导航与左右双栏
const double kExpandedBreakpoint = 840.0;

/// Material 3 Large 断点：宽屏桌面窗口，允许更宽的主栏与更多列数
const double kLargeBreakpoint = 1200.0;

/// Material 3 Extra-large 断点：超宽屏桌面窗口（1600dp+），提供更充裕的主栏与阅读区空间
const double kExtraLargeBreakpoint = 1600.0;

/// 大屏永久展开侧边导航栏宽度
const double kExpandedNavDrawerWidth = 240.0;

/// Material 3 Expressive 5 档窗口尺寸分级
enum WindowSizeClass {
  compact,
  medium,
  expanded,
  large,
  extraLarge;

  static WindowSizeClass fromWidth(double width) {
    if (width >= kExtraLargeBreakpoint) return WindowSizeClass.extraLarge;
    if (width >= kLargeBreakpoint) return WindowSizeClass.large;
    if (width >= kExpandedBreakpoint) return WindowSizeClass.expanded;
    if (width >= kCompactBreakpoint) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  static WindowSizeClass of(BuildContext context) =>
      fromWidth(MediaQuery.sizeOf(context).width);

  bool get isCompact => this == WindowSizeClass.compact;
  bool get isMediumOrLarger => index >= WindowSizeClass.medium.index;
  bool get isExpandedOrLarger => index >= WindowSizeClass.expanded.index;
  bool get isLargeOrLarger => index >= WindowSizeClass.large.index;
  bool get isLarge => this == WindowSizeClass.large;
  bool get isExtraLarge => this == WindowSizeClass.extraLarge;
}

/// 根据容器可用宽度计算双栏布局中左侧列表栏的合适宽度。
double masterPaneWidthFor(double availableWidth) {
  if (availableWidth >= kExtraLargeBreakpoint) {
    return (availableWidth * 0.30).clamp(420.0, 480.0);
  }
  if (availableWidth >= kLargeBreakpoint) {
    return (availableWidth * 0.34).clamp(380.0, 440.0);
  }
  return (availableWidth * 0.42).clamp(340.0, 380.0);
}

/// 双栏布局中当前选中的帖子描述信息。
typedef SelectedTopic = ({int tid, int? fid, String? subject, int? authorid});

/// 通用响应式左右双栏（List-Detail / Master-Detail）布局容器。
///
/// 当可用宽度小于 [breakpoint] 时仅渲染 [masterBuilder]（`isTwoPane = false`）；
/// 大于等于 [breakpoint] 时左侧固定宽度展示列表、右侧展开展示详情。
class MasterDetailLayout extends StatelessWidget {
  const MasterDetailLayout({
    super.key,
    required this.masterBuilder,
    required this.detailBuilder,
    this.breakpoint = kExpandedBreakpoint,
    this.masterWidth,
  });

  final Widget Function(BuildContext context, bool isTwoPane) masterBuilder;
  final WidgetBuilder detailBuilder;
  final double breakpoint;
  final double? masterWidth;

  @override
  Widget build(BuildContext context) {
    final isMacApple = context.isMacDesktopAppleStyle;
    // 在 macOS 三栏工作区中，外层侧边栏已占用 244pt，允许在稍窄的剩余宽度（700pt）
    // 即展开中栏列表 + 右栏详情，确保常规 1000~1280pt 桌面窗口完整呈现三栏。
    final effectiveBreakpoint = isMacApple && breakpoint == kExpandedBreakpoint
        ? 680.0
        : breakpoint;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTwoPane = constraints.maxWidth >= effectiveBreakpoint;
        if (!isTwoPane) {
          return masterBuilder(context, false);
        }

        final paneWidth =
            masterWidth ??
            (isMacApple
                ? (constraints.maxWidth * 0.36).clamp(300.0, 380.0)
                : masterPaneWidthFor(constraints.maxWidth));
        return Row(
          children: [
            SizedBox(
              width: paneWidth,
              child: MediaQuery.removePadding(
                context: context,
                removeRight: true,
                // 为列表栏提供独立 ScaffoldMessenger，使撤销提示胶囊就近浮在操作栏底部
                child: ScaffoldMessenger(
                  child: Builder(
                    builder: (paneContext) => masterBuilder(paneContext, true),
                  ),
                ),
              ),
            ),
            VerticalDivider(
              width: isMacApple ? 0.5 : 1,
              thickness: isMacApple ? 0.5 : 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                child: detailBuilder(context),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 双栏布局中右侧的帖子详情槽位：有选中项时内嵌 [TopicDetailPage]，否则展示空态。
class TopicDetailPane extends StatelessWidget {
  const TopicDetailPane({
    super.key,
    required this.selected,
    this.initialPage,
    this.targetPid,
    this.onlyPost = false,
    this.onClose,
    this.emptyTitle = '选择一篇帖子开始阅读',
    this.emptySubtitle,
    this.initiallyFavourited = false,
  });

  final SelectedTopic? selected;

  /// 可选初始页码（如从「发布的回复」点原帖标题时强制回到第 1 页）。
  final int? initialPage;

  /// 可选目标楼层 pid（如从「发布的回复」进入时直达对应回复位置）。
  final int? targetPid;

  /// 是否以单条回复模式展示 [targetPid]（对齐网页端与 MNGA `onlyPost`）。
  final bool onlyPost;

  final VoidCallback? onClose;
  final String emptyTitle;
  final String? emptySubtitle;
  final bool initiallyFavourited;

  @override
  Widget build(BuildContext context) {
    final topic = selected;
    if (topic == null) {
      return MasterDetailEmptyPlaceholder(
        icon: Icons.article_outlined,
        title: emptyTitle,
        subtitle: emptySubtitle,
      );
    }
    final paneSuffix = targetPid == null
        ? 'home'
        : (onlyPost ? 'only-$targetPid' : 'locate');
    return TopicDetailPage(
      topic.tid,
      topic.fid,
      key: ValueKey('embedded-topic-${topic.tid}-$paneSuffix'),
      subject: topic.subject,
      authorid: topic.authorid,
      initialPage: initialPage,
      initialPid: targetPid,
      onlyPost: onlyPost,
      embedded: true,
      onClose: onClose,
      initiallyFavourited: initiallyFavourited,
    );
  }
}

/// 双栏布局中右侧尚未选中条目时的空态占位视图。
class MasterDetailEmptyPlaceholder extends StatelessWidget {
  const MasterDetailEmptyPlaceholder({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;

    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(Dimen.spacingXXL),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isApple)
                Icon(
                  AppIcons.resolve(context, icon),
                  size: 40,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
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
                    icon,
                    size: 32,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
              const SizedBox(height: Dimen.spacingL),
              Text(
                title,
                style: isApple
                    ? textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      )
                    : textTheme.titleMediumEmphasizedOrBold?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                textAlign: TextAlign.center,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: Dimen.spacingS),
                Text(
                  subtitle!,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant.withValues(
                      alpha: isApple ? 0.8 : 1.0,
                    ),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
