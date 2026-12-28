import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/page/login/login_page.dart';
import 'package:flutter_nga/ui/page/login/login_script.dart';
import 'package:flutter_nga/utils/constant.dart' show LOGIN_URL_PATH;

void main() {
  final url = Uri.https('forum.example').resolve(LOGIN_URL_PATH);

  test('登录地址沿用当前域名和不带值的 login 参数', () {
    expect(
      url.toString(),
      'https://forum.example/nuke.php?__lib=login&__act=account&login',
    );
    expect(isLoginOrigin('https://forum.example:443/help', url), isTrue);
    for (final other in [
      'http://forum.example',
      'https://forum.example:8443',
      'https://forum.example.invalid',
      'about:blank',
      '',
    ]) {
      expect(isLoginOrigin(other, url), isFalse);
    }
  });

  test('移动端默认密码且保留扫码入口，桌面端沿用网页默认扫码', () {
    final desktop = loginScript(url, desktop: true);
    final mobile = loginScript(url, desktop: false);
    for (final change in [
      'w.__client |= 1024',
      'w._qrLoginUI = showQr',
      'toPassword.click()',
      'w._loginUI()',
    ]) {
      expect(desktop, isNot(contains(change)));
      expect(mobile, contains(change));
    }
    for (final script in [desktop, mobile]) {
      expect(script, isNot(contains('~1024')));
      expect(script, contains('w.__client |= 16384'));
    }
  });

  test('数字和字符串 uid 使用统一的账号标识', () {
    for (final uid in ['42', '"42"']) {
      expect(parseLoginResult('{"uid":$uid,"token":"test","username":"测试"}'), (
        uid: '42',
        token: 'test',
        username: '测试',
      ));
    }
  });

  test('不保存无效或不完整的登录回调', () {
    for (final value in [
      'bad',
      'null',
      '{}',
      '{"uid":null,"token":"test","username":"test"}',
      '{"uid":1.5,"token":"test","username":"test"}',
      '{"uid":"0","token":"test","username":"test"}',
      '{"uid":42,"token":"","username":"test"}',
      '{"uid":42,"token":"test"}',
    ]) {
      expect(() => parseLoginResult(value), throwsFormatException);
    }
  });

  testWidgets('移动端登录失败态在矮屏下可滚动无溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 220));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: LoginPage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('登录页加载超时或异常中断'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
