import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/media/player_cache_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/utils/native_player_service.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/preferences.dart';
import '../../../test_utils/widget_test_helpers.dart';

class _StubPlayerCacheManager implements PlayerCacheManager {
  _StubPlayerCacheManager(this.sizeBytes);

  int sizeBytes;
  int clearCalls = 0;

  @override
  Future<void> clearCache() async {
    clearCalls++;
    sizeBytes = 0;
  }

  @override
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  }) async => false;

  @override
  Future<int> getCacheSizeBytes() async => sizeBytes;

  @override
  Future<void> trimMemory() async {}
}

void main() {
  setUp(() {
    setUpTestPreferences();
  });

  testWidgets(
    'SettingsPage displays player cache size and clears after confirm',
    (tester) async {
      final stubManager = _StubPlayerCacheManager(3 * 1024 * 1024);

      await tester.pumpWidget(
        ToastificationWrapper(
          child: ProviderScope(
            overrides: [
              playerCacheManagerProvider.overrideWithValue(stubManager),
            ],
            child: AppDesignStyleScope(
              style: AppDesignStyle.material,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: ThemeBuilder.buildLightTheme(Colors.brown),
                home: const SettingsPage(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tileFinder = find.text('播放缓存');
      await tester.scrollUntilVisible(
        tileFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('已占用 3.0 MB · 点按清理'), findsOneWidget);

      await tester.tap(tileFinder);
      await tester.pumpAndSettle();
      expect(find.text('清理播放缓存'), findsOneWidget);

      await tester.tap(find.text('清理'));
      await tester.pumpAndSettle();

      expect(stubManager.clearCalls, 1);
      expect(find.text('暂无缓存'), findsOneWidget);
      await cleanUpToasts(tester);
    },
  );
}
