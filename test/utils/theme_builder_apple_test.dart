import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  test('Apple 风格覆写按钮圆角为 8/10pt 且不泄漏 M3E 变体，Material 端启用 M3 Expressive', () {
    final base = ThemeBuilder.buildTheme(
      ColorScheme.fromSeed(seedColor: Colors.amber),
    );

    final macApple = ThemeBuilder.applyDesignStyle(
      base,
      isAppleStyle: true,
      isMacDesktop: true,
    );
    final iosApple = ThemeBuilder.applyDesignStyle(
      base,
      isAppleStyle: true,
      isMacDesktop: false,
    );
    final material = ThemeBuilder.applyDesignStyle(base, isAppleStyle: false);

    BorderRadius? radiusOf(ButtonStyle? style) {
      final shape = style?.shape?.resolve(const {});
      return shape is RoundedRectangleBorder
          ? shape.borderRadius as BorderRadius?
          : null;
    }

    expect(
      radiusOf(macApple.filledButtonTheme.style),
      BorderRadius.circular(8),
    );
    expect(
      radiusOf(macApple.outlinedButtonTheme.style),
      BorderRadius.circular(8),
    );
    expect(radiusOf(macApple.textButtonTheme.style), BorderRadius.circular(8));

    expect(
      radiusOf(iosApple.filledButtonTheme.style),
      BorderRadius.circular(10),
    );

    // Apple 端不泄漏任何 Material 3 Expressive 变体或 2025 Emphasized 字体体系
    for (final appleTheme in [macApple, iosApple]) {
      expect(appleTheme.filledButtonTheme.variant, isNull);
      expect(appleTheme.outlinedButtonTheme.variant, isNull);
      expect(appleTheme.textButtonTheme.variant, isNull);
      expect(appleTheme.elevatedButtonTheme.variant, isNull);
      expect(appleTheme.iconButtonTheme.variant, isNull);
      expect(appleTheme.floatingActionButtonTheme.variant, isNull);
      expect(appleTheme.textTheme.titleMediumEmphasized, isNull);
      expect(appleTheme.appBarTheme.titleTextStyle, isNull);
      expect(appleTheme.navigationBarTheme.height, 80);
      expect(appleTheme.bottomAppBarTheme.height, kToolbarHeight);
    }

    // Material 端启用原生 M3 Expressive 按钮变体，且不硬编码圆角覆盖默认按压形变
    expect(
      material.filledButtonTheme.variant,
      StyleVariant.material3Expressive,
    );
    expect(material.filledButtonTheme.style, isNull);
    expect(
      material.outlinedButtonTheme.variant,
      StyleVariant.material3Expressive,
    );
    expect(material.textButtonTheme.variant, StyleVariant.material3Expressive);
    expect(
      material.elevatedButtonTheme.variant,
      StyleVariant.material3Expressive,
    );
    expect(material.iconButtonTheme.variant, StyleVariant.material3Expressive);
    expect(
      material.floatingActionButtonTheme.variant,
      StyleVariant.material3Expressive,
    );

    // P1-4: Apple 输入框采用 8/10pt 圆角与 0.5pt 细边框 + 1.5pt 主色聚焦环，Material 保持 4dp Outlined
    final macInputBorder =
        macApple.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    final macFocusedBorder =
        macApple.inputDecorationTheme.focusedBorder! as OutlineInputBorder;
    final iosInputBorder =
        iosApple.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    final materialInputBorder =
        material.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    expect(macInputBorder.borderRadius, BorderRadius.circular(8));
    expect(macInputBorder.borderSide.width, 0.5);
    expect(macFocusedBorder.borderSide.width, 1.5);
    expect(iosInputBorder.borderRadius, BorderRadius.circular(10));
    expect(iosInputBorder.borderSide.width, 0.5);
    expect(material.inputDecorationTheme.filled, isFalse);
    expect(materialInputBorder.borderRadius, BorderRadius.circular(4));

    // P1-4: Apple 按平台分级的 textTheme（iOS 17/15/13 pt、macOS 13/12/11 pt）且可与 Material 平滑 lerp
    expect(iosApple.textTheme.bodyLarge?.fontSize, 17);
    expect(iosApple.textTheme.bodyMedium?.fontSize, 15);
    expect(iosApple.textTheme.bodySmall?.fontSize, 13);
    expect(macApple.textTheme.bodyLarge?.fontSize, 13);
    expect(macApple.textTheme.bodyMedium?.fontSize, 12);
    expect(macApple.textTheme.bodySmall?.fontSize, 11);
    expect(() => ThemeData.lerp(material, iosApple, 0.5), returnsNormally);
    expect(() => ThemeData.lerp(material, macApple, 0.5), returnsNormally);
  });
}
