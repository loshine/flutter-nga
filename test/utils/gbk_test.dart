import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/code_utils.dart';

void main() {
  test('中文表单按固定 GBK 字节编码，区分空格与加号', () {
    const encoded = 'NGA+%D6%D0%CE%C4%2B%26%25';
    expect(urlEncode('NGA 中文+&%'), encoded);
    expect(urlDecode(encoded), 'NGA 中文+&%');
  });

  test('发帖字节数包含 GBK 双字节汉字和 Emoji 数字实体', () {
    const input = '中文😀';
    expect(encodeForGbkSubmit(input), '中文&#128512;');
    expect(gbkSubmitByteLength(input), 13);
  });
}
