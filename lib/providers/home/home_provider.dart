import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/utils/apple_native_service.dart';

class HomeIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setIndex(int index) {
    state = index;
  }
}

final homeIndexProvider = NotifierProvider<HomeIndexNotifier, int>(
  HomeIndexNotifier.new,
);

class ForumGroupFabVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void setVisible(bool visible) {
    state = visible;
  }
}

final forumGroupFabVisibleProvider =
    NotifierProvider<ForumGroupFabVisibleNotifier, bool>(
      ForumGroupFabVisibleNotifier.new,
    );

class LibraryHubTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setTab(int tab) => state = tab;
}

final libraryHubTabProvider = NotifierProvider<LibraryHubTabNotifier, int>(
  LibraryHubTabNotifier.new,
);

class InboxHubTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setTab(int tab) => state = tab;
}

final inboxHubTabProvider = NotifierProvider<InboxHubTabNotifier, int>(
  InboxHubTabNotifier.new,
);

typedef WorkspaceMenuRouteHandler = bool Function(String path);

/// 协调 macOS 原生系统菜单（⌘1~⌘4、⌘,）与当前活跃的三栏工作区。
///
/// 不持有 UI 状态、不触发 rebuild；工作区挂载时注册，卸载时注销。
class WorkspaceMenuController {
  WorkspaceMenuRouteHandler? _handler;

  bool get hasHandler => _handler != null;

  void register(WorkspaceMenuRouteHandler handler) {
    _handler = handler;
  }

  void unregister(WorkspaceMenuRouteHandler handler) {
    if (identical(_handler, handler)) {
      _handler = null;
    }
  }

  bool dispatch(String path) => _handler?.call(path) ?? false;
}

final workspaceMenuControllerProvider = Provider<WorkspaceMenuController>(
  (_) => WorkspaceMenuController(),
);

/// 侧边栏菜单命令槽位（由 [AppleWorkspaceShell] 注册）。
class MacSidebarMenuSlot {
  const MacSidebarMenuSlot({
    required this.collapsed,
    required this.onToggle,
    this.isActive,
  });

  final bool collapsed;
  final VoidCallback onToggle;

  /// 槽位所属路由当前是否处于栈顶活跃态；缺省视为始终活跃。
  final bool Function()? isActive;
}

/// 列表栏菜单命令槽位（由当前活跃版块/列表页注册）。
class MacListPaneMenuSlot {
  const MacListPaneMenuSlot({
    this.onRefresh,
    this.onNewPost,
    this.newPostLabel = '新建主题',
    this.isActive,
  });

  final VoidCallback? onRefresh;
  final VoidCallback? onNewPost;
  final String newPostLabel;

  /// 槽位所属路由当前是否处于栈顶活跃态；缺省视为始终活跃。
  final bool Function()? isActive;
}

/// 帖子详情阅读栏菜单命令槽位（由当前活跃 [TopicDetailPage] 注册，优先级高于列表栏）。
class MacTopicDetailMenuSlot {
  const MacTopicDetailMenuSlot({
    this.onReply,
    this.onClose,
    this.onRefresh,
    this.onPrevPage,
    this.onNextPage,
    this.onJumpPage,
    this.isActive,
  });

  final VoidCallback? onReply;
  final VoidCallback? onClose;
  final VoidCallback? onRefresh;
  final VoidCallback? onPrevPage;
  final VoidCallback? onNextPage;
  final VoidCallback? onJumpPage;

  /// 槽位所属路由当前是否处于栈顶活跃态；缺省视为始终活跃。
  final bool Function()? isActive;
}

/// 协调 macOS 原生菜单栏上下文命令（⌘N / ⌘W / ⌃⌘S / ⌘R / ⌘[ / ⌘] / ⇧⌘G）
/// 与其可用态同步；不可执行的命令在菜单中置灰而非隐藏。
class MacMenuCommandController {
  MacMenuCommandController({ValueChanged<AppleMenuState>? onStateChanged})
    : _stateChangedCallback = onStateChanged;

  final ValueChanged<AppleMenuState>? _stateChangedCallback;

  MacSidebarMenuSlot? _sidebar;
  final List<(Object token, MacListPaneMenuSlot slot)> _listPanes = [];
  final List<(Object token, MacTopicDetailMenuSlot slot)> _topicDetails = [];
  bool _routeCanPop = false;
  VoidCallback? _fallbackClose;
  AppleMenuState _lastSynced = const AppleMenuState();

  AppleMenuState get currentState => _computeState();

  void setSidebar(MacSidebarMenuSlot? slot) {
    _sidebar = slot;
    _sync();
  }

  void setListPane(Object token, MacListPaneMenuSlot slot) {
    final idx = _listPanes.indexWhere((e) => identical(e.$1, token));
    if (idx >= 0) {
      _listPanes[idx] = (token, slot);
    } else {
      _listPanes.add((token, slot));
    }
    _sync();
  }

