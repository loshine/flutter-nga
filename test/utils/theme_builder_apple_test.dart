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

  test('Apple 风格使用原生 HIG 高饱和系统强调色，动态色保留原色，M3E 保留莫兰迪柔和色阶', () {
    // 1. Apple 风格：预设映射到官方 Apple HIG 明暗 / 高对比系统色
    final blueLight = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.blue),
      isAppleStyle: true,
      seedColor: Colors.blue,
    );
    final blueDark = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildDarkTheme(Colors.blue),
      isAppleStyle: true,
      seedColor: Colors.blue,
    );
    final blueHcLight = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildHighContrastLightTheme(Colors.blue),
      isAppleStyle: true,
      isHighContrast: true,
      seedColor: Colors.blue,
    );
    expect(blueLight.colorScheme.primary, const Color(0xFF0088FF));
    expect(blueLight.colorScheme.onPrimary, Colors.white);
    expect(blueDark.colorScheme.primary, const Color(0xFF0091FF));
    expect(blueDark.colorScheme.onPrimary, Colors.white);
    expect(blueHcLight.colorScheme.primary, const Color(0xFF1E6EF4));

    // Apple 动态色（如 macOS 系统强调色）直接保留原色，不被 tonalSpot 压灰
    const macCustomAccent = Color(0xFF007AFF);
    final dynamicApple = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(macCustomAccent, isDynamic: true),
      isAppleStyle: true,
      seedColor: macCustomAccent,
    );
    expect(dynamicApple.colorScheme.primary, macCustomAccent);

    // 金黄暗色（#FFD600）与石墨灰（#8E8E93）自动匹配前景色对比度
    final amberDark = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildDarkTheme(Colors.amber),
      isAppleStyle: true,
      seedColor: Colors.amber,
    );
    expect(amberDark.colorScheme.primary, const Color(0xFFFFD600));
    expect(amberDark.colorScheme.onPrimary, Colors.black);
    final graphiteLight = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.blueGrey),
      isAppleStyle: true,
      seedColor: Colors.blueGrey,
    );
    expect(graphiteLight.colorScheme.primary, const Color(0xFF8E8E93));
    expect(graphiteLight.colorScheme.onPrimary, Colors.white);

    // 粉色采用 macOS 真粉色系，在 Apple 与 M3E 莫兰迪色阶下均与红色明显区分
    final pinkLight = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.pink),
      isAppleStyle: true,
      seedColor: Colors.pink,
    );
    expect(pinkLight.colorScheme.primary, const Color(0xFFF74F9E));
    final m3Pink = ThemeBuilder.buildLightTheme(Colors.pink).colorScheme;
    final m3Red = ThemeBuilder.buildLightTheme(Colors.red).colorScheme;
    expect(
      m3Pink.primary,
      ColorScheme.fromSeed(seedColor: const Color(0xFFF74F9E)).primary,
    );
    expect(m3Pink.primary, isNot(m3Red.primary));

    // 2. M3E 保留原生 tonalSpot 莫兰迪色阶；石墨灰使用 neutral 变体保持中性灰质感
    final m3Brown = ThemeBuilder.buildLightTheme(Colors.brown).colorScheme;
    final m3Blue = ThemeBuilder.buildLightTheme(Colors.blue).colorScheme;
    final m3Graphite = ThemeBuilder.buildLightTheme(Colors.blueGrey)
        .colorScheme;
    expect(m3Red.primary, ColorScheme.fromSeed(seedColor: Colors.red).primary);
    expect(
      m3Blue.primary,
      ColorScheme.fromSeed(seedColor: Colors.blue).primary,
    );
    expect(
      m3Graphite.primary,
      ColorScheme.fromSeed(
        seedColor: Colors.blueGrey,
        dynamicSchemeVariant: DynamicSchemeVariant.neutral,
      ).primary,
    );
    // 经典棕色仍保留暖金辅色容器
    expect(m3Brown.secondaryContainer, const Color(0xFFFFDDB5));
  });
}
