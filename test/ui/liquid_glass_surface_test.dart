import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/adaptive/liquid_glass_surface.dart';

void main() {
  testWidgets(
    'LiquidGlassSurface falls back to BackdropFilter with outer shadow on older Apple platforms',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: const MaterialApp(
            home: Scaffold(body: LiquidGlassSurface(child: Text('玻璃卡片'))),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsOneWidget);
      final outerBox = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(LiquidGlassSurface),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = outerBox.decoration as BoxDecoration;
      expect(decoration.boxShadow, isNotNull);
      expect(decoration.boxShadow!.single.blurStyle, BlurStyle.outer);
      expect(find.text('玻璃卡片'), findsOneWidget);
    },
  );

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'LiquidGlassSurface degrades to classic Apple surface without BackdropFilter on $platform',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await tester.pumpWidget(
          const AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    LiquidGlassSurface(
                      variant: LiquidGlassVariant.bar,
                      borderRadius: BorderRadius.zero,
                      showShadow: false,
                      child: Text('非苹果通栏'),
                    ),
                    LiquidGlassSurface(child: Text('非苹果胶囊')),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(UiKitView), findsNothing);
        expect(find.byType(AppKitView), findsNothing);
        expect(find.text('非苹果通栏'), findsOneWidget);
        expect(find.text('非苹果胶囊'), findsOneWidget);
      },
    );
  }

  testWidgets('LiquidGlassSurface skips BackdropFilter for sidebar variant', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      AppDesignStyleScope(
        style: AppDesignStyle.apple,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: const MaterialApp(
          home: Scaffold(
            body: LiquidGlassSurface(
              variant: LiquidGlassVariant.sidebar,
              borderRadius: BorderRadius.zero,
              child: Text('侧边栏'),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('侧边栏'), findsOneWidget);
  });

  testWidgets(
    'LiquidGlassSurface uses reduced blur sigma on Apple bar fallback',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            home: Scaffold(
              body: BackdropGroup(
                child: const LiquidGlassSurface(
                  variant: LiquidGlassVariant.bar,
                  borderRadius: BorderRadius.zero,
                  showShadow: false,
                  child: Text('通栏'),
                ),
              ),
            ),
          ),
        ),
      );

      final finder = find.byType(BackdropFilter);
      final filter = tester.widget<BackdropFilter>(finder);
      final renderFilter = tester.renderObject<RenderBackdropFilter>(finder);
      expect(filter.filter, ImageFilter.blur(sigmaX: 12, sigmaY: 12));
      expect(renderFilter.backdropKey, isNotNull);
      expect(find.byType(ClipRect), findsOneWidget);
      expect(find.byType(ClipRRect), findsNothing);
      expect(find.text('通栏'), findsOneWidget);
    },
  );

  testWidgets(
    'AppScaffold keeps BackdropGroup key stable across rebuilds on Apple',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      Widget buildPage(String title) {
        return AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            home: AppScaffold(
              title: Text(title),
              body: const SizedBox.expand(),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildPage('初始标题'));
      final firstKey = tester
          .renderObject<RenderBackdropFilter>(find.byType(BackdropFilter))
          .backdropKey;
      expect(firstKey, isNotNull);

      await tester.pumpWidget(buildPage('更新后标题'));
      final secondKey = tester
          .renderObject<RenderBackdropFilter>(find.byType(BackdropFilter))
          .backdropKey;
      expect(identical(firstKey, secondKey), isTrue);
    },
  );

  testWidgets(
    'LiquidGlassSurface uses opaque surface with 0.5pt border when reduceTransparency is enabled',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        const AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: true,
          macTitlebarInset: 0,
          reduceTransparency: true,
          child: MaterialApp(
            home: Scaffold(body: LiquidGlassSurface(child: Text('降低透明度'))),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(UiKitView), findsNothing);
      final decoratedBox = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(LiquidGlassSurface),
          matching: find.byType(DecoratedBox),
        ),
      );
      final decoration = decoratedBox.decoration as BoxDecoration;
      expect((decoration.border! as Border).top.width, 0.5);
      expect(find.text('降低透明度'), findsOneWidget);
    },
  );

  testWidgets(
    'LiquidGlassSurface uses opaque surface in high contrast accessibility mode',
    (tester) async {
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: true,
          macTitlebarInset: 0,
          reduceTransparency: true,
          child: const MediaQuery(
            data: MediaQueryData(highContrast: true),
            child: MaterialApp(
              home: Scaffold(body: LiquidGlassSurface(child: Text('高对比度'))),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      final decoratedBox = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(LiquidGlassSurface),
          matching: find.byType(DecoratedBox),
        ),
      );
      final decoration = decoratedBox.decoration as BoxDecoration;
      expect((decoration.border! as Border).top.width, 1.0);
      expect(find.text('高对比度'), findsOneWidget);
    },
  );

  testWidgets(
    'native LiquidGlassSurface updates PlatformView key when brightness or tint changes',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      Widget buildApp({required Brightness brightness, Color? tintColor}) {
        return AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: true,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: LiquidGlassSurface(
                tintColor: tintColor,
                child: const Text('原生玻璃'),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildApp(brightness: Brightness.light));
      final lightView = tester.widget<AppKitView>(find.byType(AppKitView));
      expect((lightView.creationParams as Map)['isDark'], isFalse);

      await tester.pumpWidget(buildApp(brightness: Brightness.dark));
      await tester.pumpAndSettle();
      final darkView = tester.widget<AppKitView>(find.byType(AppKitView));
      expect((darkView.creationParams as Map)['isDark'], isTrue);
      expect(darkView.key, isNot(equals(lightView.key)));

      await tester.pumpWidget(
        buildApp(brightness: Brightness.dark, tintColor: Colors.blue),
      );
      await tester.pumpAndSettle();
      final tintedView = tester.widget<AppKitView>(find.byType(AppKitView));
      expect(tintedView.key, isNot(equals(darkView.key)));
    },
  );

  testWidgets(
    'native LiquidGlassSurface uses UiKitView on iOS and updates key on brightness change',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      Widget buildApp(Brightness brightness) {
        return AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: true,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: const Scaffold(
              body: LiquidGlassSurface(child: Text('iOS 玻璃')),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildApp(Brightness.light));
      final lightView = tester.widget<UiKitView>(find.byType(UiKitView));
      final lightParams = lightView.creationParams as Map;
      expect(lightParams['isDark'], isFalse);
      expect(lightParams.containsKey('interactive'), isFalse);

      await tester.pumpWidget(buildApp(Brightness.dark));
      await tester.pumpAndSettle();
      final darkView = tester.widget<UiKitView>(find.byType(UiKitView));
      expect((darkView.creationParams as Map)['isDark'], isTrue);
      expect(darkView.key, isNot(equals(lightView.key)));
    },
  );
}
