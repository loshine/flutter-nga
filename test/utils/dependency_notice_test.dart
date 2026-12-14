import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('enough_convert 许可声明提供锁定版本源码并保留原作者声明', () async {
    final version = File('pubspec.lock')
        .readAsLinesSync()
        .skipWhile((line) => line != '  enough_convert:')
        .skip(1)
        .takeWhile((line) => line.startsWith('    '))
        .singleWhere((line) => line.startsWith('    version:'))
        .split('"')[1];
    final notice = await rootBundle.loadString('licenses/enough_convert.txt');
    expect(
      notice,
      contains('https://pub.dev/api/archives/enough_convert-$version.tar.gz'),
    );
    expect(notice, contains('Copyright 2019, LI Xiang.'));
  });
}
