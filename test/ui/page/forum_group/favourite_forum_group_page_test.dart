import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/forum_group/favourite_forum_group_page.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

class _FakeFavouriteForumListNotifier extends FavouriteForumListNotifier {
  _FakeFavouriteForumListNotifier(this._onRefresh);

  final Future<void> Function(_FakeFavouriteForumListNotifier self) _onRefresh;
  int refreshCalls = 0;

  @override
  FavouriteForumListState build() => const FavouriteForumListState();

  @override
  Future<void> refresh() async {
    refreshCalls++;
    await _onRefresh(this);
  }

  void emit(FavouriteForumListState next) {
    state = next;
  }
}

void main() {
  testWidgets('Material 收藏版块无缓存且同步失败时展示错误原因和重试，而非空列表引导；重试成功为空时再展示空态', (
    tester,
  ) async {
    late _FakeFavouriteForumListNotifier notifier;
    notifier = _FakeFavouriteForumListNotifier((self) async {
      if (self.refreshCalls == 1) {
        self.emit(
          const FavouriteForumListState(
            forums: [],
            isInitialized: true,
            isSyncing: false,
            error: '网络连接超时',
          ),
        );
        return;
      }
      self.emit(
        const FavouriteForumListState(
          forums: [],
          isInitialized: true,
          isSyncing: false,
        ),
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [favouriteForumListProvider.overrideWith(() => notifier)],
        child: AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: false,
            ),
            home: const Scaffold(body: FavouriteForumGroupPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(notifier.refreshCalls, 1);
    expect(find.text('网络连接超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.textContaining('暂无收藏版块'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(notifier.refreshCalls, 2);
    expect(find.text('网络连接超时'), findsNothing);
    expect(find.textContaining('暂无收藏版块'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });
}
