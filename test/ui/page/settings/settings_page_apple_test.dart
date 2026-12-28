import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/preferences.dart';

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  @override
  Future<void> load() async {}
}

void main() {
  setUp(() {
    setUpTestPreferences();
  });

  testWidgets(
    'P2-3: macOS embedded SettingsPage remembers selectedPane and updates dynamic title',
    (tester) async {
      tester.view.physicalSize = const Size(960, 680);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      Widget buildApp({required bool showSettings}) =>
          UncontrolledProviderScope(
            container: container,
            child: AppDesignStyleScope(
              style: AppDesignStyle.apple,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: ThemeBuilder.applyDesignStyle(
                  ThemeBuilder.buildLightTheme(Colors.brown),
                  isAppleStyle: true,
                  isMacDesktop: true,
                ).copyWith(platform: TargetPlatform.macOS),
                home: showSettings
                    ? const SettingsPage(embedded: true)
                    : const Scaffold(body: Text('CLOSED')),
              ),
            ),
          );

      await tester.pumpWidget(buildApp(showSettings: true));
      await tester.pumpAndSettle();
      expect(find.text('设置 — 界面设置'), findsOneWidget);

      // 切换到「屏蔽设置」分栏，顶栏动态更新为「设置 — 屏蔽设置」
      final blocklistFinder = find.text('屏蔽用户、关键词');
      await tester.scrollUntilVisible(
        blocklistFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(blocklistFinder);
      await tester.pumpAndSettle();
      await tester.tap(blocklistFinder);
      await tester.pumpAndSettle();
      expect(find.text('设置 — 屏蔽设置'), findsOneWidget);

      // 关闭并重新打开设置页，记住上次选中的「屏蔽设置」分栏
      await tester.pumpWidget(buildApp(showSettings: false));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildApp(showSettings: true));
      await tester.pumpAndSettle();
      expect(find.text('设置 — 屏蔽设置'), findsOneWidget);
      expect(
        container.read(settingsSelectedPaneProvider),
        SettingsDetailPane.blocklist,
      );
    },
  );

  testWidgets(
    'P2-3: M3SettingsTile uses neutral/semantic tint on Apple without affecting Material',
    (tester) async {
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: true,
            ),
            home: const Scaffold(
              body: Column(
                children: [
                  M3SettingsTile(icon: Icons.info_outline, title: '中性图标'),
                  M3SettingsTile(
                    icon: Icons.block,
                    appleIconColor: Colors.orange,
                    title: '语义图标',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final appleTheme = Theme.of(tester.element(find.text('中性图标')));
      final neutralIcon = tester.widget<Icon>(find.byIcon(Icons.info_outline));
      final semanticIcon = tester.widget<Icon>(find.byIcon(Icons.block));
      expect(neutralIcon.color, appleTheme.colorScheme.onSurfaceVariant);
      expect(semanticIcon.color, Colors.orange);

      // Material 分支不受 appleIconColor 影响，继续使用 onPrimaryContainer
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: false,
            ),
            home: const Scaffold(
              body: M3SettingsTile(
                icon: Icons.block,
                appleIconColor: Colors.orange,
                title: 'Material 图标',
              ),
            ),
          ),
        ),
      );
      final materialTheme = Theme.of(tester.element(find.text('Material 图标')));
      final materialIcon = tester.widget<Icon>(find.byIcon(Icons.block));
      expect(materialIcon.color, materialTheme.colorScheme.onPrimaryContainer);
    },
  );
}
