import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';

void main() {
  group('Motion M3 Expressive springs and reduced motion', () {
    test('maps official Springs constants with spatial vs effects physics', () {
      expect(Motion.expressiveFastSpatial, Springs.expressiveFastSpatial);
      expect(Motion.expressiveDefaultSpatial, Springs.expressiveDefaultSpatial);
      expect(Motion.expressiveFastEffects, Springs.expressiveFastEffects);
      expect(Motion.standardDefaultSpatial, Springs.standardDefaultSpatial);
      expect(Motion.emphasized, Curves.easeInOutCubicEmphasized);
      expect(Motion.emphasized, isNot(Motion.standard));

      // Effects 弹簧为临界阻尼（ratio == 1.0），确保无过冲
      final effectsRatio =
          Motion.expressiveFastEffects.damping /
          (2.0 *
              Motion.expressiveFastEffects.mass *
              math.sqrt(Motion.expressiveFastEffects.stiffness));
      expect(effectsRatio, closeTo(1.0, 0.001));

      // Expressive fast spatial 弹簧为欠阻尼（ratio == 0.6），具备弹性回弹
      final spatialRatio =
          Motion.expressiveFastSpatial.damping /
          (2.0 *
              Motion.expressiveFastSpatial.mass *
              math.sqrt(Motion.expressiveFastSpatial.stiffness));
      expect(spatialRatio, closeTo(0.6, 0.001));
    });

    testWidgets('resolveDuration respects MediaQuery disableAnimations', (
      tester,
    ) async {
      late Duration resolvedNormal;
      late Duration resolvedDisabled;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              resolvedNormal = Motion.resolveDuration(
                context,
                Motion.durationMedium1,
              );
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: Builder(
                  builder: (disabledContext) {
                    resolvedDisabled = Motion.resolveDuration(
                      disabledContext,
                      Motion.durationMedium1,
                    );
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(resolvedNormal, Motion.durationMedium1);
      expect(resolvedDisabled, Duration.zero);
    });

    test('Dimen exposes complete 10-step M3 Expressive corner scale', () {
      expect(Dimen.radiusNone, 0);
      expect(Dimen.radiusXS, 4);
      expect(Dimen.radiusS, 8);
      expect(Dimen.radiusM, 12);
      expect(Dimen.radiusL, 16);
      expect(Dimen.radiusLargeIncreased, 20);
      expect(Dimen.radiusXL, 28);
      expect(Dimen.radiusXLIncreased, 32);
      expect(Dimen.radiusXXL, 48);
      expect(Dimen.shapeFull, const StadiumBorder());
    });
  });
}
