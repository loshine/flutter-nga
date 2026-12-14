import 'package:flutter_test/flutter_test.dart';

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

  test('只有移动端覆盖 NGA 的扫码登录界面', () {
    final desktop = loginScript(url, desktop: true);
    final mobile = loginScript(url, desktop: false);
    for (final change in ['~1024', 'w._qrLoginUI =', 'toPassword.click()']) {
      expect(desktop, isNot(contains(change)));
      expect(mobile, contains(change));
    }
    for (final script in [desktop, mobile]) {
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
      '{"uid":42,"token":"","username":"test"}',
      '{"uid":42,"token":"test"}',
    ]) {
      expect(() => parseLoginResult(value), throwsFormatException);
    }
  });
}
