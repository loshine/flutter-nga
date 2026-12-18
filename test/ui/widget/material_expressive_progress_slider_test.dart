import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/material_expressive_progress_slider.dart';

void main() {
  testWidgets(
    'tracks progress immediately without overflowing right bound during scrubbing',
    (tester) async {
      var progress = 0.1;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return MaterialExpressiveProgressSlider(
                      key: const Key('slider'),
                      progress: progress,
                      buffered: 0.9,
                      activeColor: Colors.amber,
                      inactiveColor: Colors.grey,
                      bufferedColor: Colors.white54,
                      thumbColor: Colors.amber,
                      onDragStart: (v) => setState(() => progress = v),
                      onDragUpdate: (v) => setState(() => progress = v),
                      onDragEnd: (v) => setState(() => progress = v),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      final sliderFinder = find.byKey(const Key('slider'));
      final sliderRect = tester.getRect(sliderFinder);

      // 快速从左侧拖到接近最右端，仅 pump 一帧（不等待 120ms 动画结束）验证无任何轨道超界
      final gesture = await tester.startGesture(
        Offset(sliderRect.left + 20, sliderRect.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(Offset(sliderRect.right - 20, sliderRect.center.dy));
      await tester.pump();

      final trackBoxes = find.descendant(
        of: sliderFinder,
        matching: find.byType(AnimatedContainer),
      );
      expect(trackBoxes, findsAtLeastNWidgets(3));
      for (final element in trackBoxes.evaluate()) {
        final box = element.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.left, greaterThanOrEqualTo(sliderRect.left - 0.01));
        expect(rect.right, lessThanOrEqualTo(sliderRect.right + 0.01));
      }

      // 再快速向左回拖，同样仅 pump 一帧验证左侧已播轨不会穿过刻度
      await gesture.moveTo(Offset(sliderRect.left + 40, sliderRect.center.dy));
      await tester.pump();
      for (final element in trackBoxes.evaluate()) {
        final box = element.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.left, greaterThanOrEqualTo(sliderRect.left - 0.01));
        expect(rect.right, lessThanOrEqualTo(sliderRect.right + 0.01));
      }

      await gesture.up();
      await tester.pumpAndSettle();
    },
  );
}
