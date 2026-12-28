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
  });
}
