import 'dart:async';

import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoTheme, GlobalCupertinoLocalizations;
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/home/home_provider.dart';
import 'package:flutter_nga/providers/message/conversation_list_provider.dart';
import 'package:flutter_nga/providers/notification/notification_list_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_detail_dialog.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_cupertino_refresh.dart';
import 'package:flutter_nga/ui/widget/app_adaptive_theme.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/m3_expressive_refresh.dart';
import 'package:flutter_nga/ui/widget/simple_scroll_behavior.dart';
import 'package:flutter_nga/ui/widget/video_pip_overlay.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';
import 'package:flutter_nga/utils/deep_link_service.dart';
import 'package:flutter_nga/utils/external_browser.dart';
import 'package:flutter_nga/utils/linkroute/link_route.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/route_observer.dart';
import 'package:flutter_nga/utils/text_undo_service.dart';
import 'package:flutter_nga/utils/theme_builder.dart';
import 'package:flutter_nga/utils/unread_notification_service.dart';

const _workspaceMenuPaths = {
  Routes.FAVOURITE_TOPICS,
  Routes.BOOKMARKS,
  Routes.TOPIC_HISTORY,
  Routes.CONVERSATIONS,
  Routes.NOTIFICATIONS,
  Routes.SETTINGS,
};

/// 跟踪当前顶层路由，用于识别是否有模态弹窗 / Sheet 正在展示，并在路由栈变动时通知外部同步菜单态。
class TopRouteObserver extends NavigatorObserver {
  TopRouteObserver({this.onTopRouteChanged});

  final VoidCallback? onTopRouteChanged;
  Route<dynamic>? _topRoute;

  bool get hasPopupOnTop => _topRoute is PopupRoute<dynamic>;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _topRoute = route;
    onTopRouteChanged?.call();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _topRoute = previousRoute;
    onTopRouteChanged?.call();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (identical(_topRoute, oldRoute) || _topRoute == null) {
      _topRoute = newRoute;
      onTopRouteChanged?.call();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(_topRoute, route)) {
      _topRoute = previousRoute;
      onTopRouteChanged?.call();
    }
  }
}

/// 分发 macOS 原生系统菜单（⌘F、⌘,、⌘1~⌘4、关于）触发的导航事件：
/// - 顶层存在模态弹窗/Sheet 或处于启动页/发帖页时忽略；
/// - 基于 `router.state.uri.path`（含 imperative push 栈顶）去重，避免连按快捷键重复压栈；
/// - 三栏工作区活跃时，将工作区内置入口交由工作区切换侧边栏或打开居中设置 Sheet。
@visibleForTesting
void dispatchNativeMenuNavigate({
  required GoRouter router,
  required TopRouteObserver routeObserver,
  required WorkspaceMenuController workspaceMenu,
  required String path,
}) {
  if (routeObserver.hasPopupOnTop) return;

  final config = router.routerDelegate.currentConfiguration;
  final topPath = config.isEmpty ? null : router.state.uri.path;
  if (topPath == Routes.SPLASH || topPath == Routes.TOPIC_PUBLISH) return;
  if (topPath == path) return;

  if (workspaceMenu.hasHandler && _workspaceMenuPaths.contains(path)) {
    while (router.canPop() &&
        !routeObserver.hasPopupOnTop &&
        router.state.uri.path != Routes.HOME) {
      router.pop();
    }
    if (routeObserver.hasPopupOnTop) return;
    if (workspaceMenu.dispatch(path)) {
      return;
    }
  }

  router.push(path);
}

/// 分发 macOS 原生系统菜单触发的上下文命令（⌘N / ⌘W / ⌃⌘S / ⌘R / ⌘[ / ⌘] / ⇧⌘G）：
/// 顶层存在模态弹窗/Sheet 或处于启动页/发帖页时忽略。
@visibleForTesting
bool dispatchNativeMenuCommand({
  required GoRouter router,
  required TopRouteObserver routeObserver,
  required MacMenuCommandController menuCommands,
  required String commandId,
}) {
  if (routeObserver.hasPopupOnTop) return false;
  final config = router.routerDelegate.currentConfiguration;
  final topPath = config.isEmpty ? null : router.state.uri.path;
  if (topPath == Routes.SPLASH || topPath == Routes.TOPIC_PUBLISH) {
    return false;
  }
  return menuCommands.dispatch(commandId);
}

