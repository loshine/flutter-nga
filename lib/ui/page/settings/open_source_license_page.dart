import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/utils/dimen.dart';

class _PackageLicenseGroup {
  const _PackageLicenseGroup({required this.package, required this.entries});

  final String package;
  final List<LicenseEntry> entries;
}

/// 平台自适应开源许可页：复用 [AppScaffold] 与 [MasterDetailLayout]，
/// 保持 Apple / Material 视觉统一并正确避让 macOS 红绿灯与各端安全区。
class OpenSourceLicensePage extends HookWidget {
  const OpenSourceLicensePage({
    super.key,
    required this.applicationName,
    required this.applicationVersion,
    this.asDialog = false,
    @visibleForTesting this.licenseStream,
  });

  final String applicationName;
  final String applicationVersion;

  /// 为 true 时以弹窗内嵌模式展示（左上角显示关闭按钮，不重复预留红绿灯安全区）。
  final bool asDialog;

  /// 测试用自定义许可流，默认读取 [LicenseRegistry.licenses]。
  final Stream<LicenseEntry>? licenseStream;

  static Future<void> show(
    BuildContext context, {
    required String applicationName,
    required String applicationVersion,
    bool asDialog = false,
  }) {
    if (asDialog) {
      final isApple = context.isAppleStyle;
      final colorScheme = Theme.of(context).colorScheme;
      final dialogRadius = isApple ? 14.0 : Dimen.radiusXL;
      return showDialog<void>(
        context: context,
        builder: (sheetContext) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880, maxHeight: 620),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(dialogRadius),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isApple
                      ? colorScheme.surface
                      : colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(dialogRadius),
                  border: isApple
                      ? Border.all(
                          color: colorScheme.outlineVariant,
                          width: 0.5,
                        )
                      : null,
                ),
                child: MediaQuery.removePadding(
                  context: sheetContext,
                  removeTop: true,
                  removeBottom: true,
                  removeLeft: true,
                  removeRight: true,
                  child: OpenSourceLicensePage(
                    applicationName: applicationName,
                    applicationVersion: applicationVersion,
                    asDialog: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => OpenSourceLicensePage(
          applicationName: applicationName,
          applicationVersion: applicationVersion,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loading = useState(true);
    final loadError = useState<Object?>(null);
    final groups = useState<List<_PackageLicenseGroup>>(const []);
    final selectedPackage = useState<String?>(null);
    final query = useState('');
    final searchController = useTextEditingController();

    // 使用可取消的订阅按包名分组，不提前展开 paragraphs，页面关闭时立刻停止消费流。
    useEffect(() {
      var disposed = false;
      final byPackage = <String, List<LicenseEntry>>{};
      final stream = licenseStream ?? LicenseRegistry.licenses;
      final sub = stream.listen(
        (entry) {
          for (final pkg in entry.packages) {
            byPackage.putIfAbsent(pkg, () => []).add(entry);
          }
        },
        onError: (Object err) {
          if (disposed) return;
          loadError.value = err;
          loading.value = false;
        },
        onDone: () {
          if (disposed) return;
          final names = byPackage.keys.toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          groups.value = [
            for (final name in names)
              _PackageLicenseGroup(package: name, entries: byPackage[name]!),
          ];
          loading.value = false;
        },
        cancelOnError: true,
      );
      return () {
        disposed = true;
        unawaited(sub.cancel());
      };
    }, [licenseStream]);

    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;
    final colorScheme = Theme.of(context).colorScheme;

    final allGroups = groups.value;
    final trimmedQuery = query.value.trim().toLowerCase();
    final filtered = trimmedQuery.isEmpty
        ? allGroups
        : [
            for (final g in allGroups)
              if (g.package.toLowerCase().contains(trimmedQuery)) g,
          ];

    final selectedGroup = filtered.isEmpty
        ? null
        : filtered.firstWhere(
            (g) => g.package == selectedPackage.value,
            orElse: () => filtered.first,
          );

    final Widget leadingButton = IconButton(
      tooltip: asDialog ? '关闭' : '返回',
      icon: Icon(
        asDialog ? AppIcons.close(context) : AppIcons.back(context),
        size: isMac ? 16 : null,
      ),
      onPressed: () => Navigator.of(context).maybePop(),
    );

    Widget buildBody(bool isTwoPane) {
      if (loading.value) {
        return const Center(child: AppActivityIndicator());
      }
      if (loadError.value != null) {
        return const ListStatusView(
          icon: Icons.error_outline,
          message: '加载开源许可失败',
          scrollable: true,
        );
      }

      final materialSearchBorder = OutlineInputBorder(
        borderRadius: BorderRadius.circular(Dimen.radiusFull),
        borderSide: BorderSide.none,
      );
      final appleSearchBorder = OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colorScheme.outlineVariant, width: 0.5),
      );

      final searchField = Padding(
        padding: EdgeInsets.fromLTRB(
          isMac ? 10 : 12,
          10,
          isMac ? 10 : 12,
          isMac ? 6 : 8,
        ),
        child: TextField(
          controller: searchController,
          onChanged: (v) => query.value = v,
          style: TextStyle(fontSize: isMac ? 13 : 14),
          decoration: InputDecoration(
            hintText: '筛选 ${allGroups.length} 个依赖包…',
            isDense: isApple,
            prefixIcon: Icon(AppIcons.search(context), size: isMac ? 15 : 18),
            prefixIconConstraints: isApple
                ? BoxConstraints(
                    minWidth: isMac ? 32 : 38,
                    minHeight: isMac ? 32 : 38,
                  )
                : null,
            suffixIcon: query.value.isNotEmpty
                ? IconButton(
                    tooltip: '清除',
                    icon: Icon(
                      AppIcons.close(context),
                      size: isApple ? 15 : 18,
                    ),
                    onPressed: () {
                      searchController.clear();
                      query.value = '';
                    },
                  )
                : null,
            filled: true,
            fillColor: isApple
                ? colorScheme.surfaceContainerLow
                : colorScheme.surfaceContainerHigh,
            contentPadding: isApple
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            border: isApple ? appleSearchBorder : materialSearchBorder,
            enabledBorder: isApple ? appleSearchBorder : materialSearchBorder,
            focusedBorder: isApple ? null : materialSearchBorder,
          ),
        ),
      );

      final appSummary = Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Text(
          '$applicationName $applicationVersion · Powered by Flutter',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: isMac ? 11.5 : null,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );

      return SafeArea(
        top: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            searchField,
            appSummary,
            if (isApple)
              Divider(
                height: 0.5,
                thickness: 0.5,
                color: colorScheme.outlineVariant,
              ),
            Expanded(
              child: filtered.isEmpty
                  ? ListStatusView(
                      icon: Icons.search_off_outlined,
                      message: '未找到匹配的依赖包',
                      scrollable: true,
                      actionLabel: query.value.isNotEmpty ? '清除筛选' : null,
                      onAction: query.value.isNotEmpty
                          ? () {
                              searchController.clear();
                              query.value = '';
                            }
                          : null,
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                        isApple ? 0 : 12,
                        isMac ? 4 : (isApple ? 0 : 4),
                        isApple ? 0 : 12,
                        16 + MediaQuery.paddingOf(context).bottom,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final group = filtered[index];
                        final selected =
                            isTwoPane &&
                            selectedGroup?.package == group.package;
                        final tile = _LicensePackageTile(
                          group: group,
                          selected: selected,
                          onTap: () {
                            if (isTwoPane) {
                              selectedPackage.value = group.package;
                            } else {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => _LicenseDetailPage(
                                    group: group,
                                    embedded: false,
                                  ),
                                ),
                              );
                            }
                          },
                        );
                        if (isApple) return tile;
                        final card = M3SegmentedCardItem(
                          index: index,
                          count: filtered.length,
                          color: selected
                              ? colorScheme.secondaryContainer
                              : null,
                          child: tile,
                        );
                        if (index == 0) return card;
                        return Padding(
                          padding: const EdgeInsets.only(
                            top: kM3SegmentedCardGap,
                          ),
                          child: card,
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (query.value.isNotEmpty) {
            searchController.clear();
            query.value = '';
          } else {
            Navigator.of(context).maybePop();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: MasterDetailLayout(
          masterBuilder: (context, isTwoPane) => AppScaffold(
            embedded: asDialog,
            leading: leadingButton,
            title: const Text('开源协议与许可'),
            body: buildBody(isTwoPane),
          ),
          detailBuilder: (context) {
            if (loading.value) {
              return const Center(child: AppActivityIndicator());
            }
            if (loadError.value != null) {
              return const MasterDetailEmptyPlaceholder(
                icon: Icons.cloud_off_outlined,
                title: '加载开源许可失败',
              );
            }
            if (selectedGroup == null) {
              return const MasterDetailEmptyPlaceholder(
                icon: Icons.description_outlined,
                title: '选择一个依赖包查看许可详情',
              );
            }
            return _LicenseDetailPage(
              key: ValueKey(selectedGroup.package),
              group: selectedGroup,
              embedded: true,
            );
          },
        ),
      ),
    );
  }
}

class _LicensePackageTile extends StatelessWidget {
  const _LicensePackageTile({
    required this.group,
    required this.selected,
    required this.onTap,
  });

  final _PackageLicenseGroup group;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    final isMac = context.isMacDesktopAppleStyle;
    final subtitle = '${group.entries.length} 份许可';

    if (isApple) {
      final selectedBg = colorScheme.primary.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? 0.22 : 0.14,
      );
      final row = Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isMac ? 10 : 16,
          vertical: isMac ? 7 : 10,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.package,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isMac ? 13 : 15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected
                          ? colorScheme.primary
                          : colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isMac ? 11.5 : 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (!isMac)
              Icon(
                AppIcons.chevronRight(context),
                size: 16,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
              ),
          ],
        ),
      );

