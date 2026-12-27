import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/plugins/login.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/import_cookies_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/constant.dart' show LOGIN_URL_PATH;
import 'package:flutter_nga/utils/route.dart';

import 'desktop_login.dart' if (dart.library.js_interop) 'web_login.dart';
import 'login_script.dart';

/// NGA 登录表单本身的米黄色底色。
const _loginFormBgColor = Color(0xFFFFF6DF);

enum _LoadState { loading, ready, failed }

bool get _usesExternalLogin =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux;

bool get _supportsNativeLogin => !kIsWeb && Platform.operatingSystem == 'ohos';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key, this.asDialog = false});

  /// 是否作为桌面居中模态弹窗展示
  final bool asDialog;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  static const _initialLoadTimeout = Duration(seconds: 15);

  late final _url = Uri.https(Data().domain).resolve(LOGIN_URL_PATH);
  WebViewController? _webViewController;
  bool _loginInProgress = false;
  int _loadAttempt = 0;
  _LoadState _loadState = _LoadState.loading;
  Timer? _loadTimeoutTimer;
  StreamSubscription<dynamic>? _cookieSubscription;

  @override
  void initState() {
    super.initState();
    if (!_usesExternalLogin) _reloadLoginPage();
    if (_supportsNativeLogin) {
      _cookieSubscription = Login.cookieStream.listen((event) {
        if (event is String) _processCookieJson(event);
      });
    }
  }

  @override
  void dispose() {
    _loadTimeoutTimer?.cancel();
    _cookieSubscription?.cancel();
    super.dispose();
  }

  void _finishLoading(_LoadState state) {
    _loadTimeoutTimer?.cancel();
    if (mounted && _loadState != state) setState(() => _loadState = state);
  }

  Future<void> _reloadLoginPage() async {
    setState(() => _loadState = _LoadState.loading);
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = Timer(
      _initialLoadTimeout,
      () => _finishLoading(_LoadState.failed),
    );
    final attempt = ++_loadAttempt;
    bool active() => mounted && attempt == _loadAttempt;
    try {
      final controller = WebViewController();
      _webViewController = controller;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(_loginFormBgColor);
      await controller.setOnJavaScriptAlertDialog((request) async {
        if (active()) await _showWebMessage(request.message);
      });
      await controller.setOnJavaScriptConfirmDialog(
        (request) async =>
            active() &&
            await _showWebMessage(request.message, cancelable: true),
      );
      // 移动端 channel 不提供发送方 origin。只向匹配登录页的脚本传入本次标识。
      final random = Random.secure();
      final prefix = base64Url.encode(
        List.generate(16, (_) => random.nextInt(256)),
      );
      String? payload(JavaScriptMessage event) {
        if (!active() || !event.message.startsWith(prefix)) return null;
        return event.message.substring(prefix.length);
      }

      final script = loginScript(_url, desktop: false, prefix: prefix);
      await controller.addJavaScriptChannel(
        'NgaLogin',
        onMessageReceived: (event) {
          final message = payload(event);
          if (message != null) _processCookieJson(message);
        },
      );
      await controller.addJavaScriptChannel(
        'NgaSelect',
        onMessageReceived: (event) async {
          final message = payload(event);
          if (message == null) return;
          final args = jsonDecode(message) as List;
          final index = await _pickOption(
            title: args[0],
            options: List<String>.from(args[1]),
            selectedIndex: args[2],
          );
          if (active()) {
            await controller.runJavaScript(
              'window.__fngaSelect && window.__fngaSelect($index);',
            );
          }
        },
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) =>
              !request.isMainFrame || isLoginOrigin(request.url, _url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) async {
            if (!active() || _loadState == _LoadState.failed) return;
            try {
              await controller.runJavaScript(script);
              if (active()) _finishLoading(_LoadState.ready);
            } catch (_) {
              if (active()) _finishLoading(_LoadState.failed);
            }
          },
          onWebResourceError: (error) {
            if (active() && error.isForMainFrame == true) {
              _finishLoading(_LoadState.failed);
            }
          },
        ),
      );
      if (active()) await controller.loadRequest(_url);
    } catch (_) {
      if (active()) _finishLoading(_LoadState.failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 返回时先回退 WebView 历史（含 iframe 内的注册、找回密码等跳转），到底再关闭页面。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: _buildScaffold(),
    );
  }

  Future<void> _handleBack() async {
    final controller = _webViewController;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
    } else if (mounted) {
      Routes.pop(context);
    }
  }

  Widget _buildScaffold() {
    final isApple = context.isAppleStyle;
    final showCloseLeading = widget.asDialog || isApple;
    return AppScaffold(
      embedded: widget.asDialog,
      leading: IconButton(
        tooltip: showCloseLeading ? '关闭' : '返回',
        icon: Icon(
          showCloseLeading ? AppIcons.close(context) : AppIcons.back(context),
        ),
        onPressed: showCloseLeading ? () => Routes.pop(context) : _handleBack,
      ),
      title: const Text("登录"),
      actions: <Widget>[
        if (_supportsNativeLogin)
          IconButton(
            tooltip: "原生登录",
            onPressed: _startNativeLogin,
            icon: const Icon(Icons.open_in_browser),
          ),
        IconButton(
          tooltip: "导入 Cookies",
          onPressed: _showImportCookiesDialog,
          icon: Icon(
            isApple ? CupertinoIcons.doc_on_clipboard : Icons.cookie_outlined,
          ),
        ),
      ],
      body: _usesExternalLogin
          ? ExternalLogin(url: _url, onLogin: _processCookieJson)
          : _buildMobileLogin(),
    );
  }

  Widget _buildMobileLogin() {
    return ColoredBox(
      color: _loginFormBgColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_webViewController case final controller?)
            WebViewWidget(key: ObjectKey(controller), controller: controller),
          if (_loadState != _LoadState.ready)
            ColoredBox(
              color: _loginFormBgColor,
              child: Center(
                child: _loadState == _LoadState.loading
                    ? const AppActivityIndicator()
                    : _buildLoadError(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLoadError() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            AppIcons.resolve(context, Icons.cloud_off_outlined),
            size: 36,
            color: Colors.black54,
          ),
          const SizedBox(height: 12),
          const Text(
            '登录页加载超时或异常中断',
            style: TextStyle(color: Colors.black87, fontSize: 15),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _reloadLoginPage, child: const Text('重新加载')),
        ],
      ),
    );
  }

  void _loginSucceeded() {
    if (!mounted) return;
    AppToast.success("登录成功");
    Routes.pop(context);
  }

  Future<void> _processCookieJson(String cookiesJson) async {
    if (!mounted || _loginInProgress) return;
    _loginInProgress = true;
    final accountNotifier = ref.read(accountListProvider.notifier);
    try {
      final result = parseLoginResult(cookiesJson);
      await Data().userRepository.saveLogin(
        result.uid,
        result.token,
        result.username,
      );
      accountNotifier.notifyAccountChanged();
      _loginSucceeded();
    } catch (_) {
      _loginInProgress = false;
      if (mounted) AppToast.error("登录信息无效或保存失败");
    }
  }

  /// 网页 alert / confirm；[cancelable] 为 true 时带「取消」，点外部关闭视为取消
  Future<bool> _showWebMessage(
    String message, {
    bool cancelable = false,
  }) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        if (cancelable) {
          return M3ConfirmDialog(title: '提示', content: message);
        }
        if (dialogContext.isAppleStyle) {
          return CupertinoAlertDialog(
            title: const Text('提示'),
            content: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(message),
            ),
            actions: [
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('确定'),
              ),
            ],
          );
        }
        return M3Dialog(
          title: '提示',
          content: Text(message),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
    return confirmed ?? !cancelable;
  }

  /// 网页 `<select>` 的选项对话框，返回选中的下标，取消时返回 null
  Future<int?> _pickOption({
    required String title,
    required List<String> options,
    required int selectedIndex,
  }) async {
    if (!mounted) return null;
    final resolvedTitle = title.isEmpty ? '请选择' : title;
    if (!context.isAppleStyle) {
      return showM3SelectionSheet<int>(
        context: context,
        builder: (sheetContext) => M3SelectionSheet(
          title: resolvedTitle,
          closeLabel: '取消',
          selectOnArrowNavigation: false,
          children: [
            for (var index = 0; index < options.length; index++)
              M3SelectionOptionTile(
                title: options[index],
                selected: index == selectedIndex,
                onTap: () => Navigator.of(sheetContext).pop(index),
              ),
          ],
        ),
      );
    }
    return showDialog<int>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return M3Dialog(
          title: resolvedTitle,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: options.length,
              separatorBuilder: (_, _) => Divider(
                height: 0.5,
                thickness: 0.5,
                color: colorScheme.outlineVariant,
              ),
              itemBuilder: (_, index) {
                final selected = index == selectedIndex;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => Navigator.of(dialogContext).pop(index),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            options[index],
                            style: TextStyle(
                              color: selected
                                  ? colorScheme.primary
                                  : colorScheme.onSurface,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (selected)
                          Icon(
                            CupertinoIcons.check_mark,
                            size: 16,
                            color: colorScheme.primary,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _startNativeLogin() async {
    try {
      await Login.startLogin();
    } catch (error) {
      AppToast.error(error);
    }
  }

  Future<void> _showImportCookiesDialog() async {
    if (_loginInProgress) return;
    _loginInProgress = true;
    final imported = await showDialog<bool>(
      context: context,
      builder: (_) =>
          ImportCookiesDialog(cookiesCallback: _saveImportedCookies),
    );
    _loginInProgress = false;
    if (imported == true) _loginSucceeded();
  }

  Future<void> _saveImportedCookies(String cookies) async {
    final accountNotifier = ref.read(accountListProvider.notifier);
    await Data().userRepository.saveLoginCookies(cookies);
    accountNotifier.notifyAccountChanged();
  }
}
