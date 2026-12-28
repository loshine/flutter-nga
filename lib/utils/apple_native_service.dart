import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// macOS 原生系统菜单栏触发的上下文命令标识。
abstract final class AppleMenuCommand {
  static const String newPost = 'new_post';
  static const String closeDetail = 'close_detail';
  static const String toggleSidebar = 'toggle_sidebar';
  static const String refresh = 'refresh';
  static const String prevPage = 'prev_page';
  static const String nextPage = 'next_page';
  static const String jumpPage = 'jump_page';
}

/// 同步到 macOS 原生系统菜单栏的上下文可用状态（不可执行时置灰而非隐藏）。
@immutable
class AppleMenuState {
  const AppleMenuState({
    this.canNewPost = false,
    this.newPostLabel = '新建主题/回复',
    this.canCloseDetail = false,
    this.canToggleSidebar = false,
    this.sidebarCollapsed = false,
    this.canRefresh = false,
    this.canPrevPage = false,
    this.canNextPage = false,
    this.canJumpPage = false,
  });

  final bool canNewPost;
  final String newPostLabel;
  final bool canCloseDetail;
  final bool canToggleSidebar;
  final bool sidebarCollapsed;
  final bool canRefresh;
  final bool canPrevPage;
  final bool canNextPage;
  final bool canJumpPage;

  Map<String, Object> toMap() => {
    'canNewPost': canNewPost,
    'newPostLabel': newPostLabel,
    'canCloseDetail': canCloseDetail,
    'canToggleSidebar': canToggleSidebar,
    'sidebarCollapsed': sidebarCollapsed,
    'canRefresh': canRefresh,
    'canPrevPage': canPrevPage,
    'canNextPage': canNextPage,
    'canJumpPage': canJumpPage,
  };

  @override
  bool operator ==(Object other) {
    return other is AppleMenuState &&
        canNewPost == other.canNewPost &&
        newPostLabel == other.newPostLabel &&
        canCloseDetail == other.canCloseDetail &&
        canToggleSidebar == other.canToggleSidebar &&
        sidebarCollapsed == other.sidebarCollapsed &&
        canRefresh == other.canRefresh &&
        canPrevPage == other.canPrevPage &&
        canNextPage == other.canNextPage &&
        canJumpPage == other.canJumpPage;
  }

  @override
  int get hashCode => Object.hash(
    canNewPost,
    newPostLabel,
    canCloseDetail,
    canToggleSidebar,
    sidebarCollapsed,
    canRefresh,
    canPrevPage,
    canNextPage,
    canJumpPage,
  );
}

/// 封装 iOS / macOS 专属原生能力（Liquid Glass 检测、macOS 融合标题栏与系统菜单栏控制）。
///
/// 非 Apple 平台或原生侧未注册通道时均安全降级，不抛异常。
abstract final class AppleNativeService {
  static const MethodChannel channel = MethodChannel(
    'io.github.loshine.flutternga/apple_native',
  );

  /// 原生液态玻璃 PlatformView 注册类型（iOS `UiKitView` / macOS `AppKitView`）。
  static const String liquidGlassViewType =
      'io.github.loshine.flutternga/liquid_glass_view';

  static bool? _cachedLiquidGlassSupported;
  static ValueChanged<double>? _trafficLightInsetListener;
  static ValueChanged<String>? _menuNavigateListener;
  static ValueChanged<String>? _menuCommandListener;
  static ValueChanged<bool>? _reduceTransparencyListener;

  @visibleForTesting
  static bool? debugOverrideLiquidGlassSupported;

  @visibleForTesting
  static bool? debugOverrideReduceTransparency;

  /// 监听 macOS 窗口进入/退出全屏导致的红绿灯水平安全区宽度变化。
  static void setTrafficLightInsetListener(ValueChanged<double>? listener) {
    _trafficLightInsetListener = listener;
    _syncMethodCallHandler();
  }

  /// 监听 macOS 原生系统菜单栏触发的页面跳转路径。
  static void setMenuNavigateListener(ValueChanged<String>? listener) {
    _menuNavigateListener = listener;
    _syncMethodCallHandler();
  }

  /// 监听 macOS 原生系统菜单栏触发的上下文命令（⌘N / ⌘W / ⌃⌘S / ⌘R / ⌘[ / ⌘] / ⇧⌘G）。
  static void setMenuCommandListener(ValueChanged<String>? listener) {
    _menuCommandListener = listener;
    _syncMethodCallHandler();
  }

