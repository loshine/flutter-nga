import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/settings/about_page.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  testWidgets('Material 关于页加载失败态在低高度窗口可滚动无溢出，支持点击重试恢复', (tester) async {
    tester.view.physicalSize = const Size(640, 296);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (retryCount, error) => null,
        overrides: [
          appInfoProvider.overrideWith((ref) async {
            attempts++;
            if (attempts == 1) {
              throw Exception('读取应用信息失败：平台通道暂不可用');
            }
            return PackageInfo(
              appName: 'Flutter NGA',
              packageName: 'com.example.nga',
              version: '1.2.3',
              buildNumber: '42',
            );
          }),
        ],
        child: AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: false,
            ),
            home: const AboutPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(attempts, 1);
    expect(find.textContaining('读取应用信息失败'), findsOneWidget);

    final retryFinder = find.text('重试');
    await tester.ensureVisible(retryFinder);
    await tester.pumpAndSettle();
    await tester.tap(retryFinder);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(attempts, 2);
    expect(find.text('Flutter NGA'), findsOneWidget);
  });
}
