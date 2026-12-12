import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_nga/utils/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Object?> haptics;

  setUp(() {
    haptics = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('reaction success uses a light impact', () async {
    await AppHaptics.reactionSucceeded();
    expect(haptics, ['HapticFeedbackType.lightImpact']);
  });

  test('selection changed uses a selection click', () async {
    await AppHaptics.selectionChanged();
    expect(haptics, ['HapticFeedbackType.selectionClick']);
  });
}
