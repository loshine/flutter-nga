import 'dart:convert';

String loginScript(Uri url, {required bool desktop, String prefix = ""}) =>
    '''
(function () {
  if (window !== window.top || location.origin !== ${jsonEncode(url.origin)} ||
      location.pathname !== ${jsonEncode(url.path)}) return;
  var prefix = ${jsonEncode(prefix)};
  function setup() {
    ${desktop ? _desktopLoginPageStyleScript : _mobileLoginPageStyleScript}
    ${_loginPagePatchScript(desktop)}
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', setup, {once: true});
  } else {
    setup();
  }
})();
''';

/// 移动端登录页样式：NGA 登录页（`nuke.php?__lib=login`）外层页面把 `body` 与登录 iframe `#iff`
/// 限宽 350px 并居中、背景为灰色；在移动端覆盖为 100% 宽并改用表单背景色，让表单撑满屏幕。
/// 移动端在页面加载完成后注入，由 Flutter 加载遮罩覆盖初次排版。
const _mobileLoginPageStyleScript = r'''
(function () {
  if (!/[?&]__lib=login(&|$)/.test(location.search)) return;
  var style = document.createElement('style');
  style.textContent =
    'body, #iff { width: 100% !important; }' +
    'body { background: rgb(255, 246, 223) !important; }';
  (document.head || document.documentElement).appendChild(style);
})();
''';

/// 桌面端登录页样式：保持 NGA 网页原生的居中表单尺寸（不拉满全屏），
/// 外层底色统一为登录表单本身的米黄色 `rgb(255, 246, 223)` 使整页自然融合。
const _desktopLoginPageStyleScript = r'''
(function () {
  if (!/[?&]__lib=login(&|$)/.test(location.search)) return;
  var style = document.createElement('style');
  style.textContent =
    'html, body { background: rgb(255, 246, 223) !important; margin: 0 !important; padding: 32px 0 !important; width: 100% !important; min-height: 100vh !important; box-sizing: border-box !important; display: flex !important; justify-content: center !important; align-items: flex-start !important; }' +
    '#iff { background: rgb(255, 246, 223) !important; border: none !important; }';
  (document.head || document.documentElement).appendChild(style);
})();
''';

