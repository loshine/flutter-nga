import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/page/settings/interface_settings_page.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/theme_builder.dart';
import 'package:flutter_nga/utils/time_display.dart';

import '../../../test_utils/preferences.dart';

void main() {
  Future<void> pumpSettingsPage(
    WidgetTester tester, {
    ProviderContainer? container,
  }) async {
    final app = MaterialApp(
      theme: ThemeBuilder.buildLightTheme(Colors.brown),
      home: const InterfaceSettingsPage(),
    );
    await tester.pumpWidget(
      container != null
          ? UncontrolledProviderScope(container: container, child: app)
          : ProviderScope(child: app),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('界面设置页提供实时排版预览并随滑块变化', (tester) async {
    setUpTestPreferences();

    await pumpSettingsPage(tester);

    expect(find.text('实时预览'), findsOneWidget);
    final titleFinder = find.text('[讨论] 艾泽拉斯国家地理排版效果预览标题');
    expect(titleFinder, findsOneWidget);
    expect(
      tester.widget<Text>(titleFinder).style?.fontSize,
      closeTo(Dimen.titleMedium, 0.01),
    );

    final firstSlider = find.byType(Slider).first;
    await tester.drag(firstSlider, const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(titleFinder).style?.fontSize,
      greaterThan(Dimen.titleMedium),
    );
  });

  testWidgets('帖子详情设置开关持久化并恢复状态', (tester) async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpSettingsPage(tester, container: container);

    expect(
      container.read(interfaceSettingsProvider).replyBottomActionsEnabled,
      isTrue,
    );
    expect(
      container
          .read(interfaceSettingsProvider)
          .usernameInitialBackgroundEnabled,
      isTrue,
    );
    expect(
      container.read(interfaceSettingsProvider).swipePageTurnEnabled,
      isFalse,
    );
    expect(
      container.read(interfaceSettingsProvider).pullUpAutoNextPage,
      isTrue,
    );
    expect(container.read(interfaceSettingsProvider).showSignature, isFalse);

    for (final label in const [
      '楼层底栏快捷操作',
      '用户名首字彩色背景',
      '显示用户签名',
      '左右滑动翻页',
      '上拉自动翻页',
    ]) {
      await tester.scrollUntilVisible(find.text(label), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    expect(
      container.read(interfaceSettingsProvider).replyBottomActionsEnabled,
      isFalse,
    );
    expect(
      container
          .read(interfaceSettingsProvider)
          .usernameInitialBackgroundEnabled,
      isFalse,
    );
    expect(
      container.read(interfaceSettingsProvider).swipePageTurnEnabled,
      isTrue,
    );
    expect(
      container.read(interfaceSettingsProvider).pullUpAutoNextPage,
      isFalse,
    );
    expect(container.read(interfaceSettingsProvider).showSignature, isTrue);

    // 新建容器模拟冷启动，确认从 SharedPreferencesWithCache 恢复。
    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    await fresh.read(interfaceSettingsProvider.notifier).init();
    expect(
      fresh.read(interfaceSettingsProvider).replyBottomActionsEnabled,
      isFalse,
    );
    expect(
      fresh.read(interfaceSettingsProvider).usernameInitialBackgroundEnabled,
      isFalse,
    );
    expect(fresh.read(interfaceSettingsProvider).swipePageTurnEnabled, isTrue);
    expect(fresh.read(interfaceSettingsProvider).pullUpAutoNextPage, isFalse);
    expect(fresh.read(interfaceSettingsProvider).showSignature, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('回复打开方式设置持久化并可通过 ensureInitialized 恢复', (tester) async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpSettingsPage(tester, container: container);

    expect(
      container.read(interfaceSettingsProvider).replyOpenMode,
      ReplyOpenMode.locateInTopic,
    );

    final replyModeTile = find.byKey(const ValueKey('setting_reply_open_mode'));
    await tester.scrollUntilVisible(replyModeTile, 200);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: replyModeTile, matching: find.text('定位原帖')),
      findsOneWidget,
    );

    await tester.tap(replyModeTile);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('单条回复'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(M3SelectionSheet), findsNothing);
    expect(
      find.descendant(of: replyModeTile, matching: find.text('单条回复')),
      findsOneWidget,
    );

    expect(
      container.read(interfaceSettingsProvider).replyOpenMode,
      ReplyOpenMode.singleReply,
    );

    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    await fresh.read(interfaceSettingsProvider.notifier).ensureInitialized();
    expect(
      fresh.read(interfaceSettingsProvider).replyOpenMode,
      ReplyOpenMode.singleReply,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('书签打开方式与断点续读策略默认正确并支持持久化恢复', (tester) async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpSettingsPage(tester, container: container);

    expect(
      container.read(interfaceSettingsProvider).bookmarkOpenMode,
      ReplyOpenMode.singleReply,
    );
    expect(
      container.read(interfaceSettingsProvider).readingResumeMode,
      ReadingResumeMode.prompt,
    );

    final bookmarkModeTile = find.byKey(
      const ValueKey('setting_bookmark_open_mode'),
    );
    await tester.scrollUntilVisible(bookmarkModeTile, 200);
    await tester.pumpAndSettle();

    await tester.tap(bookmarkModeTile);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('定位原帖'),
      ),
    );
    await tester.pumpAndSettle();

    final resumeModeTile = find.byKey(
      const ValueKey('setting_reading_resume_mode'),
    );
    await tester.scrollUntilVisible(resumeModeTile, 200);
    await tester.pumpAndSettle();

    await tester.tap(resumeModeTile);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('自动跳转'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(interfaceSettingsProvider).bookmarkOpenMode,
      ReplyOpenMode.locateInTopic,
    );
    expect(
      container.read(interfaceSettingsProvider).readingResumeMode,
      ReadingResumeMode.auto,
    );

    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    await fresh.read(interfaceSettingsProvider.notifier).ensureInitialized();
    expect(
      fresh.read(interfaceSettingsProvider).bookmarkOpenMode,
      ReplyOpenMode.locateInTopic,
    );
    expect(
      fresh.read(interfaceSettingsProvider).readingResumeMode,
      ReadingResumeMode.auto,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('macOS 桌面端隐藏左右滑动翻页开关', (tester) async {
    setUpTestPreferences();

    await pumpSettingsPage(tester);

    await tester.scrollUntilVisible(find.text('上拉自动翻页'), 200);
    await tester.pumpAndSettle();
    expect(find.text('楼层底栏快捷操作'), findsOneWidget);
    expect(find.text('左右滑动翻页'), findsNothing);
    expect(find.text('上拉自动翻页'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('时间显示设置（社交/全部、格式、当年显示年份）持久化并恢复', (tester) async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpSettingsPage(tester, container: container);

    expect(
      container.read(interfaceSettingsProvider).timeDisplayConfig,
      TimeDisplayConfig.defaults,
    );

    await tester.scrollUntilVisible(find.text('当年显示年份'), 200);
    await tester.pumpAndSettle();

    // 切换为「全部显示」
    final timeModeTile = find.byKey(
      const ValueKey('setting_time_display_mode'),
    );
    await tester.ensureVisible(timeModeTile);
    await tester.pumpAndSettle();
    await tester.tap(timeModeTile);
    await tester.pumpAndSettle();
    expect(find.text('时间显示方式'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('全部显示'),
      ),
    );
    await tester.pumpAndSettle();
    // 开启「当年显示年份」
    await tester.tap(find.text('当年显示年份'));
    await tester.pumpAndSettle();
    // 打开「时间格式」弹窗选择「中文 + 时分」
    await tester.tap(find.text('时间格式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文 + 时分'));
    await tester.pumpAndSettle();

    const expected = TimeDisplayConfig(
      mode: TimeDisplayMode.absolute,
      pattern: TimeDisplayPattern.dateTimeCn,
      showCurrentYear: true,
    );
    expect(
      container.read(interfaceSettingsProvider).timeDisplayConfig,
      expected,
    );

    // 冷启动恢复验证
    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    await fresh.read(interfaceSettingsProvider.notifier).init();
    expect(fresh.read(interfaceSettingsProvider).timeDisplayConfig, expected);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('实时预览支持切换列表/详情并与楼层底栏设置联动', (tester) async {
    setUpTestPreferences();

    await pumpSettingsPage(tester);

    // 初始展示列表预览
    expect(find.byKey(const ValueKey('preview_list')), findsOneWidget);
    expect(find.byKey(const ValueKey('preview_detail')), findsNothing);

    // 手动切到详情预览
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview_detail')), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsNothing);

    // 切回列表预览后，点击下方「楼层底栏快捷操作」自动联动切回详情预览并变为经典样式
    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview_list')), findsOneWidget);

    await tester.scrollUntilVisible(find.text('楼层底栏快捷操作'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('楼层底栏快捷操作'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('preview_detail')), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsNothing);

    final previewBadge = find.descendant(
      of: find.byType(UsernameText),
      matching: find.byType(Container),
    );
    expect(previewBadge, findsOneWidget);

    await tester.scrollUntilVisible(find.text('用户名首字彩色背景'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('用户名首字彩色背景'));
    await tester.pumpAndSettle();
    expect(previewBadge, findsNothing);

    await tester.tap(find.text('用户名首字彩色背景'));
    await tester.pumpAndSettle();
    expect(previewBadge, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Material 窄屏下选择项右侧展示当前值并弹出 BottomSheet，且槽位编辑按钮保持 48dp 热区', (
    tester,
  ) async {
    setUpTestPreferences();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await pumpSettingsPage(tester);

    final rowCountTile = find.byKey(
      const ValueKey('setting_topic_meta_row_count'),
    );
    await tester.scrollUntilVisible(rowCountTile, 200);
    await tester.pumpAndSettle();

    expect(find.byType(SegmentedButton<TopicMetaRowCount>), findsNothing);
    final titleRect = tester.getRect(find.text('卡片显示行数'));
    final valueFinder = find.descendant(
      of: rowCountTile,
      matching: find.text('两行'),
    );
    expect(valueFinder, findsOneWidget);
    final valueRect = tester.getRect(valueFinder);
    expect(valueRect.left, greaterThan(titleRect.right));

    // 点击卡片显示行数弹出 BottomSheet，可切换选项并自动关闭
    await tester.tap(rowCountTile);
    await tester.pumpAndSettle();
    expect(find.byType(M3SelectionSheet), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('三行'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(M3SelectionSheet), findsNothing);
    expect(
      find.descendant(of: rowCountTile, matching: find.text('三行')),
      findsOneWidget,
    );

    // 切回两行以验证「元信息左侧」槽位编辑按钮 48dp 最小触控热区
    await tester.tap(rowCountTile);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('两行'),
      ),
    );
    await tester.pumpAndSettle();

    // 打开槽位编辑表验证上移/下移/移除按钮维持 48dp 最小触控热区
    await tester.scrollUntilVisible(find.text('元信息左侧'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('元信息左侧'));
    await tester.pumpAndSettle();

    for (final tooltip in const ['上移发帖作者', '下移发帖作者', '移除发帖作者']) {
      final buttonFinder = find
          .ancestor(
            of: find.byTooltip(tooltip),
            matching: find.byType(IconButton),
          )
          .first;
      final button = tester.widget<IconButton>(buttonFinder);
      expect(button.visualDensity, isNull);
      final size = tester.getSize(buttonFinder);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('帖子列表标题粗细默认常规，可切换 Medium 并实时预览与持久化恢复', (tester) async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpSettingsPage(tester, container: container);

    expect(
      container.read(interfaceSettingsProvider).titleFontWeight,
      TopicTitleFontWeight.normal,
    );
    final previewTitleFinder = find.text('[讨论] 艾泽拉斯国家地理排版效果预览标题');
    expect(
      tester.widget<Text>(previewTitleFinder).style?.fontWeight,
      FontWeight.normal,
    );

    final weightSettingFinder = find.byKey(
      const ValueKey('setting_title_font_weight'),
    );
    await tester.scrollUntilVisible(weightSettingFinder, 200);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: weightSettingFinder, matching: find.text('常规')),
      findsOneWidget,
    );

    await tester.tap(weightSettingFinder);
    await tester.pumpAndSettle();
    expect(find.byType(M3SelectionSheet), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(M3SelectionSheet),
        matching: find.text('Medium'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(M3SelectionSheet), findsNothing);
    expect(
      find.descendant(of: weightSettingFinder, matching: find.text('Medium')),
      findsOneWidget,
    );

    expect(
      container.read(interfaceSettingsProvider).titleFontWeight,
      TopicTitleFontWeight.medium,
    );
    expect(
      tester.widget<Text>(previewTitleFinder).style?.fontWeight,
      FontWeight.w500,
    );

    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    await fresh.read(interfaceSettingsProvider.notifier).init();
    expect(
      fresh.read(interfaceSettingsProvider).titleFontWeight,
      TopicTitleFontWeight.medium,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