      if (isMac) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          child: Material(
            color: selected ? selectedBg : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: onTap, child: row),
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: selected ? selectedBg : Colors.transparent,
            child: InkWell(onTap: onTap, child: row),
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

    final textTheme = Theme.of(context).textTheme;
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      title: Text(
        group.package,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: selected
            ? textTheme.bodyLargeEmphasizedOrSemiBold?.copyWith(
                color: colorScheme.onSecondaryContainer,
              )
            : textTheme.bodyLarge?.copyWith(color: colorScheme.onSurface),
      ),
      subtitle: Text(
        subtitle,
        style: textTheme.bodySmall?.copyWith(
          color: selected
              ? colorScheme.onSecondaryContainer.withValues(alpha: 0.8)
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _LicenseDetailPage extends HookWidget {
  const _LicenseDetailPage({
    super.key,
    required this.group,
    required this.embedded,
  });

  final _PackageLicenseGroup group;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    // 仅在打开当前依赖包详情时懒解析段落，避免进入许可页时一次性解析全部正文卡帧。
    final parsedEntries = useMemoized(
      () => [
        for (final entry in group.entries)
          entry.paragraphs.toList(growable: false),
      ],
      [group],
    );

    return AppScaffold(
      embedded: embedded,
      title: Text(group.package),
      body: SelectionArea(
        child: ReadableListPadding(
          builder: (context, padding) => ListView.separated(
            padding: padding + const EdgeInsets.symmetric(vertical: 16),
            itemCount: parsedEntries.length,
            separatorBuilder: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Divider(
                height: isApple ? 0.5 : 1,
                thickness: isApple ? 0.5 : 1,
                color: colorScheme.outlineVariant,
              ),
            ),
            itemBuilder: (context, index) {
              final paragraphs = parsedEntries[index];
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final paragraph in paragraphs)
                      Padding(
                        padding: EdgeInsets.only(
                          top: 6,
                          left: paragraph.indent > 0
                              ? paragraph.indent * 16.0
                              : 0,
                        ),
                        child: Text(
                          paragraph.text,
                          textAlign:
                              paragraph.indent ==
                                  LicenseParagraph.centeredIndent
                              ? TextAlign.center
                              : TextAlign.start,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.55,
                            fontWeight:
                                paragraph.indent ==
                                    LicenseParagraph.centeredIndent
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