/// 调整 NGA 登录页的交互，在主框架加载后注入：
///
/// - 禁止缩放。
/// - 桌面端默认扫码，移动端默认密码，两端都可切换登录方式。
/// - 两端均禁用第三方登录，iframe 内跳转后重新处理。
/// - 隐藏与 AppBar 重复的「登录」标题；`<select>` 在移动端使用 App 的选择对话框。
String _loginPagePatchScript(bool desktop) =>
    r'''
(function () {
  if (!/[?&]__lib=login(&|$)/.test(location.search)) return;
  var iframe = document.getElementById('iff');
  if (!iframe || window.__fngaLoginPatch) return;
  window.__fngaLoginPatch = true;

  var viewport = document.querySelector('meta[name="viewport"]');
  if (!viewport) {
    viewport = document.createElement('meta');
    viewport.name = 'viewport';
    document.head.appendChild(viewport);
  }
  viewport.setAttribute('content',
    'width=device-width, initial-scale=1.0, maximum-scale=1.0, minimum-scale=1.0, user-scalable=no');

  // NGA 在外页或同源登录 iframe 通过 console.log 通知登录成功。
  function listenForLogin(w) {
    var log = w.console.log;
    w.console.log = function () {
      var message = Array.prototype.join.call(arguments, ' ');
      if (message.indexOf('loginSuccess :') !== 0) return log.apply(this, arguments);
      var result = message.slice('loginSuccess :'.length).trim();
      if (window.desktopWebview) window.desktopWebview.postMessage('login', result);
      else window.NgaLogin.postMessage(prefix + result);
    };
  }
  listenForLogin(window);

  function patchFrame() {
    var w = iframe.contentWindow;
    var d = iframe.contentDocument;
    if (!d || d.readyState === 'loading' || w.location.href === 'about:blank') return false;
    if (!w.__fngaPatched && typeof w._loginUI === 'function' && typeof w.__client === 'number') {
      w.__fngaPatched = true;
      listenForLogin(w);
      if (window.NgaSelect) enhanceSelects(d);
      var main = d.getElementById('main');
      if (main) {
        hideLoginTitle(main);
        enhanceAutoFill(main);
        new w.MutationObserver(function () {
          hideLoginTitle(main);
          enhanceAutoFill(main);
        }).observe(main, { childList: true, subtree: true });
      }
      w.__client |= 16384;
''' +
    (desktop ? '' : _mobilePasswordLoginScript) +
    r'''
    }
    return true;
  }

  // AppBar 已有「登录」标题，隐藏密码登录界面顶部的同名标题及其后的换行
  function hideLoginTitle(main) {
    var title = Array.prototype.find.call(
      main.querySelectorAll(':scope > div > span'),
      function (s) { return s.textContent.trim() === '登录'; }
    );
    if (!title) return;
    title.style.display = 'none';
    for (var n = title.nextElementSibling; n && n.tagName === 'BR'; n = n.nextElementSibling) {
      n.style.display = 'none';
    }
  }

  // 为密码登录输入框补充标准 autocomplete 属性，便于系统「编辑 → 自动填充」与密码管理器识别
  function enhanceAutoFill(root) {
    var pwd = root.querySelector('input[type="password"]');
    if (!pwd) return;
    if (!pwd.getAttribute('autocomplete')) {
      pwd.setAttribute('autocomplete', 'current-password');
    }
    var inputs = root.querySelectorAll('input');
    for (var i = 0; i < inputs.length; i++) {
      var input = inputs[i];
      if (input === pwd) break;
      if (input.type === 'text' || input.type === 'email' || input.type === 'tel') {
        if (!input.getAttribute('autocomplete')) {
          input.setAttribute('autocomplete', 'username');
        }
        break;
      }
    }
  }

  // 用 App 的选择对话框代替 <select> 的系统下拉框，选中后写回并触发 change
  function enhanceSelects(d) {
    var pending;
    window.__fngaSelect = function (index) {
      var select = pending;
      pending = null;
      if (!select || index == null || index < 0 || index === select.selectedIndex) return;
      select.selectedIndex = index;
      select.dispatchEvent(new Event('change', { bubbles: true }));
    };
    d.addEventListener('mousedown', function (e) {
      if (e.target.tagName === 'SELECT') e.preventDefault();
    }, true);
    d.addEventListener('click', function (e) {
      var select = e.target;
      if (select.tagName !== 'SELECT' || select.disabled) return;
      e.preventDefault();
      if (pending) return;
      pending = select;
      var options = Array.prototype.map.call(select.options, function (o) { return o.text; });
      var title = select.getAttribute('aria-label') || select.title || (select.id === 'type' ? '账号类型' : '');
      window.NgaSelect.postMessage(prefix + JSON.stringify([title, options, select.selectedIndex]));
    }, true);
  }

  var tries = 0;
  (function poll() {
    if (!patchFrame() && ++tries < 100) setTimeout(poll, 50);
  })();
  iframe.addEventListener('load', patchFrame);
})();
''';

/// 移动端首次进入密码页。已显示二维码时让网页自行清理轮询。
const _mobilePasswordLoginScript = r'''
      w.__client |= 1024;
      if (/^\?login(&|$)/.test(w.location.search)) {
        var toPassword = Array.prototype.find.call(
          d.querySelectorAll('#main a'),
          function (a) { return a.textContent.trim() === '使用密码登录'; }
        );
        if (toPassword) {
          toPassword.click();
        } else {
          // 部分 UA 会触发网页默认扫码。忽略尚未完成的首次异步渲染，
          // 在用户点击扫码按钮、网页执行 onclick 之前恢复原函数。
          if (!d.querySelector('#main input[type="password"]') && typeof w._qrLoginUI === 'function') {
            var showQr = w._qrLoginUI;
            w._qrLoginUI = function () {};
            d.addEventListener('click', function restoreQr(event) {
              var link = event.target.closest('#main a');
              if (!link || link.textContent.trim() !== '扫码登录') return;
              w._qrLoginUI = showQr;
              d.removeEventListener('click', restoreQr, true);
            }, true);
          }
          w._loginUI();
        }
      }
''';

bool isLoginOrigin(String value, Uri login) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == login.host &&
      uri.port == login.port;
}

({String uid, String token, String username}) parseLoginResult(String message) {
  final data = jsonDecode(message);
  if (data case {
    'uid': final uid,
    'token': final String token,
    'username': final String username,
  }) {
    if ((uid is int || uid is String) &&
        (int.tryParse('$uid') ?? 0) > 0 &&
        token.isNotEmpty &&
        username.isNotEmpty) {
      return (uid: '$uid', token: token, username: username);
    }
  }
  throw const FormatException('登录信息无效');
}