  /// 监听 iOS / macOS 系统「降低透明度」无障碍设置变化。
  static void setReduceTransparencyListener(ValueChanged<bool>? listener) {
    _reduceTransparencyListener = listener;
    _syncMethodCallHandler();
  }

  static void _syncMethodCallHandler() {
    if (!isRealApplePlatform) return;
    final hasListener =
        _trafficLightInsetListener != null ||
        _menuNavigateListener != null ||
        _menuCommandListener != null ||
        _reduceTransparencyListener != null;
    channel.setMethodCallHandler(
      hasListener
          ? (call) async {
              switch (call.method) {
                case 'onTrafficLightInsetChanged':
                  final inset = (call.arguments as num?)?.toDouble() ?? 0.0;
                  _trafficLightInsetListener?.call(inset);
                case 'onMenuNavigate':
                  final path = call.arguments as String?;
                  if (path != null && path.isNotEmpty) {
                    _menuNavigateListener?.call(path);
                  }
                case 'onMenuCommand':
                  final command = call.arguments as String?;
                  if (command != null && command.isNotEmpty) {
                    _menuCommandListener?.call(command);
                  }
                case 'onReduceTransparencyChanged':
                  final enabled = call.arguments as bool? ?? false;
                  _reduceTransparencyListener?.call(enabled);
              }
            }
          : null,
    );
  }

  /// 当前运行宿主是否为真实 Apple 平台（排除 Web）。
  static bool get isRealApplePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// 当前运行宿主是否为真实 macOS。
  static bool get isRealMacOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// 当前运行宿主是否为真实 iOS / iPadOS。
  static bool get isRealIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 检测宿主系统是否支持原生 Liquid Glass（iOS 26+ / macOS 26+）。
  static Future<bool> isLiquidGlassSupported() async {
    if (debugOverrideLiquidGlassSupported != null) {
      return debugOverrideLiquidGlassSupported!;
    }
    if (_cachedLiquidGlassSupported != null) {
      return _cachedLiquidGlassSupported!;
    }
    if (!isRealApplePlatform) {
      _cachedLiquidGlassSupported = false;
      return false;
    }
    try {
      final supported = await channel.invokeMethod<bool>(
        'isLiquidGlassSupported',
      );
      _cachedLiquidGlassSupported = supported ?? false;
      return _cachedLiquidGlassSupported!;
    } on MissingPluginException {
      _cachedLiquidGlassSupported = false;
      return false;
    } on PlatformException {
      _cachedLiquidGlassSupported = false;
      return false;
    }
  }

  /// 查询 iOS / macOS 系统是否开启了「降低透明度（Reduce Transparency）」无障碍设置。
  static Future<bool> isReduceTransparencyEnabled() async {
    if (debugOverrideReduceTransparency != null) {
      return debugOverrideReduceTransparency!;
    }
    if (!isRealApplePlatform) {
      return false;
    }
    try {
      final enabled = await channel.invokeMethod<bool>(
        'isReduceTransparencyEnabled',
      );
      return enabled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 动态同步 macOS 窗口标题栏形态：
  /// - [appleStyle] 为 true 时开启融合透明标题栏并返回左上角红绿灯水平安全区宽度；
  /// - 为 false 时恢复标准标题栏并返回 0。
  ///
  /// 非 macOS 平台直接返回 0。
  static Future<double> setMacWindowStyle({required bool appleStyle}) async {
    if (!isRealMacOS) return 0;
    try {
      final inset = await channel.invokeMethod<num>('setWindowStyle', {
        'appleStyle': appleStyle,
      });
      return inset?.toDouble() ?? (appleStyle ? 72.0 : 0.0);
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }

  /// 同步上下文菜单可用状态与动态标题到 macOS 原生菜单栏；非 macOS 直接忽略。
  static Future<void> updateMacMenuState(AppleMenuState state) async {
    if (!isRealMacOS) return;
    try {
      await channel.invokeMethod<void>('updateMenuState', state.toMap());
    } on MissingPluginException {
      // 测试或非原生壳层忽略
    } on PlatformException {
      // 忽略瞬时平台通道异常
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _cachedLiquidGlassSupported = null;
    _trafficLightInsetListener = null;
    _menuNavigateListener = null;
    _menuCommandListener = null;
    _reduceTransparencyListener = null;
    debugOverrideLiquidGlassSupported = null;
    debugOverrideReduceTransparency = null;
  }
}
