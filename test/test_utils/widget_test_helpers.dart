import 'package:flutter_test/flutter_test.dart';

/// 步进推进若干帧，用于存在持续动画（如 EasyRefresh）而无法使用 `pumpAndSettle` 的页面测试。
Future<void> settleFrames(
  WidgetTester tester, {
  int frames = 15,
  Duration step = const Duration(milliseconds: 100),
}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(step);
  }
}
