import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/apple_capsule_progress_slider.dart';

void main() {
  testWidgets(
    'supports tap seek, buffered segment, and smooth thickening during horizontal drag',
    (tester) async {
      var progress = 0.2;
      double? tappedRatio;
      double? dragEndRatio;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return AppleCapsuleProgressSlider(
                      key: const Key('apple_slider'),
                      progress: progress,
                      buffered: 0.75,
                      activeColor: Colors.white.withValues(alpha: 0.8),
                      draggingActiveColor: Colors.white,
                      trackColor: Colors.white.withValues(alpha: 0.2),
                      bufferedColor: Colors.white.withValues(alpha: 0.4),
                      onTapSeek: (ratio) {
                        tappedRatio = ratio;
                        setState(() => progress = ratio);
                      },
                      onDragStart: (ratio) => setState(() => progress = ratio),
                      onDragUpdate: (ratio) => setState(() => progress = ratio),
                      onDragEnd: (ratio) {
                        dragEndRatio = ratio;
                        setState(() => progress = ratio);
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      final sliderFinder = find.byKey(const Key('apple_slider'));
      final sliderRect = tester.getRect(sliderFinder);

      // 常规高度为 5px，且同时包含缓冲与已播两个 FractionallySizedBox
      final capsuleFinder = find.descendant(
        of: sliderFinder,
        matching: find.byType(ClipRRect),
      );
      expect(tester.getSize(capsuleFinder).height, 5.0);
      expect(
        find.descendant(
          of: sliderFinder,
          matching: find.byType(FractionallySizedBox),
        ),
        findsNWidgets(2),
      );

      // 点击中点跳转
      await tester.tapAt(sliderRect.center);
      await tester.pump();
      expect(tappedRatio, closeTo(0.5, 0.02));

      // 水平拖拽时胶囊平滑增粗至 8px，松手恢复 5px
      final gesture = await tester.startGesture(
        Offset(sliderRect.left + 40, sliderRect.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(Offset(sliderRect.left + 180, sliderRect.center.dy));
      await tester.pumpAndSettle();
      expect(tester.getSize(capsuleFinder).height, 8.0);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(dragEndRatio, closeTo(0.75, 0.03));
      expect(tester.getSize(capsuleFinder).height, 5.0);
    },
  );
}
