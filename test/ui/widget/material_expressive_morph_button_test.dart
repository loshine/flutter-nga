import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/material_expressive_morph_button.dart';

void main() {
  testWidgets(
    'clips InkWell ripple dynamically with animated ClipRRect across morph transitions',
    (tester) async {
      var playing = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  return MaterialExpressiveMorphButton(
                    key: const Key('morph_button'),
                    surfaceKey: const Key('morph_surface'),
                    size: 56,
                    borderRadius: playing ? 16 : 28,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primaryContainer,
                    foregroundColor: Theme.of(context)
                        .colorScheme
                        .onPrimaryContainer,
                    onTap: () => setState(() => playing = !playing),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      final surfaceFinder = find.byKey(const Key('morph_surface'));
      final inkWellFinder = find.descendant(
        of: surfaceFinder,
        matching: find.byType(InkWell),
      );
      final materialFinder = find.descendant(
        of: surfaceFinder,
        matching: find.byType(Material),
      );

      // InkWell 与透明 Material 均位于动态 ClipRRect 和背景层内部，且不冻结静态 borderRadius
      expect(inkWellFinder, findsOneWidget);
      expect(materialFinder, findsOneWidget);
      final inkWell = tester.widget<InkWell>(inkWellFinder);
      expect(inkWell.borderRadius, isNull);
      expect(inkWell.customBorder, isNull);

      double readRadius() {
        final br =
            tester.widget<ClipRRect>(surfaceFinder).borderRadius
                as BorderRadius;
        return br.topLeft.x;
      }

      expect(readRadius(), 28.0);

      // 点击触发 圆形(28) -> 圆角方形(16) 变形：初期帧平滑插值，弹簧结算后精确对齐 16
      await tester.tap(find.byKey(const Key('morph_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(readRadius(), greaterThan(16.0));
      expect(readRadius(), lessThan(28.0));

      await tester.pump(const Duration(milliseconds: 450));
      expect(readRadius(), 16.0);

      // 再次点击触发 圆角方形(16) -> 圆形(28) 变形：初期帧平滑过渡，弹簧结算后精确回到 28
      await tester.tap(find.byKey(const Key('morph_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(readRadius(), greaterThan(16.0));
      expect(readRadius(), lessThan(28.0));

      await tester.pump(const Duration(milliseconds: 450));
      expect(readRadius(), 28.0);
    },
  );

  testWidgets(
    'MaterialExpressiveMorphButton snaps immediately under reduced motion',
    (tester) async {
      final radiusNotifier = ValueNotifier<double>(28);
      addTearDown(radiusNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Center(
                child: ValueListenableBuilder<double>(
                  valueListenable: radiusNotifier,
                  builder: (_, radius, _) {
                    return MaterialExpressiveMorphButton(
                      surfaceKey: const Key('reduced_motion_morph_surface'),
                      size: 56,
                      borderRadius: radius,
                      backgroundColor: Colors.brown,
                      foregroundColor: Colors.white,
                      child: const Icon(Icons.play_arrow_rounded),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      radiusNotifier.value = 16;
      await tester.pump();

      final surface = tester.widget<ClipRRect>(
        find.byKey(const Key('reduced_motion_morph_surface')),
      );
      expect(surface.borderRadius, BorderRadius.circular(16));
    },
  );
}
