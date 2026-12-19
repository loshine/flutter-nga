import 'dart:async';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/utils/dimen.dart';

import 'login_script.dart';

class ExternalLogin extends StatefulWidget {
  const ExternalLogin({super.key, required this.url, required this.onLogin});

  final Uri url;
  final ValueChanged<String> onLogin;

  @override
  State<ExternalLogin> createState() => _ExternalLoginState();
}

class _ExternalLoginState extends State<ExternalLogin> {
  Webview? _window;
  bool _opening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    unawaited(_window?.close());
    super.dispose();
  }

  Future<void> _open() async {
    if (_opening || _window != null) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      if (!await WebviewWindow.isWebviewAvailable()) {
        _error = '请安装 WebView2 Runtime 后重试';
        return;
      }
      final windows = Platform.isWindows
          ? WindowsWebviewOptions(
              userDataFolder: path.join(
                (await getApplicationSupportDirectory()).path,
                'WebView2',
              ),
            )
          : const WindowsWebviewOptions();
      if (!mounted) return;
      final window = await WebviewWindow.create(
        configuration: CreateConfiguration(
          title: 'NGA 登录',
          windowWidth: 520,
          windowHeight: 720,
          windows: windows,
        ),
      );
      if (!mounted) {
        await window.close();
        return;
      }
      _window = window;
      bool active() => mounted && _window == window;
      window.onLoadError.listen((_) {
        if (active()) setState(() => _error = '登录页加载失败，请在登录窗口刷新或关闭后重试');
      });
      window.onClose.then((_) {
        if (active()) {
          setState(() {
            _window = null;
            _error = null;
          });
        }
      });
      window.addJavaScriptHandler('login', (data, origin) {
        if (active() && origin == widget.url.origin && data is String) {
          widget.onLogin(data);
        }
      });
      await window.addScriptToExecuteOnDocumentCreated(
        loginScript(widget.url, desktop: true),
      );
      if (active()) await window.launch(widget.url.toString());
    } catch (_) {
      _error = '无法打开登录窗口，请重试或导入 Cookies';
      await _window?.close();
      _window = null;
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.isAppleStyle) {
      return Center(
        child: _opening
            ? const CircularProgressIndicator()
            : _window != null
            ? Text(_error ?? '请在独立窗口中完成登录')
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_error != null) Text(_error!),
                  FilledButton(onPressed: _open, child: const Text('打开登录窗口')),
                ],
              ),
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Dimen.spacingXL),
        child: _opening
            ? const AppActivityIndicator()
            : _window != null
            ? Text(
                _error ?? '请在独立窗口中完成登录',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_error != null) ...[
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Dimen.spacingL),
                  ],
                  FilledButton(onPressed: _open, child: const Text('打开登录窗口')),
                ],
              ),
      ),
    );
  }
}