/// 分发来自系统应用链接（Deep Link）的外部 NGA URL：
/// - 帖子/版面/用户/搜索通过 `router.push` 压栈，保留底部首页导航栈，并对栈顶同地址去重；
/// - 单楼层回复弹出 [ReplyDetailDialog]；
/// - 暂不支持的 NGA 路径回落到外部浏览器（由 [onUnsupportedLink] 兜底，避免自循环）。
@visibleForTesting
void dispatchDeepLink({
  required GoRouter router,
  required NavigatorState? navigatorState,
  required String link,
  String? extraAllowedHost,
  ReplyOpenMode replyOpenMode = ReplyOpenMode.locateInTopic,
  void Function(Uri uri)? onUnsupportedLink,
}) {
  final target = NgaLinkParser.parse(
    link,
    allowRelative: false,
    extraAllowedHost: extraAllowedHost,
    replyOpenMode: replyOpenMode,
  );
  if (target == null) {
    final uri = Uri.tryParse(link.trim());
    if (uri != null && uri.hasScheme) {
      onUnsupportedLink?.call(uri);
    }
    return;
  }

  switch (target) {
    case ReplyLinkTarget(:final pid, :final tid):
      final context = navigatorState?.context;
      if (context == null || !context.mounted) return;
      showDialog<void>(
        context: context,
        builder: (_) => ReplyDetailDialog(pid: pid, tid: tid),
      );
    case TopicLinkTarget():
      _pushRouteIfNotTop(router, target.toRouteLocation());
    case ForumLinkTarget():
      _pushRouteIfNotTop(router, target.toRouteLocation());
    case SearchTopicLinkTarget():
      _pushRouteIfNotTop(router, target.toRouteLocation());
    case UserLinkTarget():
      _pushRouteIfNotTop(router, target.toRouteLocation());
  }
}

void _pushRouteIfNotTop(GoRouter router, String location) {
  final config = router.routerDelegate.currentConfiguration;
  if (config.isNotEmpty && router.state.uri.toString() == location) {
    return;
  }
  router.push(location);
}

class MyApp extends ConsumerStatefulWidget {
  final AdaptiveThemeMode? savedThemeMode;

