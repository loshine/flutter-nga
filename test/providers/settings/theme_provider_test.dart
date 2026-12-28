import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/ui/widget/app_adaptive_theme.dart';
import 'package:flutter_nga/utils/dynamic_color_service.dart';
import 'package:flutter_nga/utils/native_theme_service.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/preferences.dart';

/// 模拟冷启动前新存储（SharedPreferencesWithCache）里已保存的主题色。
void _mockSavedTheme({
  Color? color,
  bool? useDynamicColor,
  bool? darkModeMediaDimEnabled,
  double? darkModeMediaDimOpacity,
}) {
  setUpTestPreferences(
    current: {
      if (color != null) PrefsKeys.seedColorValue: color.toARGB32(),
      PrefsKeys.useDynamicColor: ?useDynamicColor,
      PrefsKeys.darkModeMediaDimEnabled: ?darkModeMediaDimEnabled,
      PrefsKeys.darkModeMediaDimOpacity: ?darkModeMediaDimOpacity,
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DynamicColorService.channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeThemeService.channel, null);
  });

  group('ThemeNotifier.seedColorFromValue', () {
    test('预设值还原为预设实例，保证名称与辅色匹配', () {
      for (final preset in ThemeColors.presets) {
        final restored = ThemeNotifier.seedColorFromValue(preset.toARGB32());
        expect(identical(restored, preset), isTrue);
      }
      final brownState = ThemeState(
        seedColor: ThemeNotifier.seedColorFromValue(Colors.brown.toARGB32()),
      );
      expect(brownState.seedColorName, '棕色');
      expect(ThemeBuilder.getSecondaryForSeed(brownState.seedColor), isNotNull);

      final blueState = ThemeState(
        seedColor: ThemeNotifier.seedColorFromValue(Colors.blue.toARGB32()),
      );
      expect(blueState.seedColorName, '蓝色');
      expect(ThemeBuilder.getSecondaryForSeed(blueState.seedColor), isNull);
    });

    test('未保存时返回默认色，非预设值原样保留', () {
      expect(ThemeNotifier.seedColorFromValue(null), ThemeColors.defaultColor);
      expect(
        ThemeNotifier.seedColorFromValue(0xFF123456),
        const Color(0xFF123456),
      );
    });
  });

  test('未保存主题模式时默认显示跟随系统', () {
    expect(ThemeState().modeName, '跟随系统');
  });

  test('loadSaved 读取已保存的主题色', () async {
    _mockSavedTheme(color: Colors.teal);

    final saved = await ThemeNotifier.loadSaved();

    expect(identical(saved.seedColor, Colors.teal), isTrue);
    expect(saved.seedColorName, '青色');
  });

  test('loadSaved 读取动态配色开关与系统强调色', () async {
    const accent = Color(0xFF336699);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DynamicColorService.channel, (call) async {
          if (call.method == 'getAccentColor') return accent.toARGB32();
          return null;
        });
    _mockSavedTheme(color: Colors.brown, useDynamicColor: true);

    final saved = await ThemeNotifier.loadSaved();

    expect(saved.isDynamicColorAvailable, isTrue);
    expect(saved.isDynamicColorActive, isTrue);
    expect(saved.effectiveSeedColor, accent);
    expect(saved.colorDisplayName, '动态配色');
    expect(saved.isDynamicColorActiveFor(isAppleStyle: false), isTrue);
    expect(saved.effectiveSeedColorFor(isAppleStyle: false), accent);
    expect(saved.colorDisplayNameFor(isAppleStyle: false), '动态配色');
    // Apple 风格下动态取色失效，回退到用户预设色且不覆盖原始偏好
    expect(saved.isDynamicColorActiveFor(isAppleStyle: true), isFalse);
    expect(saved.effectiveSeedColorFor(isAppleStyle: true), Colors.brown);
    expect(saved.colorDisplayNameFor(isAppleStyle: true), '棕色');
  });

  test('loadSaved 无保存值时为默认色', () async {
    _mockSavedTheme();

    final saved = await ThemeNotifier.loadSaved();

    expect(saved.seedColor, ThemeColors.defaultColor);
    expect(saved.useDynamicColor, isFalse);
    expect(saved.darkMediaDimEnabled, isTrue);
    expect(saved.darkMediaDimOpacity, kDefaultDarkMediaDimOpacity);
  });

  test('loadSaved 与 setDarkMediaDimEnabled / Opacity 持久化深色媒体调暗配置', () async {
    _mockSavedTheme(
      darkModeMediaDimEnabled: false,
      darkModeMediaDimOpacity: 0.45,
    );
    final saved = await ThemeNotifier.loadSaved();
    expect(saved.darkMediaDimEnabled, isFalse);
    expect(saved.darkMediaDimOpacity, 0.45);

    final container = ProviderContainer(
      overrides: [themeProvider.overrideWith(() => ThemeNotifier(saved))],
    );
    addTearDown(container.dispose);

    await container.read(themeProvider.notifier).setDarkMediaDimEnabled(true);
    // 拖动中 persist: false 仅更新内存状态，不落盘。
    await container
        .read(themeProvider.notifier)
        .setDarkMediaDimOpacity(0.35, persist: false);
    expect(container.read(themeProvider).darkMediaDimOpacity, 0.35);
    expect((await ThemeNotifier.loadSaved()).darkMediaDimOpacity, 0.45);

    // 松手 persist: true 即使值与当前内存相同仍落盘。
    await container.read(themeProvider.notifier).setDarkMediaDimOpacity(0.35);
    expect(container.read(themeProvider).darkMediaDimEnabled, isTrue);
    expect(container.read(themeProvider).darkMediaDimOpacity, 0.35);

    final reloaded = await ThemeNotifier.loadSaved();
    expect(reloaded.darkMediaDimEnabled, isTrue);
    expect(reloaded.darkMediaDimOpacity, 0.35);

    // 越界值应被安全钳位在 [min, max] 范围内。
    await container.read(themeProvider.notifier).setDarkMediaDimOpacity(0.95);
    expect(
      container.read(themeProvider).darkMediaDimOpacity,
      kMaxDarkMediaDimOpacity,
    );
    await container.read(themeProvider.notifier).setDarkMediaDimOpacity(0.0);
    expect(
      container.read(themeProvider).darkMediaDimOpacity,
      kMinDarkMediaDimOpacity,
    );
  });

  test('老用户升级后首次启动读取迁移过来的主题色', () async {
    setUpTestPreferences(
      legacy: {PrefsKeys.seedColorValue: Colors.orange.toARGB32()},
    );

    final saved = await ThemeNotifier.loadSaved();

    expect(identical(saved.seedColor, Colors.orange), isTrue);
  });

  test('注入的初始状态在首次读取时即生效', () async {
    _mockSavedTheme(color: Colors.purple);
    final saved = await ThemeNotifier.loadSaved();
    final container = ProviderContainer(
      overrides: [themeProvider.overrideWith(() => ThemeNotifier(saved))],
    );
    addTearDown(container.dispose);

    expect(container.read(themeProvider).seedColor, Colors.purple);
  });

  testWidgets('冷启动首帧即使用已保存的主题色', (tester) async {
    _mockSavedTheme(color: Colors.blue);
    // 与 main() 相同：runApp 前预读并注入。
    final saved = await tester.runAsync(ThemeNotifier.loadSaved);

    late ThemeData appliedTheme;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [themeProvider.overrideWith(() => ThemeNotifier(saved))],
        child: AppAdaptiveTheme(
          initialMode: saved!.mode,
          builder: (light, dark) => MaterialApp(
            theme: light,
            darkTheme: dark,
            home: Builder(
              builder: (context) {
                appliedTheme = Theme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    final expected = ThemeBuilder.buildLightTheme(Colors.blue).colorScheme;
    final fallback = ThemeBuilder.buildLightTheme(Colors.brown).colorScheme;
    expect(appliedTheme.colorScheme.primary, expected.primary);
    expect(appliedTheme.colorScheme.secondary, expected.secondary);
    expect(appliedTheme.colorScheme.primary, isNot(fallback.primary));
  });

  group('NativeThemeService.setNightMode', () {
    test('将主题模式映射为原生层约定参数', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeThemeService.channel, (call) async {
            calls.add(call);
            return null;
          });

      await NativeThemeService.setNightMode(AdaptiveThemeMode.light);
      await NativeThemeService.setNightMode(AdaptiveThemeMode.dark);
      await NativeThemeService.setNightMode(AdaptiveThemeMode.system);
      await NativeThemeService.setNightMode(null);

      expect(calls.map((c) => c.method), everyElement('setNightMode'));
      expect(calls.map((c) => c.arguments), [
        'light',
        'dark',
        'system',
        'system',
      ]);
    });

    testWidgets('ThemeNotifier.update 会同步调用原生夜间模式设置', (tester) async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeThemeService.channel, (call) async {
            calls.add(call);
            return null;
          });
      _mockSavedTheme();

      late BuildContext capturedContext;
      late WidgetRef capturedRef;
      await tester.pumpWidget(
        ProviderScope(
          child: AppAdaptiveTheme(
            initialMode: AdaptiveThemeMode.system,
            builder: (light, dark) => MaterialApp(
              theme: light,
              darkTheme: dark,
              home: Consumer(
                builder: (context, ref, _) {
                  capturedContext = context;
                  capturedRef = ref;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );

      capturedRef
          .read(themeProvider.notifier)
          .update(capturedContext, AdaptiveThemeMode.dark);
      await tester.pump();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'setNightMode');
      expect(calls.single.arguments, 'dark');
    });
  });
}
