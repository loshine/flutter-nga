import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

/// 固定返回初始状态的 [InterfaceSettingsNotifier] 测试替身，避免依赖本地偏好存储。
class FixedInterfaceSettingsNotifier extends InterfaceSettingsNotifier {
  FixedInterfaceSettingsNotifier(this._initial);

  final InterfaceSettingsState _initial;

  @override
  InterfaceSettingsState build() => _initial;
}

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

/// 将多段 5 字节 `(type, value)` 编码为 NGA `topic_misc` Base64 字符串。
String encodeTopicMiscRecords(
  List<({int type, int value})> records, {
  bool pad = true,
}) {
  final bytes = BytesBuilder();
  for (final record in records) {
    bytes.addByte(record.type & 0xFF);
    bytes.addByte((record.value >> 24) & 0xFF);
    bytes.addByte((record.value >> 16) & 0xFF);
    bytes.addByte((record.value >> 8) & 0xFF);
    bytes.addByte(record.value & 0xFF);
  }
  final encoded = base64.encode(bytes.toBytes());
  return pad ? encoded : encoded.replaceAll('=', '');
}

/// 多段 `topic_misc` 测试夹具：先 `type=2` (stid=100)，后 `type=1` (橙金色 + 加粗)。
final multiSegmentGoldMisc = encodeTopicMiscRecords([
  (type: 2, value: 100),
  (type: 1, value: TopicSubjectColor.orange.mask | TopicMiscStyle.boldMask),
]);

/// 从 `Text.rich` 渲染的 [RichText] 中提取包含 [titleText] 的首段标题样式。
TextStyle? findRichTitleStyle(WidgetTester tester, String titleText) {
  final rich = tester.widget<RichText>(
    find.textContaining(titleText, findRichText: true).first,
  );
  // Text.rich 外层是 DefaultTextStyle 的根 span，标题 span 在 children 里
  final root = rich.text as TextSpan;
  return root.children?.first.style ?? root.style;
}

/// 清理测试中残留的 toastification 动画与定时器，避免 postTest 断言 pending timers。
Future<void> cleanUpToasts(WidgetTester tester) async {
  toastification.dismissAll(delayForAnimation: false);
  await tester.pump(const Duration(milliseconds: 700));
  toastification.managers.clear();
  await tester.pumpWidget(const SizedBox.shrink());
}