  const MyApp({super.key, this.savedThemeMode});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final GoRouter _router;
  late final DeepLinkController _deepLinkController;
  late final TopRouteObserver _topRouteObserver;
  bool _menuRouteSyncScheduled = false;
  bool? _lastRefreshIsApple;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    debugPrint('current state : $state');
    if (state == AppLifecycleState.resumed) {
      ref.read(favouriteForumListProvider.notifier).retryOnAppResume();
    }
  }

  @override
  void didHaveMemoryPressure() {
    NgaContentParser.clearCache();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _deepLinkController = DeepLinkController(onDispatch: _handleDeepLink);
    _topRouteObserver = TopRouteObserver(
      onTopRouteChanged: _scheduleMacMenuRouteSync,
    );
    _router = GoRouter(
      navigatorKey: _navigatorKey,
      routes: buildRoutes(),
      observers: [appRouteObserver, _topRouteObserver],
    );
    _router.routerDelegate.addListener(_onRouterChanged);
    Routes.configureRoutes(_router);
    if (AppleNativeService.isRealMacOS) {
      AppleNativeService.setMenuNavigateListener(_handleNativeMenuNavigate);
      AppleNativeService.setMenuCommandListener(_handleNativeMenuCommand);
    }
    if (DeepLinkService.isAndroid) {
      DeepLinkService.setLinkListener(_deepLinkController.handleIncomingLink);
      unawaited(
        DeepLinkService.getInitialLink().then(
          _deepLinkController.handleIncomingLink,
        ),
      );
    }
    TextUndoService.attach();
  }

  @override
  void dispose() {
    TextUndoService.detach();
    _router.routerDelegate.removeListener(_onRouterChanged);
    if (DeepLinkService.isAndroid) {
      DeepLinkService.setLinkListener(null);
    }
    if (AppleNativeService.isRealMacOS) {
      AppleNativeService.setMenuNavigateListener(null);
      AppleNativeService.setMenuCommandListener(null);
    }
    WidgetsBinding.instance.removeObserver(this);
    Data().close();
    super.dispose();
  }

  void _scheduleMacMenuRouteSync() {
    if (!AppleNativeService.isRealMacOS || _menuRouteSyncScheduled) return;
    _menuRouteSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _menuRouteSyncScheduled = false;
      if (!mounted) return;
      _syncMacMenuRouteState();
    });
  }

  void _syncMacMenuRouteState() {
    if (!AppleNativeService.isRealMacOS) return;
    final config = _router.routerDelegate.currentConfiguration;
    final topPath = config.isEmpty ? null : _router.state.uri.path;
    final canCloseRoute =
        !_topRouteObserver.hasPopupOnTop &&
        _router.canPop() &&
        topPath != Routes.SPLASH &&
        topPath != Routes.HOME;
    ref
        .read(macMenuCommandControllerProvider)
        .setRouteCloseFallback(
          canPop: canCloseRoute,
          onClose: canCloseRoute ? () => _router.pop() : null,
        );
  }

  void _onRouterChanged() {
    _syncMacMenuRouteState();
    if (_deepLinkController.isReady) return;
    final config = _router.routerDelegate.currentConfiguration;
    if (config.isEmpty) return;
    if (_router.state.uri.path == Routes.SPLASH) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _deepLinkController.markReady();
    });
  }

  void _handleDeepLink(String link) {
    final inboxRoute = UnreadNotificationService.routeForLink(link);
    if (inboxRoute != null) {
      unawaited(_openInbox(inboxRoute));
      return;
    }
    unawaited(_dispatchDeepLinkAsync(link));
  }

  /// 点击未读通知后打开对应列表；已在该页时改为刷新。
  Future<void> _openInbox(String route) async {
    final config = _router.routerDelegate.currentConfiguration;
    if (config.isEmpty || _router.state.uri.path != route) {
      _router.push(route);
      return;
    }
    try {
      if (route == Routes.NOTIFICATIONS) {
        await ref.read(notificationListProvider.notifier).refresh();
      } else {
        await ref.read(conversationListProvider.notifier).refresh();
      }
    } catch (err) {
      debugPrint('刷新消息列表失败: $err');
    }
  }

  Future<void> _dispatchDeepLinkAsync(String link) async {
    try {
      await ref.read(interfaceSettingsProvider.notifier).ensureInitialized();
    } catch (err, stack) {
      debugPrint('DeepLink: 读取界面设置失败，回退默认模式: $err\n$stack');
    }
    if (!mounted) return;
    dispatchDeepLink(
      router: _router,
      navigatorState: _navigatorKey.currentState,
      link: link,
      extraAllowedHost: Data().domain,
      replyOpenMode: ref.read(interfaceSettingsProvider).replyOpenMode,
      onUnsupportedLink: (uri) {
        unawaited(
          openInExternalBrowser(uri).then((opened) {
            if (!opened) AppToast.warning('暂不支持直接打开此链接');
          }),
        );
      },
    );
  }

  void _handleNativeMenuNavigate(String path) {
    dispatchNativeMenuNavigate(
      router: _router,
      routeObserver: _topRouteObserver,
      workspaceMenu: ref.read(workspaceMenuControllerProvider),
      path: path,
    );
  }

  void _handleNativeMenuCommand(String commandId) {
    dispatchNativeMenuCommand(
      router: _router,
      routeObserver: _topRouteObserver,
      menuCommands: ref.read(macMenuCommandControllerProvider),
      commandId: commandId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = ref.watch(
      designStyleProvider.select((s) => s.effectiveStyle),
    );
    final isAppleStyle = effectiveStyle == AppDesignStyle.apple;
    final seedColor = ref.watch(
      themeProvider.select(
        (s) => s.effectiveSeedColorFor(isAppleStyle: isAppleStyle),
      ),
    );
    final isDynamic = ref.watch(
      themeProvider.select(
        (s) => s.isDynamicColorActiveFor(isAppleStyle: isAppleStyle),
      ),
    );
    final rawIsDynamic = ref.watch(
      themeProvider.select((s) => s.isDynamicColorActive),
    );
    final isMacDesktop =
        isAppleStyle &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);

    final adaptiveThemeApp = AppAdaptiveTheme(
      initialMode: widget.savedThemeMode,
      builder: (theme, darkTheme) {
        // Apple 风格下动态取色失效：若底层 AdaptiveTheme 仍持有 Material 态的动态配色，
        // 此处按用户预设 seedColor 重建基础主题，防止残留动态辅色并在切回 Material 时无缝恢复。
        final baseLight = isAppleStyle && rawIsDynamic
            ? ThemeBuilder.buildLightTheme(seedColor)
            : theme;
        final baseDark = isAppleStyle && rawIsDynamic
            ? ThemeBuilder.buildDarkTheme(seedColor)
            : darkTheme;
        final styledLight = ThemeBuilder.applyDesignStyle(
          baseLight,
          isAppleStyle: isAppleStyle,
          isMacDesktop: isMacDesktop,
          seedColor: seedColor,
        );
        final styledDark = ThemeBuilder.applyDesignStyle(
          baseDark,
          isAppleStyle: isAppleStyle,
          isMacDesktop: isMacDesktop,
          seedColor: seedColor,
        );
        final highContrastLight = ThemeBuilder.applyDesignStyle(
          ThemeBuilder.buildHighContrastLightTheme(
            seedColor,
            isDynamic: isDynamic,
          ),
          isAppleStyle: isAppleStyle,
          isMacDesktop: isMacDesktop,
          isHighContrast: true,
          seedColor: seedColor,
        );
        final highContrastDark = ThemeBuilder.applyDesignStyle(
          ThemeBuilder.buildHighContrastDarkTheme(
            seedColor,
            isDynamic: isDynamic,
          ),
          isAppleStyle: isAppleStyle,
          isMacDesktop: isMacDesktop,
          isHighContrast: true,
          seedColor: seedColor,
        );

        return MaterialApp.router(
          debugShowCheckedModeBanner: false,
          routerConfig: _router,
          shortcuts: TextUndoService.buildAppShortcuts(),
          builder: (context, child) {
            final appTheme = Theme.of(context);
            final colorScheme = appTheme.colorScheme;
            final isDark = appTheme.brightness == Brightness.dark;
            final overlayStyle =
                (isDark
                        ? SystemUiOverlayStyle.light
                        : SystemUiOverlayStyle.dark)
                    .copyWith(
                      statusBarColor: Colors.transparent,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarContrastEnforced: false,
                    );
            if (_lastRefreshIsApple != isAppleStyle) {
              _lastRefreshIsApple = isAppleStyle;
              EasyRefresh.defaultHeaderBuilder = isAppleStyle
                  ? () => const AppCupertinoRefreshHeader()
                  : () => const M3ExpressiveRefreshHeader();
              EasyRefresh.defaultFooterBuilder = isAppleStyle
                  ? () => const CupertinoFooter()
                  : () => const M3ExpressiveLoadFooter();
            }
            final appContent = VideoPipRootHost(
              navigatorKey: _navigatorKey,
              child: ScrollConfiguration(
                behavior: SimpleScrollBehavior(isAppleStyle: isAppleStyle),
                child: child!,
              ),
            );
            // 仅 Apple 风格在根部包裹 CupertinoTheme：CupertinoTheme 会注入
            // IconTheme(color: primary)，若包在 Material 分支外层会覆盖 Material 默认
            // IconTheme，导致 IconButton.filled 前景色被染成 primary 与背景融为一体。
            // Material 分支的偶发 Cupertino 控件已由 ThemeData.cupertinoOverrideTheme 覆盖。
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: isAppleStyle
                  ? CupertinoTheme(
                      data: ThemeBuilder.buildCupertinoTheme(
                        colorScheme,
                        isMacDesktop: isMacDesktop,
                        isHighContrast: MediaQuery.highContrastOf(context),
                      ),
                      child: appContent,
                    )
                  : appContent,
            );
          },
          theme: styledLight,
          darkTheme: styledDark,
          highContrastTheme: highContrastLight,
          highContrastDarkTheme: highContrastDark,
          localizationsDelegates: [
            GlobalWidgetsLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: [const Locale('en'), const Locale('zh', 'CN')],
          localeResolutionCallback: (locale, supportedLocales) => locale,
        );
      },
    );

    return Consumer(
      child: adaptiveThemeApp,
      builder: (context, ref, child) {
        final designState = ref.watch(designStyleProvider);
        final darkMediaDimEnabled = ref.watch(
          themeProvider.select((s) => s.darkMediaDimEnabled),
        );
        final darkMediaDimOpacity = ref.watch(
          themeProvider.select((s) => s.darkMediaDimOpacity),
        );
        return DarkMediaDimScope(
          enabled: darkMediaDimEnabled,
          opacity: darkMediaDimOpacity,
          child: AppDesignStyleScope(
            style: designState.effectiveStyle,
            nativeLiquidGlassSupported: designState.nativeLiquidGlassSupported,
            macTitlebarInset: designState.macTitlebarInset,
            reduceTransparency: designState.reduceTransparency,
            child: child!,
          ),
        );
      },
    );
  }
}