  void clearListPane(Object token) {
    final before = _listPanes.length;
    _listPanes.removeWhere((e) => identical(e.$1, token));
    if (_listPanes.length != before) _sync();
  }

  void setTopicDetail(Object token, MacTopicDetailMenuSlot slot) {
    final idx = _topicDetails.indexWhere((e) => identical(e.$1, token));
    if (idx >= 0) {
      _topicDetails[idx] = (token, slot);
    } else {
      _topicDetails.add((token, slot));
    }
    _sync();
  }

  void clearTopicDetail(Object token) {
    final before = _topicDetails.length;
    _topicDetails.removeWhere((e) => identical(e.$1, token));
    if (_topicDetails.length != before) _sync();
  }

  void setRouteCloseFallback({required bool canPop, VoidCallback? onClose}) {
    _routeCanPop = canPop;
    _fallbackClose = onClose;
    _sync();
  }

  /// 路由栈或弹窗状态变化时重新计算活跃槽位并同步原生菜单可用态。
  void sync() => _sync();

  bool _isSlotActive(bool Function()? isActive) =>
      isActive == null || isActive();

  MacSidebarMenuSlot? get _activeSidebar =>
      _sidebar != null && _isSlotActive(_sidebar!.isActive) ? _sidebar : null;

  MacListPaneMenuSlot? get _activeListPane {
    for (var i = _listPanes.length - 1; i >= 0; i--) {
      final slot = _listPanes[i].$2;
      if (_isSlotActive(slot.isActive)) return slot;
    }
    return null;
  }

  MacTopicDetailMenuSlot? get _activeTopicDetail {
    for (var i = _topicDetails.length - 1; i >= 0; i--) {
      final slot = _topicDetails[i].$2;
      if (_isSlotActive(slot.isActive)) return slot;
    }
    return null;
  }

  AppleMenuState _computeState() {
    final topic = _activeTopicDetail;
    final list = _activeListPane;
    final sidebar = _activeSidebar;
    final canReply = topic?.onReply != null;
    final canListNewPost = list?.onNewPost != null;
    return AppleMenuState(
      canNewPost: canReply || canListNewPost,
      newPostLabel: canReply
          ? '回复主题'
          : (canListNewPost ? list!.newPostLabel : '新建主题/回复'),
      canCloseDetail:
          topic?.onClose != null || (_routeCanPop && _fallbackClose != null),
      canToggleSidebar: sidebar != null,
      sidebarCollapsed: sidebar?.collapsed ?? false,
      canRefresh: topic?.onRefresh != null || list?.onRefresh != null,
      canPrevPage: topic?.onPrevPage != null,
      canNextPage: topic?.onNextPage != null,
      canJumpPage: topic?.onJumpPage != null,
    );
  }

  void _sync() {
    final next = _computeState();
    if (next == _lastSynced) return;
    _lastSynced = next;
    if (_stateChangedCallback != null) {
      _stateChangedCallback(next);
    } else {
      unawaited(AppleNativeService.updateMacMenuState(next));
    }
  }

  /// 分发来自 macOS 原生菜单栏的上下文命令；命中可执行处理器返回 `true`。
  bool dispatch(String commandId) {
    final topic = _activeTopicDetail;
    final list = _activeListPane;
    switch (commandId) {
      case AppleMenuCommand.newPost:
        if (topic?.onReply != null) {
          topic!.onReply!();
          return true;
        }
        if (list?.onNewPost != null) {
          list!.onNewPost!();
          return true;
        }
        return false;
      case AppleMenuCommand.closeDetail:
        if (topic?.onClose != null) {
          topic!.onClose!();
          return true;
        }
        if (_routeCanPop && _fallbackClose != null) {
          _fallbackClose!();
          return true;
        }
        return false;
      case AppleMenuCommand.toggleSidebar:
        final sidebar = _activeSidebar;
        if (sidebar != null) {
          sidebar.onToggle();
          return true;
        }
        return false;
      case AppleMenuCommand.refresh:
        if (topic?.onRefresh != null) {
          topic!.onRefresh!();
          return true;
        }
        if (list?.onRefresh != null) {
          list!.onRefresh!();
          return true;
        }
        return false;
      case AppleMenuCommand.prevPage:
        if (topic?.onPrevPage != null) {
          topic!.onPrevPage!();
          return true;
        }
        return false;
      case AppleMenuCommand.nextPage:
        if (topic?.onNextPage != null) {
          topic!.onNextPage!();
          return true;
        }
        return false;
      case AppleMenuCommand.jumpPage:
        if (topic?.onJumpPage != null) {
          topic!.onJumpPage!();
          return true;
        }
        return false;
      default:
        return false;
    }
  }
}

final macMenuCommandControllerProvider = Provider<MacMenuCommandController>(
  (_) => MacMenuCommandController(),
);
