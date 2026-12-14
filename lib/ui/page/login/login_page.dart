import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:flutter_nga/data/data.dart';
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

bool get _isDesktopLoginHost =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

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
  bool _saving = false;
  bool _importing = false;
  int _loadAttempt = 0;
  bool _isLoading = true;
  bool _loadFailed = false;
  Timer? _loadTimeoutTimer;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && !_isDesktopLoginHost) _reloadLoginPage();
  }

  @override
  void dispose() {
    _loadTimeoutTimer?.cancel();
    super.dispose();
  }

  void _startLoadTimeout() {
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = Timer(_initialLoadTimeout, () {
      if (!mounted || !_isLoading) return;
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
    });
  }

  void _finishLoading({bool failed = false}) {
    _loadTimeoutTimer?.cancel();
    if (!mounted) return;
    if (_isLoading || _loadFailed != failed) {
      setState(() {
        _isLoading = false;
        _loadFailed = failed;
      });
    }
  }

  Future<void> _reloadLoginPage() async {
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });
    _startLoadTimeout();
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
      await controller.addJavaScriptChannel(
        'NgaLogin',
        onMessageReceived: (event) {
          if (active() && event.message.startsWith(prefix)) {
            _processCookieJson(event.message.substring(prefix.length));
          }
        },
      );
      await controller.addJavaScriptChannel(
        'NgaSelect',
        onMessageReceived: (event) async {
          if (!active() || !event.message.startsWith(prefix)) return;
          final args =
              jsonDecode(event.message.substring(prefix.length)) as List;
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
            if (!active() || _loadFailed) return;
            try {
              await controller.runJavaScript(
                loginScript(_url, desktop: false, prefix: prefix),
              );
              if (active()) _finishLoading();
            } catch (_) {
              if (active()) _finishLoading(failed: true);
            }
          },
          onWebResourceError: (error) {
            if (active() && error.isForMainFrame == true) {
              _finishLoading(failed: true);
            }
          },
        ),
      );
      if (active()) await controller.loadRequest(_url);
    } catch (_) {
      if (active()) _finishLoading(failed: true);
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
        IconButton(
          tooltip: "导入 Cookies",
          onPressed: _showImportCookiesDialog,
          icon: Icon(
            isApple ? CupertinoIcons.doc_on_clipboard : Icons.cookie_outlined,
          ),
        ),
      ],
      body: kIsWeb || _isDesktopLoginHost
          ? ExternalLogin(url: _url, onLogin: _processCookieJson)
          : ColoredBox(
              color: _loginFormBgColor,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_webViewController case final controller?)
                    WebViewWidget(
                      key: ObjectKey(controller),
                      controller: controller,
                    ),
                  if (_isLoading)
                    const ColoredBox(
                      color: _loginFormBgColor,
                      child: Center(child: AppActivityIndicator()),
                    )
                  else if (_loadFailed)
                    ColoredBox(
                      color: _loginFormBgColor,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                AppIcons.resolve(
                                  context,
                                  Icons.cloud_off_outlined,
                                ),
                                size: 36,
                                color: Colors.black54,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                '登录页加载超时或异常中断',
                                style: TextStyle(
                                  color: Colors.black87,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: _reloadLoginPage,
                                child: const Text('重新加载'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  Future<void> _processCookieJson(String cookiesJson) async {
    if (!mounted || _saving || _importing) return;
    _saving = true;
    final accountNotifier = ref.read(accountListProvider.notifier);
    try {
      final result = parseLoginResult(cookiesJson);
      await Data().userRepository.saveLogin(
        result.uid,
        result.token,
        result.username,
      );
      accountNotifier.notifyAccountChanged();
      if (mounted) {
        AppToast.success("登录成功");
        Routes.pop(context);
      }
    } catch (_) {
      _saving = false;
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
    return showDialog<int>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        final isApple = dialogContext.isAppleStyle;
        return M3Dialog(
          title: title.isEmpty ? '请选择' : title,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: isApple
                ? ListView.separated(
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
                  )
                : RadioGroup<int>(
                    groupValue: selectedIndex,
                    onChanged: (index) =>
                        Navigator.of(dialogContext).pop(index),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: options.length,
                      itemBuilder: (_, index) => RadioListTile<int>(
                        title: Text(options[index]),
                        value: index,
                        activeColor: colorScheme.primary,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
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

  Future<void> _showImportCookiesDialog() async {
    if (_saving || _importing) return;
    _importing = true;
    final imported = await showDialog<bool>(
      context: context,
      builder: (_) =>
          ImportCookiesDialog(cookiesCallback: _saveImportedCookies),
    );
    _importing = false;
    if (imported == true && mounted) {
      AppToast.success("登录成功");
      Routes.pop(context);
    }
  }

  Future<void> _saveImportedCookies(String cookies) async {
    final accountNotifier = ref.read(accountListProvider.notifier);
    await Data().userRepository.saveLoginCookies(cookies);
    accountNotifier.notifyAccountChanged();
  }
}
