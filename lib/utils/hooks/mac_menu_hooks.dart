import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/home/home_provider.dart';

/// 注册当前列表栏的 macOS 原生菜单槽位（⌘R 刷新 / ⌘N 新建主题）。
///
/// 仅在 [enabled] 为 `true` 时读取 `ModalRoute.of(context)` 并注册槽位，
/// 避免非 macOS 或隐藏顶栏的子页面订阅路由状态变化。
void useMacListPaneMenu(
  WidgetRef ref, {
  required bool enabled,
  VoidCallback? onRefresh,
  VoidCallback? onNewPost,
  String newPostLabel = '新建主题',
}) {
  final context = useContext();
  final currentRoute = enabled ? ModalRoute.of(context) : null;
  final token = useMemoized(Object.new);
  final handlersRef =
      useRef<({VoidCallback? onRefresh, VoidCallback? onNewPost})>((
        onRefresh: null,
        onNewPost: null,
      ));
  handlersRef.value = (onRefresh: onRefresh, onNewPost: onNewPost);

  final hasRefresh = onRefresh != null;
  final hasNewPost = onNewPost != null;

  useEffect(() {
    final menuCommands = ref.read(macMenuCommandControllerProvider);
    if (!enabled) {
      menuCommands.clearListPane(token);
      return null;
    }
    menuCommands.setListPane(
      token,
      MacListPaneMenuSlot(
        onRefresh: hasRefresh
            ? () => handlersRef.value.onRefresh?.call()
            : null,
        onNewPost: hasNewPost
            ? () => handlersRef.value.onNewPost?.call()
            : null,
        newPostLabel: newPostLabel,
        isActive: () => currentRoute?.isCurrent ?? true,
      ),
    );
    return null;
  }, [enabled, hasRefresh, hasNewPost, newPostLabel, currentRoute]);

  useEffect(() {
    final menuCommands = ref.read(macMenuCommandControllerProvider);
    return () => menuCommands.clearListPane(token);
  }, const []);
}

/// 注册当前帖子详情阅读栏的 macOS 原生菜单槽位（⌘N 回复 / ⌘W 关闭 / ⌘R 刷新 / 翻页与跳页）。
///
/// 仅在 [enabled] 为 `true` 时读取 `ModalRoute.of(context)` 并注册槽位。
void useMacTopicDetailMenu(
  WidgetRef ref, {
  required bool enabled,
  VoidCallback? onReply,
  VoidCallback? onClose,
  VoidCallback? onRefresh,
  VoidCallback? onPrevPage,
  VoidCallback? onNextPage,
  VoidCallback? onJumpPage,
}) {
  final context = useContext();
  final currentRoute = enabled ? ModalRoute.of(context) : null;
  final token = useMemoized(Object.new);
  final handlersRef =
      useRef<
        ({
          VoidCallback? onReply,
          VoidCallback? onClose,
          VoidCallback? onRefresh,
          VoidCallback? onPrevPage,
          VoidCallback? onNextPage,
          VoidCallback? onJumpPage,
        })
      >((
        onReply: null,
        onClose: null,
        onRefresh: null,
        onPrevPage: null,
        onNextPage: null,
        onJumpPage: null,
      ));
  handlersRef.value = (
    onReply: onReply,
    onClose: onClose,
    onRefresh: onRefresh,
    onPrevPage: onPrevPage,
    onNextPage: onNextPage,
    onJumpPage: onJumpPage,
  );

  final hasReply = onReply != null;
  final hasClose = onClose != null;
  final hasRefresh = onRefresh != null;
  final hasPrevPage = onPrevPage != null;
  final hasNextPage = onNextPage != null;
  final hasJumpPage = onJumpPage != null;

  useEffect(
    () {
      final menuCommands = ref.read(macMenuCommandControllerProvider);
      if (!enabled) {
        menuCommands.clearTopicDetail(token);
        return null;
      }
      menuCommands.setTopicDetail(
        token,
        MacTopicDetailMenuSlot(
          onReply: hasReply ? () => handlersRef.value.onReply?.call() : null,
          onClose: hasClose ? () => handlersRef.value.onClose?.call() : null,
          onRefresh: hasRefresh
              ? () => handlersRef.value.onRefresh?.call()
              : null,
          onPrevPage: hasPrevPage
              ? () => handlersRef.value.onPrevPage?.call()
              : null,
          onNextPage: hasNextPage
              ? () => handlersRef.value.onNextPage?.call()
              : null,
          onJumpPage: hasJumpPage
              ? () => handlersRef.value.onJumpPage?.call()
              : null,
          isActive: () => currentRoute?.isCurrent ?? true,
        ),
      );
      return null;
    },
    [
      enabled,
      hasReply,
      hasClose,
      hasRefresh,
      hasPrevPage,
      hasNextPage,
      hasJumpPage,
      currentRoute,
    ],
  );

  useEffect(() {
    final menuCommands = ref.read(macMenuCommandControllerProvider);
    return () => menuCommands.clearTopicDetail(token);
  }, const []);
}

/// 注册侧边栏折叠状态与切换命令到 macOS 原生「显示」菜单（⌃⌘S）。
void useMacSidebarMenu(
  WidgetRef ref, {
  required bool collapsed,
  required VoidCallback onToggle,
}) {
  final context = useContext();
  final currentRoute = ModalRoute.of(context);
  final onToggleRef = useRef<VoidCallback?>(null);
  onToggleRef.value = onToggle;

  useEffect(() {
    final menuCommands = ref.read(macMenuCommandControllerProvider);
    menuCommands.setSidebar(
      MacSidebarMenuSlot(
        collapsed: collapsed,
        onToggle: () => onToggleRef.value?.call(),
        isActive: () => currentRoute?.isCurrent ?? true,
      ),
    );
    return null;
  }, [collapsed, currentRoute]);

  useEffect(() {
    final menuCommands = ref.read(macMenuCommandControllerProvider);
    return () => menuCommands.setSidebar(null);
  }, const []);
}
