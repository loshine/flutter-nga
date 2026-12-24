import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/code_utils.dart';

void main() {
  test('铜币总数按金、银、铜拆分', () {
    expect(formatMoney(212453), '21金 24银 53铜');
    expect(formatMoney(100), '0金 1银 0铜');
    expect(formatMoney(0), '0金 0银 0铜');
    expect(formatMoney(-150), '-0金 1银 50铜');
  });
}
