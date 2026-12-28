import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/ui/widget/app_adaptive_theme.dart';
import 'package:flutter_nga/ui/widget/theme_selection_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/preferences.dart';

void main() {
  testWidgets('支持系统动态配色时展示动态配色开关，并保持 48dp 调色盘触控区', (tester) async {
    setUpTestPreferences();
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final initial = ThemeState(
      mode: AdaptiveThemeMode.system,
      seedColor: Colors.brown,
      useDynamicColor: false,
      dynamicSeedColor: const Color(0xFF336699),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [themeProvider.overrideWith(() => ThemeNotifier(initial))],
        child: AppAdaptiveTheme(
          initialMode: AdaptiveThemeMode.light,
          builder: (light, dark) => MaterialApp(
            theme: light,
            darkTheme: dark,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => ThemeSelectionDialog.show(context),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('动态配色'), findsOneWidget);
    expect(find.byTooltip('棕色'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('棕色')), const Size(48, 48));

    // 动态配色行水波纹应与上方选项一致使用 12dp 圆角裁剪，避免直边贴边矩形
    final dynamicInkWell = tester.widget<InkWell>(
      find.ancestor(of: find.text('动态配色'), matching: find.byType(InkWell)),
    );
    expect(dynamicInkWell.borderRadius, BorderRadius.circular(Dimen.radiusM));

    // Material 调色盘圆点应使用圆形裁剪的 Material + contained InkWell，避免按下出现方形高亮
    final brownSwatchMaterial = tester.widget<Material>(
      find.descendant(
        of: find.byTooltip('棕色'),
        matching: find.byType(Material),
      ),
    );
    expect(brownSwatchMaterial.shape, const CircleBorder());
    expect(brownSwatchMaterial.clipBehavior, Clip.antiAlias);
    final brownSwatchInkWell = tester.widget<InkWell>(
      find.descendant(of: find.byTooltip('棕色'), matching: find.byType(InkWell)),
    );
    expect(brownSwatchInkWell.customBorder, const CircleBorder());

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('宽屏下以居中 Dialog 展示主题选择面板', (tester) async {
    setUpTestPreferences();
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: AppAdaptiveTheme(
          initialMode: AdaptiveThemeMode.light,
          builder: (light, dark) => MaterialApp(
            theme: light,
            darkTheme: dark,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => ThemeSelectionDialog.show(context),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    // 宽屏 Dialog 标题顶部留白应符合 M3 24dp 规范
    final dialogRect = tester.getRect(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first,
    );
    final titleRect = tester.getRect(find.text('主题与配色'));
    expect(titleRect.top - dialogRect.top, greaterThanOrEqualTo(24));
  });

  testWidgets('Material 分支使用 M3E 字阶与 expressiveFastEffectsCurve 色板过渡', (
    tester,
  ) async {
    setUpTestPreferences();
    final theme = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown),
      isAppleStyle: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: ThemeSelectionDialog(embedded: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final resolvedTextTheme = Theme.of(
      tester.element(find.byType(ThemeSelectionDialog)),
    ).textTheme;
    final titleWidget = tester.widget<Text>(find.text('主题与配色'));
    expect(
      titleWidget.style?.fontWeight,
      resolvedTextTheme.headlineSmallEmphasizedOrDefault?.fontWeight,
    );

    final sectionWidget = tester.widget<Text>(find.text('主题模式'));
    expect(
      sectionWidget.style?.fontWeight,
      resolvedTextTheme.titleSmallEmphasizedOrSemiBold?.fontWeight,
    );

    final selectedOptionText = tester.widget<Text>(find.text('跟随系统'));
    expect(
      selectedOptionText.style?.fontWeight,
      resolvedTextTheme.bodyLargeEmphasizedOrSemiBold?.fontWeight,
    );

    final swatchContainer = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer).first,
    );
    expect(swatchContainer.curve, Motion.expressiveFastEffectsCurve);
    expect(swatchContainer.duration, Motion.expressiveFastEffectsDuration);
    expect(find.text('关闭'), findsOneWidget);
  });

  testWidgets('Apple 分支使用居中标题与右上角关闭按钮，移除底部关闭行', (tester) async {
    setUpTestPreferences();

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: AppAdaptiveTheme(
            initialMode: AdaptiveThemeMode.light,
            builder: (light, dark) => MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(light, isAppleStyle: true),
              darkTheme: ThemeBuilder.applyDesignStyle(
                dark,
                isAppleStyle: true,
              ),
              home: const Scaffold(body: ThemeSelectionDialog(embedded: true)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final titleWidget = tester.widget<Text>(find.text('主题与配色'));
    expect(titleWidget.textAlign, TextAlign.center);
    expect(find.byKey(const ValueKey('apple_sheet_close')), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.widgetWithText(TextButton, '关闭'), findsNothing);

    // Apple 分支采用纯色强调色圆点（无 Material 三色盘 ClipOval），展示 10 个精简预设与当前色名
    expect(ThemeColors.presets, hasLength(10));
    expect(find.byTooltip('金黄'), findsOneWidget);
    expect(find.byTooltip('石墨灰'), findsOneWidget);
    expect(find.byTooltip('青蓝'), findsNothing);
    expect(find.byTooltip('靛蓝'), findsNothing);
    expect(
      find.byKey(const ValueKey('apple_accent_swatch_棕色')),
      findsOneWidget,
    );
    expect(find.byType(ClipOval), findsNothing);
    expect(find.text('棕色'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('棕色')), const Size(44, 44));

    // Apple 色点直接呈现 Apple HIG 官方系统强调色（如蓝 #0088FF）
    final blueDot = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const ValueKey('apple_accent_swatch_蓝色')),
            matching: find.byType(Container),
          )
          .last,
    );
    expect(
      (blueDot.decoration! as BoxDecoration).color,
      const Color(0xFF0088FF),
    );

    await tester.tap(find.byTooltip('蓝色'));
    await tester.pumpAndSettle();
    expect(find.text('蓝色'), findsOneWidget);
  });

  testWidgets('macOS Apple 分支使用 32×32pt 紧凑桌面强调色圆点', (tester) async {
    setUpTestPreferences();
    final theme = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown)
          .copyWith(platform: TargetPlatform.macOS),
      isAppleStyle: true,
      isMacDesktop: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 52,
          child: MaterialApp(
            theme: theme,
            home: const Scaffold(body: ThemeSelectionDialog(embedded: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('apple_accent_swatch_棕色')),
      findsOneWidget,
    );
    expect(tester.getSize(find.byTooltip('棕色')), const Size(32, 32));
  });

  testWidgets('Apple 风格下隐藏动态配色开关且动态配色失效，仍高亮已选预设色', (tester) async {
    setUpTestPreferences();
    final initial = ThemeState(
      mode: AdaptiveThemeMode.light,
      seedColor: Colors.blue,
      useDynamicColor: true,
      dynamicSeedColor: const Color(0xFF336699),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [themeProvider.overrideWith(() => ThemeNotifier(initial))],
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: AppAdaptiveTheme(
            initialMode: AdaptiveThemeMode.light,
            builder: (light, dark) => MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                light,
                isAppleStyle: true,
                seedColor: initial.effectiveSeedColorFor(isAppleStyle: true),
              ),
              home: const Scaffold(body: ThemeSelectionDialog(embedded: true)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('动态配色'), findsNothing);
    expect(find.text('跟随系统壁纸或系统强调色'), findsNothing);
    expect(find.text('蓝色'), findsOneWidget);
    // 已选预设「蓝色」依然处于选中态（内含勾选图标）
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('apple_accent_swatch_蓝色')),
        matching: find.byType(Icon),
      ),
      findsOneWidget,
    );
  });
}
