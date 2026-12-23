import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_keywords_page.dart';
import 'package:flutter_nga/ui/page/settings/blocklist_users_page.dart';
import 'package:flutter_nga/utils/dimen.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  _FakeBlocklistNotifier({
    this.initialUsers = const ['用户A'],
    this.initialWords = const ['关键词A'],
  });

  final List<String> initialUsers;
  final List<String> initialWords;
  int deleteAllUsersCalls = 0;
  int deleteAllWordsCalls = 0;
  final List<String> committedUsers = [];
  final List<String> committedWords = [];
  final List<String> addedWords = [];

  @override
  BlocklistSettingsState build() => BlocklistSettingsState(
    blockUserList: initialUsers,
    blockWordList: initialWords,
  );

  @override
  Future<void> load() async {}

  @override
  Future<String?> commitUserDeletion(String user) async {
    committedUsers.add(user);
    return '操作成功';
  }

  @override
  Future<String?> commitWordDeletion(String word) async {
    committedWords.add(word);
    return '操作成功';
  }

  @override
  Future<String> addWord(String word) async {
    addedWords.add(word);
    return '操作成功';
  }

  @override
  Future<String> deleteAllUsers() async {
    deleteAllUsersCalls++;
    state = state.copyWith(blockUserList: []);
    return '操作成功';
  }

  @override
  Future<String> deleteAllWords() async {
    deleteAllWordsCalls++;
    state = state.copyWith(blockWordList: []);
    return '操作成功';
  }
}

Future<_FakeBlocklistNotifier> _pump(
  WidgetTester tester,
  Widget page, {
  AppDesignStyle style = AppDesignStyle.material,
  List<String> initialUsers = const ['用户A'],
  List<String> initialWords = const ['关键词A'],
}) async {
  final notifier = _FakeBlocklistNotifier(
    initialUsers: initialUsers,
    initialWords: initialWords,
  );
  final router = GoRouter(
    routes: [GoRoute(path: '/', builder: (context, state) => page)],
  );
  await tester.pumpWidget(
    ToastificationWrapper(
      child: ProviderScope(
        overrides: [blocklistSettingsProvider.overrideWith(() => notifier)],
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    ),
  );
  await tester.pump();
  return notifier;
}

void main() {
  testWidgets('删除所有屏蔽用户需要确认，取消时不删除', (tester) async {
    final notifier = await _pump(tester, const BlocklistUsersPage());

    await tester.tap(find.byTooltip('删除所有屏蔽用户'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不可恢复'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(notifier.deleteAllUsersCalls, 0);
    expect(find.text('用户A'), findsOneWidget);

    await tester.tap(find.byTooltip('删除所有屏蔽用户'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部删除'));
    await tester.pumpAndSettle();
    expect(notifier.deleteAllUsersCalls, 1);
    expect(find.text('用户A'), findsNothing);
    expect(find.text('暂无屏蔽用户'), findsOneWidget);

    await cleanUpToasts(tester);
  });

  testWidgets('删除所有屏蔽关键词需要确认', (tester) async {
    final notifier = await _pump(tester, const BlocklistKeywordsPage());

    await tester.tap(find.byTooltip('删除所有屏蔽关键词'));
    await tester.pumpAndSettle();
    expect(notifier.deleteAllWordsCalls, 0);
    expect(find.textContaining('不可恢复'), findsOneWidget);

    await tester.tap(find.text('全部删除'));
    await tester.pumpAndSettle();
    expect(notifier.deleteAllWordsCalls, 1);
    expect(find.text('暂无屏蔽关键词'), findsOneWidget);

    await cleanUpToasts(tester);
  });

  testWidgets('关键词含空格时提示分别添加，不提交', (tester) async {
    final notifier = await _pump(tester, const BlocklistKeywordsPage());

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' 原神 启动 ');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('不能包含空格，多个请分别添加'), findsOneWidget);
    expect(notifier.addedWords, isEmpty);

    // 首尾空格仍自动去除。
    await tester.enterText(find.byType(TextField), ' 原神启动 ');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(notifier.addedWords, ['原神启动']);

    await cleanUpToasts(tester);
  });

  testWidgets('点击和左滑屏蔽用户行不会误删，点删除按钮支持撤销', (tester) async {
    final notifier = await _pump(tester, const BlocklistUsersPage());

    expect(find.byType(Dismissible), findsNothing);

    await tester.tap(find.text('用户A'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('用户A'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('用户A'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
    expect(notifier.committedUsers, isEmpty);

    await tester.tap(find.byTooltip('移除屏蔽'));
    await tester.pumpAndSettle();
    expect(find.text('用户A'), findsNothing);
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('用户A'), findsOneWidget);
    expect(notifier.committedUsers, isEmpty);

    await cleanUpToasts(tester);
  });

  testWidgets('左滑不会误删屏蔽关键词，点击删除按钮在超时后提交', (tester) async {
    final notifier = await _pump(tester, const BlocklistKeywordsPage());

    expect(find.byType(Dismissible), findsNothing);

    await tester.drag(find.text('关键词A'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('关键词A'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
    expect(notifier.committedWords, isEmpty);

    await tester.tap(find.byTooltip('移除屏蔽'));
    await tester.pumpAndSettle();
    expect(find.text('关键词A'), findsNothing);
    expect(notifier.committedWords, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(notifier.committedWords, ['关键词A']);

    await cleanUpToasts(tester);
  });

  testWidgets('Material 屏蔽列表采用 M3E 分段圆角卡片，Apple 保持原样', (tester) async {
    await _pump(
      tester,
      const BlocklistUsersPage(),
      style: AppDesignStyle.material,
      initialUsers: const ['用户A', '用户B', '用户C'],
    );

    final firstTile = find.byKey(const ValueKey('block-user-用户A'));
    final middleTile = find.byKey(const ValueKey('block-user-用户B'));
    final lastTile = find.byKey(const ValueKey('block-user-用户C'));

    Material segmentOf(Finder tile) => tester.widget<Material>(
      find.ancestor(of: tile, matching: find.byType(Material)).first,
    );

    final colorScheme = Theme.of(tester.element(firstTile)).colorScheme;
    final firstShape = segmentOf(firstTile).shape as RoundedRectangleBorder;
    final middleShape = segmentOf(middleTile).shape as RoundedRectangleBorder;
    final lastShape = segmentOf(lastTile).shape as RoundedRectangleBorder;

    expect(segmentOf(firstTile).color, colorScheme.surfaceContainer);
    expect(
      firstShape.borderRadius,
      const BorderRadius.vertical(
        top: Radius.circular(Dimen.radiusL),
        bottom: Radius.circular(Dimen.radiusXS),
      ),
    );
    expect(
      middleShape.borderRadius,
      const BorderRadius.vertical(
        top: Radius.circular(Dimen.radiusXS),
        bottom: Radius.circular(Dimen.radiusXS),
      ),
    );
    expect(
      lastShape.borderRadius,
      const BorderRadius.vertical(
        top: Radius.circular(Dimen.radiusXS),
        bottom: Radius.circular(Dimen.radiusL),
      ),
    );

    await _pump(
      tester,
      const BlocklistUsersPage(),
      style: AppDesignStyle.apple,
      initialUsers: const ['用户A', '用户B'],
    );
    final appleTile = find.byKey(const ValueKey('block-user-用户A'));
    final appleMaterial = tester.widget<Material>(
      find.ancestor(of: appleTile, matching: find.byType(Material)).first,
    );
    expect(appleMaterial.shape, isNull);
  });
}
