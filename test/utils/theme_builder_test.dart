import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/palette.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets('brown theme uses the refined amber secondary container roles', (
    tester,
  ) async {
    final base = ColorScheme.fromSeed(seedColor: Colors.brown);
    final theme = ThemeBuilder.buildLightTheme(Colors.brown);
    late Color background;
    late Color foreground;

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            background = Palette.getColorThumbBackground(context);
            foreground = Palette.getColorThumbForeground(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(background, theme.colorScheme.secondaryContainer);
    expect(foreground, theme.colorScheme.onSecondaryContainer);
    expect(background, isNot(base.secondaryContainer));
  });

  test('non-brown and dynamic themes preserve native M3 secondary palette', () {
    final blueBase = ColorScheme.fromSeed(seedColor: Colors.blue);
    final blueTheme = ThemeBuilder.buildLightTheme(Colors.blue);
    expect(
      blueTheme.colorScheme.secondaryContainer,
      blueBase.secondaryContainer,
    );

    final dynamicBrownBase = ColorScheme.fromSeed(seedColor: Colors.brown);
    final dynamicBrownTheme = ThemeBuilder.buildLightTheme(
      Colors.brown,
      isDynamic: true,
    );
    expect(
      dynamicBrownTheme.colorScheme.secondaryContainer,
      dynamicBrownBase.secondaryContainer,
    );
  });

  test('refined secondary containers keep accessible contrast', () {
    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.light
          ? ThemeBuilder.buildLightTheme(Colors.brown)
          : ThemeBuilder.buildDarkTheme(Colors.brown);
      final scheme = theme.colorScheme;
      final contrast = _contrastRatio(
        scheme.secondaryContainer,
        scheme.onSecondaryContainer,
      );

      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  test('high contrast themes increase foreground contrast', () {
    final normalLight = ThemeBuilder.buildLightTheme(Colors.blue).colorScheme;
    final highLight = ThemeBuilder.buildHighContrastLightTheme(Colors.blue)
        .colorScheme;
    final normalDark = ThemeBuilder.buildDarkTheme(Colors.blue).colorScheme;
    final highDark = ThemeBuilder.buildHighContrastDarkTheme(Colors.blue)
        .colorScheme;

    expect(
      _contrastRatio(highLight.primary, highLight.onPrimary),
      greaterThanOrEqualTo(
        _contrastRatio(normalLight.primary, normalLight.onPrimary),
      ),
    );
    expect(
      _contrastRatio(highDark.primary, highDark.onPrimary),
      greaterThanOrEqualTo(
        _contrastRatio(normalDark.primary, normalDark.onPrimary),
      ),
    );
  });

  test(
    'configures M3 slider, progress indicator, switch, and snackbar themes',
    () {
      final theme = ThemeBuilder.buildLightTheme(Colors.brown);

      expect(theme.sliderTheme.trackShape, isA<GappedSliderTrackShape>());
      expect(theme.sliderTheme.thumbShape, isA<HandleThumbShape>());
      expect(theme.sliderTheme.thumbSize?.resolve(const {}), const Size(4, 44));
      expect(
        theme.sliderTheme.thumbSize?.resolve(const {WidgetState.pressed}),
        const Size(2, 44),
      );
      expect(
        theme.sliderTheme.thumbSize?.resolve(const {WidgetState.focused}),
        const Size(2, 44),
      );
      expect(
        theme.sliderTheme.tickMarkShape,
        const RoundSliderTickMarkShape(tickMarkRadius: 2.0),
      );
      expect(theme.sliderTheme.showValueIndicator, ShowValueIndicator.onDrag);
      expect(
        theme.pageTransitionsTheme.builders[TargetPlatform.windows],
        isA<FadeForwardsPageTransitionsBuilder>(),
      );
      expect(
        theme.pageTransitionsTheme.builders[TargetPlatform.linux],
        isA<FadeForwardsPageTransitionsBuilder>(),
      );

      expect(theme.progressIndicatorTheme.strokeCap, StrokeCap.round);
      expect(theme.progressIndicatorTheme.trackGap, 4);

      final selectedIcon = theme.switchTheme.thumbIcon?.resolve({
        WidgetState.selected,
      });
      final unselectedIcon = theme.switchTheme.thumbIcon?.resolve({});
      expect(selectedIcon?.icon, Icons.check);
      expect(unselectedIcon?.icon, Icons.close);

      expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
      expect(
        theme.snackBarTheme.backgroundColor,
        theme.colorScheme.inverseSurface,
      );
    },
  );

  test('Apple high contrast theme preserves high contrast surfaces and solid borders', () {
    for (final isDark in [false, true]) {
      final baseHighContrast = isDark
          ? ThemeBuilder.buildHighContrastDarkTheme(Colors.blue)
          : ThemeBuilder.buildHighContrastLightTheme(Colors.blue);
      final appleHighContrast = ThemeBuilder.applyDesignStyle(
        baseHighContrast,
        isAppleStyle: true,
        isMacDesktop: true,
        isHighContrast: true,
      );

      expect(
        appleHighContrast.colorScheme.surface,
        baseHighContrast.colorScheme.surface,
      );
      expect(
        appleHighContrast.colorScheme.surfaceContainerLow,
        baseHighContrast.colorScheme.surfaceContainerLow,
      );
      expect(
        appleHighContrast.colorScheme.outlineVariant,
        baseHighContrast.colorScheme.outline,
      );
      expect(appleHighContrast.dividerTheme.thickness, 1.0);
      expect(
        appleHighContrast.colorScheme.outlineVariant.a,
        closeTo(1.0, 0.001),
      );
    }
  });

  test('Material design style enables M3 Expressive typography, buttons, navigation, and loading indicator', () {
    for (final isDark in [false, true]) {
      final base = isDark
          ? ThemeBuilder.buildDarkTheme(Colors.brown)
          : ThemeBuilder.buildLightTheme(Colors.brown);
      final material = ThemeBuilder.applyDesignStyle(base, isAppleStyle: false);

      expect(material.textTheme.titleMediumEmphasized, isNotNull);
      expect(material.textTheme.bodyLargeEmphasized, isNotNull);
      expect(material.textTheme.labelLargeEmphasized, isNotNull);

      expect(
        material.filledButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(
        material.outlinedButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(
        material.textButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(
        material.elevatedButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(
        material.iconButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(
        material.floatingActionButtonTheme.variant,
        StyleVariant.material3Expressive,
      );
      expect(material.floatingActionButtonTheme.elevation, isNull);

      // 导航区域在所有断点下保持一致的 surfaceContainer 角色与 M3E 高度/字阶
      expect(
        material.navigationBarTheme.backgroundColor,
        material.colorScheme.surfaceContainer,
      );
      expect(material.navigationBarTheme.height, 64);
      final selectedBarLabel = material.navigationBarTheme.labelTextStyle
          ?.resolve(const {WidgetState.selected});
      final unselectedBarLabel = material.navigationBarTheme.labelTextStyle
          ?.resolve(const {});
      final disabledBarLabel = material.navigationBarTheme.labelTextStyle
          ?.resolve(const {WidgetState.disabled});
      expect(selectedBarLabel?.color, material.colorScheme.secondary);
      expect(selectedBarLabel?.fontSize, 12.0);
      expect(selectedBarLabel?.fontWeight, FontWeight.w700);
      expect(unselectedBarLabel?.color, material.colorScheme.onSurfaceVariant);
      expect(unselectedBarLabel?.fontSize, 12.0);
      expect(unselectedBarLabel?.fontWeight, FontWeight.w500);
      expect(disabledBarLabel?.fontSize, 12.0);
      expect(disabledBarLabel?.fontWeight, FontWeight.w500);

      expect(
        material.navigationRailTheme.backgroundColor,
        material.colorScheme.surfaceContainer,
      );
      expect(
        material.navigationRailTheme.selectedLabelTextStyle?.color,
        material.colorScheme.secondary,
      );
      expect(
        material.navigationRailTheme.selectedLabelTextStyle?.fontSize,
        12.0,
      );
      expect(
        material.navigationRailTheme.selectedLabelTextStyle?.fontWeight,
        FontWeight.w700,
      );
      expect(
        material.navigationRailTheme.unselectedLabelTextStyle?.color,
        material.colorScheme.onSurfaceVariant,
      );
      expect(
        material.navigationRailTheme.unselectedLabelTextStyle?.fontSize,
        12.0,
      );
      expect(
        material.navigationRailTheme.unselectedLabelTextStyle?.fontWeight,
        FontWeight.w500,
      );

      expect(
        material.navigationDrawerTheme.backgroundColor,
        material.colorScheme.surfaceContainer,
      );
      expect(material.navigationDrawerTheme.tileHeight, 56);
      final selectedDrawerLabel = material.navigationDrawerTheme.labelTextStyle
          ?.resolve(const {WidgetState.selected});
      final unselectedDrawerLabel = material
          .navigationDrawerTheme
          .labelTextStyle
          ?.resolve(const {});
      expect(selectedDrawerLabel?.fontSize, 14.0);
      expect(selectedDrawerLabel?.fontWeight, FontWeight.w700);
      expect(
        selectedDrawerLabel?.color,
        material.colorScheme.onSecondaryContainer,
      );
      expect(selectedDrawerLabel?.inherit, isTrue);
      expect(unselectedDrawerLabel?.fontSize, 14.0);
      expect(unselectedDrawerLabel?.fontWeight, FontWeight.w500);
      expect(
        unselectedDrawerLabel?.color,
        material.colorScheme.onSurfaceVariant,
      );
      expect(unselectedDrawerLabel?.inherit, isTrue);

      // M3E 菜单与底栏主题
      expect(
        material.popupMenuTheme.color,
        material.colorScheme.surfaceContainer,
      );
      expect(
        material.popupMenuTheme.shape,
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dimen.radiusL),
        ),
      );
      expect(
        material.menuTheme.style?.backgroundColor?.resolve(const {}),
        material.colorScheme.surfaceContainer,
      );
      expect(
        material.menuTheme.style?.shape?.resolve(const {}),
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Dimen.radiusL),
        ),
      );
      expect(material.bottomAppBarTheme.height, 64);

      // 不覆写 loadingIndicatorTheme，保留 material_ui 默认高对比度配对：
      // default 用 primary，contained 用 onPrimaryContainer on primaryContainer
      expect(material.loadingIndicatorTheme.color, isNull);
      expect(material.loadingIndicatorTheme.containerColor, isNull);

      // AppBar 采用纯 tonal surface 滚动切换，无 surfaceTint 叠色，标题用 M3E titleLargeEmphasized (w500)
      expect(material.appBarTheme.scrolledUnderElevation, 0);
      expect(material.appBarTheme.surfaceTintColor, Colors.transparent);
      expect(material.appBarTheme.titleTextStyle?.fontSize, 22.0);
      expect(material.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w500);
      expect(
        material.appBarTheme.titleTextStyle?.color,
        material.colorScheme.onSurface,
      );
      expect(material.appBarTheme.titleTextStyle?.inherit, isTrue);
      final appBarBg = material.appBarTheme.backgroundColor;
      expect(appBarBg, isA<WidgetStateColor>());
      final resolvedBg = appBarBg! as WidgetStateColor;
      expect(resolvedBg.resolve(const {}), material.colorScheme.surface);
      expect(
        resolvedBg.resolve(const {WidgetState.scrolledUnder}),
        material.colorScheme.surfaceContainer,
      );

      // Material 分支不覆写 circularTrackColor，避免不定态加载圈透出闭合底轨
      expect(material.progressIndicatorTheme.circularTrackColor, isNull);
      expect(material.progressIndicatorTheme.strokeCap, StrokeCap.round);
      expect(material.progressIndicatorTheme.trackGap, 4);
      expect(
        material.progressIndicatorTheme.linearTrackColor,
        material.colorScheme.secondaryContainer,
      );

      // InputDecorationTheme 收敛为标准 M3 Outlined TextField
      expect(material.inputDecorationTheme.filled, isFalse);
      final enabledBorder = material.inputDecorationTheme.enabledBorder;
      expect(enabledBorder, isA<OutlineInputBorder>());
      expect(
        (enabledBorder! as OutlineInputBorder).borderSide.color,
        material.colorScheme.outline,
      );
    }
  });

  testWidgets(
    'Material NavigationBar and NavigationRail render 12sp w700 selected and 12sp w500 unselected labels',
    (tester) async {
      final material = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: false,
      );

      RenderParagraph findParagraphIn(Finder root, String text) {
        final richTextFinder = find.descendant(
          of: root,
          matching: find.byWidgetPredicate(
            (widget) => widget is RichText && widget.text.toPlainText() == text,
          ),
        );
        return tester.renderObject<RenderParagraph>(richTextFinder);
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: material,
          home: Scaffold(
            appBar: AppBar(title: const Text('版块列表')),
            body: NavigationRail(
              selectedIndex: 0,
              labelType: NavigationRailLabelType.all,
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.forum_outlined),
                  label: Text('版块'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.star_outline),
                  label: Text('收藏'),
                ),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 0,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.forum_outlined),
                  label: '版块',
                ),
                NavigationDestination(
                  icon: Icon(Icons.star_outline),
                  label: '收藏',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBarTitle = findParagraphIn(find.byType(AppBar), '版块列表');
      expect(appBarTitle.text.style?.fontSize, 22.0);
      expect(appBarTitle.text.style?.fontWeight, FontWeight.w500);
      expect(appBarTitle.text.style?.color, material.colorScheme.onSurface);

      final barSelected = findParagraphIn(find.byType(NavigationBar), '版块');
      final barUnselected = findParagraphIn(find.byType(NavigationBar), '收藏');
      expect(barSelected.text.style?.fontSize, 12.0);
      expect(barSelected.text.style?.fontWeight, FontWeight.w700);
      expect(barSelected.text.style?.color, material.colorScheme.secondary);
      expect(barUnselected.text.style?.fontSize, 12.0);
      expect(barUnselected.text.style?.fontWeight, FontWeight.w500);
      expect(
        barUnselected.text.style?.color,
        material.colorScheme.onSurfaceVariant,
      );

      final railSelected = findParagraphIn(find.byType(NavigationRail), '版块');
      final railUnselected = findParagraphIn(find.byType(NavigationRail), '收藏');
      expect(railSelected.text.style?.fontSize, 12.0);
      expect(railSelected.text.style?.fontWeight, FontWeight.w700);
      expect(railSelected.text.style?.color, material.colorScheme.secondary);
      expect(railUnselected.text.style?.fontSize, 12.0);
      expect(railUnselected.text.style?.fontWeight, FontWeight.w500);
      expect(
        railUnselected.text.style?.color,
        material.colorScheme.onSurfaceVariant,
      );

      // 运行时在 Material 与 Apple 主题间切换可平滑插值，不抛 inherit 不一致异常
      final apple = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: true,
      );
      expect(() => ThemeData.lerp(material, apple, 0.5), returnsNormally);
    },
  );
}

double _contrastRatio(Color first, Color second) {
  final firstLuminance = first.computeLuminance();
  final secondLuminance = second.computeLuminance();
  final lighter = math.max(firstLuminance, secondLuminance);
  final darker = math.min(firstLuminance, secondLuminance);
  return (lighter + 0.05) / (darker + 0.05);
}
