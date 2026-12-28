import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/page/settings/interface_settings_page.dart';
import 'package:flutter_nga/ui/page/user_info/user_reply_list_item_widget.dart';
import 'package:flutter_nga/ui/widget/topic_history_list_item_widget.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';
import 'package:flutter_nga/ui/widget/topic_title_text.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/constant.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/theme_builder.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

import '../../test_utils/preferences.dart';
import '../../test_utils/widget_test_helpers.dart';

const _anonymousAuthor = '#anony_6b0df884c0e44bf854e195a52cbc3a0e';
const _anonymousReplier = '#anony_1234567890abcdef1234567890abcdef';
const _samplePostDateSec = 1765400000;
const _sampleLastPostSec = 1765548000;

Future<void> _pumpTopicItem(
  WidgetTester tester, {
  TopicCardMetaLayout layout = TopicCardMetaLayout.defaultTwoLine,
  String author = '非常非常长的发帖作者用户名测试截断效果',
  String? lastPoster = _anonymousReplier,
  String subject = '窄屏测试标题',
  int replies = 9999,
  int type = 0,
  TopicParent? parent,
  String? topicMisc,
  BlockMode? blockMode,
  AppDesignStyle style = AppDesignStyle.material,
  double width = 320,
  double titleScale = 1.0,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        interfaceSettingsProvider.overrideWith(
          () => FixedInterfaceSettingsNotifier(
            InterfaceSettingsState(
              topicCardMetaLayout: layout,
              titleSizeMultiple: titleScale,
            ),
          ),
        ),
      ],
      child: AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SizedBox(
                width: width,
                child: TopicListItemWidget(
                  blockMode: blockMode,
                  topic: Topic(
                    tid: 1,
                    fid: 10,
                    author: author,
                    lastPoster: lastPoster,
                    subject: subject,
                    postDate: _samplePostDateSec,
                    lastPost: _sampleLastPostSec,
                    replies: replies,
                    type: type,
                    parent: parent,
                    topicMisc: topicMisc,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('topic list displays the generated anonymous name', (
    tester,
  ) async {
    final displayName = name_utils.getShowName(_anonymousAuthor);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TopicListItemWidget(
              topic: const Topic(
                tid: 1,
                fid: 10,
                author: _anonymousAuthor,
                subject: '匿名帖子',
                lastPost: 0,
                replies: 0,
                type: 0,
              ),
            ),
          ),
        ),
      ),
    );

    expect(displayName, isNot(_anonymousAuthor));
    expect(find.text(displayName), findsOneWidget);
    expect(find.text(_anonymousAuthor), findsNothing);
  });

  testWidgets('topic history displays the generated anonymous name', (
    tester,
  ) async {
    final displayName = name_utils.getShowName(_anonymousAuthor);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TopicHistoryListItemWidget(
              topicHistory: TopicHistory(
                tid: 1,
                fid: 10,
                author: _anonymousAuthor,
                subject: '匿名帖子',
                type: 0,
              ),
            ),
          ),
        ),
      ),
    );

    expect(displayName, isNot(_anonymousAuthor));
    expect(find.text(displayName), findsOneWidget);
    expect(find.text(_anonymousAuthor), findsNothing);
  });

  testWidgets('draws the web `_FONT_U` flag as a strikethrough', (
    tester,
  ) async {
    await _pumpTopicItem(
      tester,
      subject: '删除线标题',
      type: TOPIC_MASK_TYPE_LOCK,
      parent: const TopicParent('子版块'),
      topicMisc: encodeTopicMiscRecords([
        (type: 1, value: TopicMiscStyle.strikethroughMask),
      ]),
    );

    expect(
      findRichTitleStyle(tester, '删除线标题')?.decoration,
      TextDecoration.lineThrough,
    );
    // 删除线不延伸到徽章和标签
    final root = tester
        .widget<RichText>(find.textContaining('删除线标题', findRichText: true))
        .text;
    final title = (root as TextSpan).children!.single as TextSpan;
    expect(title.children, hasLength(2));
    for (final span in title.children!) {
      expect(span.style?.decoration, TextDecoration.none);
    }
  });

  testWidgets('shows topic_misc tags after the title', (tester) async {
    final topicMisc = encodeTopicMiscRecords([
      (type: 1, value: TopicMiscTag.hiddenReply.mask | TopicMiscTag.live.mask),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TopicListItemWidget(
                  topic: Topic(
                    tid: 1,
                    fid: 10,
                    author: '作者',
                    subject: '主题列表',
                    lastPost: 0,
                    replies: 0,
                    type: 0,
                    topicMisc: topicMisc,
                  ),
                ),
                TopicHistoryListItemWidget(
                  topicHistory: TopicHistory(
                    tid: 1,
                    fid: 10,
                    author: '作者',
                    subject: '浏览历史',
                    type: 0,
                    topicMisc: topicMisc,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('主题列表 [全隐] [直播]', findRichText: true), findsOneWidget);
    expect(find.text('浏览历史 [全隐] [直播]', findRichText: true), findsOneWidget);
  });

  testWidgets('topic list item renders the block mode it is given', (
    tester,
  ) async {
    Future<void> pumpItem(BlockMode? mode) {
      return tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: TopicListItemWidget(
                topic: const Topic(
                  tid: 1,
                  fid: 10,
                  author: '作者',
                  subject: '被屏蔽的标题',
                  lastPost: 0,
                  replies: 0,
                  type: 0,
                ),
                blockMode: mode,
              ),
            ),
          ),
        ),
      );
    }

    await pumpItem(BlockMode.COLLAPSE);
    expect(find.text('折叠的屏蔽内容'), findsOneWidget);

    await pumpItem(BlockMode.GONE);
    expect(find.text('折叠的屏蔽内容'), findsNothing);
    expect(find.text('被屏蔽的标题', findRichText: true), findsNothing);

    await pumpItem(null);
    expect(find.text('被屏蔽的标题', findRichText: true), findsOneWidget);
  });

  testWidgets(
    'topic list defaults to classic two-line and supports custom slots',
    (tester) async {
      final displayReplier = name_utils.getShowName(_anonymousReplier);
      final formattedPostDate = code_utils.formatPostDate(
        _samplePostDateSec * 1000,
      );
      final formattedLastPost = code_utils.formatPostDate(
        _sampleLastPostSec * 1000,
      );

      // 默认两行经典样式：展示作者、回复数与最新回复时间，不展示最新回复人
      await _pumpTopicItem(tester);
      expect(find.text('非常非常长的发帖作者用户名测试截断效果'), findsOneWidget);
      expect(find.text('9999'), findsOneWidget);
      expect(find.text(formattedLastPost), findsOneWidget);
      expect(find.text(displayReplier), findsNothing);
      expect(tester.takeException(), isNull);

      // 三行默认预设（Material 320px 窄屏 + 1.5x 字号）：匿名最新回复人被还原且无溢出
      await _pumpTopicItem(
        tester,
        layout: TopicCardMetaLayout.defaultThreeLine,
        titleScale: 1.5,
      );
      expect(find.text(displayReplier), findsOneWidget);
      expect(find.text(_anonymousReplier), findsNothing);
      expect(find.text('9999'), findsOneWidget);
      expect(find.text(formattedLastPost), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 自定义 3 个元素按先后顺序组合排列：发帖时间 -> 最新回复人 -> 最新回复时间
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.threeLines,
          row1Left: [TopicMetaField.author],
          row1Right: [TopicMetaField.replies, TopicMetaField.postDate],
          row2Left: [
            TopicMetaField.postDate,
            TopicMetaField.lastPoster,
            TopicMetaField.lastPostTime,
          ],
          row2Right: [],
        ),
        lastPoster: '回复者小王',
        width: 400,
      );
      expect(find.text(formattedPostDate), findsNWidgets(2));
      expect(find.text('回复者小王'), findsOneWidget);
      expect(find.text(formattedLastPost), findsOneWidget);
      // 验证第 3 行内元素按配置顺序从左到右排列
      final postDateX = tester.getTopLeft(find.text(formattedPostDate).last).dx;
      final replierX = tester.getTopLeft(find.text('回复者小王')).dx;
      final lastPostX = tester.getTopLeft(find.text(formattedLastPost)).dx;
      expect(postDateX, lessThan(replierX));
      expect(replierX, lessThan(lastPostX));
      expect(tester.takeException(), isNull);

      // 同行双弹性文本（左作者 + 右最新回复人）在 320px 窄屏无溢出
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.twoLines,
          row1Left: [TopicMetaField.author],
          row1Right: [TopicMetaField.lastPoster],
        ),
        lastPoster: '非常非常长的最新回复人用户名用于测试同行双弹性截断',
        width: 320,
      );
      expect(find.text('非常非常长的最新回复人用户名用于测试同行双弹性截断'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Apple 风格（iOS 窄屏）三行多元素组合无溢出
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.threeLines,
          row1Left: [TopicMetaField.author],
          row1Right: [TopicMetaField.replies],
          row2Left: [],
          row2Right: [TopicMetaField.lastPoster, TopicMetaField.lastPostTime],
        ),
        lastPoster: '非常非常长的最新回复人用户名用于测试Apple窄屏省略截断',
        style: AppDesignStyle.apple,
        width: 320,
      );
      expect(find.text('非常非常长的最新回复人用户名用于测试Apple窄屏省略截断'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Apple 风格（macOS 紧凑列表）三行无溢出
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await _pumpTopicItem(
        tester,
        layout: TopicCardMetaLayout.defaultThreeLine,
        lastPoster: '桌面侧边栏长回复人用户名测试',
        style: AppDesignStyle.apple,
        width: 320,
      );
      expect(find.text('桌面侧边栏长回复人用户名测试'), findsOneWidget);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;

      // 涂抹屏蔽模式在多元素组合槽位下使用统一 DecoratedBox 遮挡最新回复人（不再依赖 TextStyle.backgroundColor）
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.threeLines,
          row1Left: [TopicMetaField.author],
          row1Right: [TopicMetaField.replies],
          row2Left: [],
          row2Right: [TopicMetaField.lastPoster, TopicMetaField.lastPostTime],
        ),
        lastPoster: '被涂抹的[ABC]回复人',
        blockMode: BlockMode.PAINT,
      );
      final replierFinder = find.text('被涂抹的[ABC]回复人');
      final replierText = tester.widget<Text>(replierFinder);
      expect(replierText.style?.color, Colors.transparent);
      expect(replierText.style?.backgroundColor, isNull);
      final replierMask = tester.widget<DecoratedBox>(
        find
            .ancestor(of: replierFinder, matching: find.byType(DecoratedBox))
            .first,
      );
      final replierDecoration = replierMask.decoration as BoxDecoration;
      expect(replierDecoration.color, isNotNull);
      expect(replierDecoration.borderRadius, BorderRadius.circular(2));

      // 涂抹屏蔽标题也移除 TextStyle.backgroundColor，交由按行合并遮罩统一绘制
      final titleStyle = findRichTitleStyle(tester, '窄屏测试标题');
      expect(titleStyle?.color, Colors.transparent);
      expect(titleStyle?.backgroundColor, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  test('mergePaintBlockLineRects merges mixed-font runs per visual line', () {
    final merged = mergePaintBlockLineRects(const [
      // 第一行：西文符号（[、]）与中文运行框上下边界不一致
      Rect.fromLTRB(0, 1, 6, 21),
      Rect.fromLTRB(6, 2, 70, 20),
      Rect.fromLTRB(70, 1, 76, 21),
      Rect.fromLTRB(76, 2, 240, 20),
      // 空框应被忽略
      Rect.fromLTRB(240, 2, 240, 20),
      // 第二行保持独立
      Rect.fromLTRB(0, 28, 100, 46),
    ]);

    expect(merged, const [
      Rect.fromLTRB(0, 1, 240, 21),
      Rect.fromLTRB(0, 28, 100, 46),
    ]);
  });

  testWidgets(
    'topic meta row avoids overflow and weights slots by field count',
    (tester) async {
      // 1. 单行满配 6 个控件（左右各 3 个）在 320px 窄屏（Material 与 Apple）均不溢出
      const crowdedLayout = TopicCardMetaLayout(
        rowCount: TopicMetaRowCount.twoLines,
        row1Left: [
          TopicMetaField.author,
          TopicMetaField.replies,
          TopicMetaField.postDate,
        ],
        row1Right: [
          TopicMetaField.lastPoster,
          TopicMetaField.replies,
          TopicMetaField.lastPostTime,
        ],
      );
      await _pumpTopicItem(
        tester,
        layout: crowdedLayout,
        author: '超级超级长的发帖作者名称用来压测窄屏防溢出',
        lastPoster: '超级超级长的最新回复人名称用来压测窄屏防溢出',
        subject: '防溢出与权重测试',
        replies: 12345,
        width: 320,
      );
      expect(tester.takeException(), isNull);

      await _pumpTopicItem(
        tester,
        layout: crowdedLayout,
        author: '超级超级长的发帖作者名称用来压测窄屏防溢出',
        lastPoster: '超级超级长的最新回复人名称用来压测窄屏防溢出',
        subject: '防溢出与权重测试',
        replies: 12345,
        width: 320,
        style: AppDesignStyle.apple,
      );
      expect(tester.takeException(), isNull);

      // 2. 纯固定宽多控件 + 200% 系统大字号 + 260px 极窄宽度不溢出
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.twoLines,
          row1Left: [
            TopicMetaField.replies,
            TopicMetaField.postDate,
            TopicMetaField.lastPostTime,
          ],
          row1Right: [
            TopicMetaField.replies,
            TopicMetaField.postDate,
            TopicMetaField.lastPostTime,
          ],
        ),
        author: '作者',
        lastPoster: '回复人',
        subject: '防溢出与权重测试',
        replies: 12345,
        width: 260,
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);

      // 3. 左右 1:3 控件数量加权：两槽都较长时，右槽（3 个控件）分配宽度明显大于左槽（1 个控件）
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.twoLines,
          row1Left: [TopicMetaField.author],
          row1Right: [
            TopicMetaField.lastPoster,
            TopicMetaField.replies,
            TopicMetaField.lastPostTime,
          ],
        ),
        author: '这是一个非常非常非常长的发帖作者名称',
        lastPoster: '这是一个非常非常非常长的最新回复人名称',
        subject: '防溢出与权重测试',
        replies: 12345,
        width: 320,
      );
      expect(tester.takeException(), isNull);
      final leftBox = tester.getRect(find.text('这是一个非常非常非常长的发帖作者名称'));
      final rightReplierBox = tester.getRect(find.text('这是一个非常非常非常长的最新回复人名称'));
      final rightTimeBox = tester.getRect(
        find.text(code_utils.formatPostDate(_sampleLastPostSec * 1000)),
      );
      final rightSpanWidth = rightTimeBox.right - rightReplierBox.left;
      expect(rightSpanWidth, greaterThan(leftBox.width));

      // 4. 富余宽度回流：左槽短作者 + 右槽超长回复人时，右槽可获得超过一半行宽而非硬性 50/50 截断
      await _pumpTopicItem(
        tester,
        layout: const TopicCardMetaLayout(
          rowCount: TopicMetaRowCount.twoLines,
          row1Left: [TopicMetaField.author],
          row1Right: [TopicMetaField.lastPoster],
        ),
        author: '甲',
        lastPoster: '非常非常长的最新回复人用户名用于验证富余回流超过一半宽度',
        subject: '防溢出与权重测试',
        replies: 12345,
        width: 320,
      );
      expect(tester.takeException(), isNull);
      final shortAuthorWidth = tester.getSize(find.text('甲')).width;
      final longReplierWidth = tester
          .getSize(find.text('非常非常长的最新回复人用户名用于验证富余回流超过一半宽度'))
          .width;
      expect(longReplierWidth, greaterThan(150));
      expect(longReplierWidth, greaterThan(shortAuthorWidth * 3));
    },
  );

  testWidgets('topic history renders multi-segment gold title in dark mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(
            colorSchemeSeed: Colors.brown,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: TopicHistoryListItemWidget(
              topicHistory: TopicHistory(
                tid: 2,
                fid: 10,
                author: '历史作者',
                subject: '金色历史标题',
                topicMisc: multiSegmentGoldMisc,
                type: 0,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final style = findRichTitleStyle(tester, '金色历史标题');
    expect(style?.color, TopicSubjectColor.orange.resolve(Brightness.dark));
    expect(style?.fontWeight, FontWeight.bold);
  });

  test('InterfaceSettingsNotifier persists custom card meta layout', () async {
    setUpTestPreferences();
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(interfaceSettingsProvider.notifier);
    await notifier.init();
    expect(
      container.read(interfaceSettingsProvider).topicCardMetaLayout,
      TopicCardMetaLayout.defaultTwoLine,
    );

    // 从默认两行切到三行，自动使用无重复的三行默认预设
    await notifier.setTopicMetaRowCount(TopicMetaRowCount.threeLines);
    expect(
      container.read(interfaceSettingsProvider).topicCardMetaLayout,
      TopicCardMetaLayout.defaultThreeLine,
    );

    // 切回两行自动还原默认两行
    await notifier.setTopicMetaRowCount(TopicMetaRowCount.twoLines);
    expect(
      container.read(interfaceSettingsProvider).topicCardMetaLayout,
      TopicCardMetaLayout.defaultTwoLine,
    );

    // 自定义多选（含去重、最多 3 个上限与留空持久化）
    await notifier.setTopicMetaRowCount(TopicMetaRowCount.threeLines);
    await notifier.setTopicMetaSlot(TopicMetaSlot.row2Left, const []);
    await notifier.setTopicMetaSlot(TopicMetaSlot.row2Right, const [
      TopicMetaField.lastPoster,
      TopicMetaField.lastPostTime,
      TopicMetaField.postDate,
      TopicMetaField.replies, // 超过上限会被截断
    ]);

    final prefs = await AppPreferences.instance();
    final savedRaw = prefs.getString(PrefsKeys.uiTopicCardMetaLayout);
    expect(savedRaw, isNotNull);
    expect(
      TopicCardMetaLayout.fromStorageString('{bad json'),
      TopicCardMetaLayout.defaultTwoLine,
    );

    final container2 = ProviderContainer();
    addTearDown(container2.dispose);
    await container2.read(interfaceSettingsProvider.notifier).init();
    final restored = container2
        .read(interfaceSettingsProvider)
        .topicCardMetaLayout;
    expect(restored.rowCount, TopicMetaRowCount.threeLines);
    expect(restored.row2Left, isEmpty);
    expect(restored.row2Right, const [
      TopicMetaField.lastPoster,
      TopicMetaField.lastPostTime,
      TopicMetaField.postDate,
    ]);

    await container2
        .read(interfaceSettingsProvider.notifier)
        .resetTopicCardMetaLayout();
    expect(
      container2.read(interfaceSettingsProvider).topicCardMetaLayout,
      TopicCardMetaLayout.defaultTwoLine,
    );
  });

  testWidgets(
    'InterfaceSettingsPage supports multi-select, reordering, max 3, and reset',
    (tester) async {
      setUpTestPreferences();
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: InterfaceSettingsPage())),
      );
      await tester.pumpAndSettle();

      // 滚动显示「帖子列表卡片」分组
      await tester.scrollUntilVisible(find.text('元信息右侧'), 200);
      await tester.pumpAndSettle();

      expect(find.text('元信息左侧'), findsOneWidget);
      expect(find.text('元信息右侧'), findsOneWidget);
      expect(find.text('第 3 行左侧'), findsNothing);
      expect(find.text('恢复默认布局'), findsNothing);

      // 切换到三行
      await tester.ensureVisible(find.text('卡片显示行数'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卡片显示行数'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三行'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('恢复默认布局'), 120);
      await tester.pumpAndSettle();

      expect(find.text('第 2 行左侧'), findsOneWidget);
      expect(find.text('第 3 行左侧'), findsOneWidget);
      expect(find.text('恢复默认布局'), findsOneWidget);

      // 打开「第 3 行左侧」编辑器（初始为 [最新回复人]），依次添加发帖时间、回复数至 3 个上限
      await tester.ensureVisible(find.text('第 3 行左侧'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第 3 行左侧'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '发帖时间'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, '回复数'));
      await tester.pumpAndSettle();

      // 达到 3/3 上限，剩余可添加项禁用
      expect(find.text('已达上限（每槽最多 3 个）'), findsOneWidget);
      final disabledChip = tester.widget<ActionChip>(
        find.widgetWithText(ActionChip, '发帖作者'),
      );
      expect(disabledChip.onPressed, isNull);

      // 把「发帖时间」上移到第 1 位，再移除「回复数」
      await tester.tap(find.byTooltip('上移发帖时间'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除回复数'));
      await tester.pumpAndSettle();

      // 关闭弹窗，检查槽位摘要顺序已变为「发帖时间 · 最新回复人」
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('发帖时间 · 最新回复人'), findsOneWidget);

      // 点击恢复默认布局回到两行
      await tester.ensureVisible(find.text('恢复默认布局'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复默认布局'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('元信息左侧'), -120);
      await tester.pumpAndSettle();
      expect(find.text('元信息左侧'), findsOneWidget);
      expect(find.text('恢复默认布局'), findsNothing);
    },
  );

  testWidgets('Material 双栏选中态使用内缩 16dp 实色 secondaryContainer 且分割线走主题色', (
    tester,
  ) async {
    final theme = ThemeData(useMaterial3: true, colorSchemeSeed: Colors.brown);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(
              children: [
                TopicListItemWidget(
                  selected: true,
                  topic: const Topic(
                    tid: 1,
                    fid: 10,
                    author: '作者',
                    subject: '选中帖子',
                    lastPost: 0,
                    replies: 1,
                    type: 0,
                  ),
                ),
                TopicListItemWidget(
                  selected: false,
                  topic: const Topic(
                    tid: 2,
                    fid: 10,
                    author: '作者',
                    subject: '未选中帖子',
                    lastPost: 0,
                    replies: 1,
                    type: 0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final selectedMaterial = tester.widget<Material>(
      find
          .ancestor(
            of: find.text('选中帖子', findRichText: true),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(selectedMaterial.color, theme.colorScheme.secondaryContainer);
    expect(selectedMaterial.borderRadius, BorderRadius.circular(16));

    final divider = tester.widget<Divider>(find.byType(Divider));
    expect(divider.color, isNull);
  });

  testWidgets(
    'TopicTitleText uses normal weight for regular titles and w700 for bold titles in Material and Apple styles',
    (tester) async {
      final materialTheme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: false,
      );
      final appleTheme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: true,
      );

      for (final (style, theme) in [
        (AppDesignStyle.material, materialTheme),
        (AppDesignStyle.apple, appleTheme),
      ]) {
        await tester.pumpWidget(
          AppDesignStyleScope(
            style: style,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    final resolved = Theme.of(context);
                    return Column(
                      children: [
                        TopicTitleText(
                          subject: '普通标题',
                          miscStyle: TopicMiscStyle.empty,
                          titleSizeMultiple: 1.0,
                          lineHeight: CustomLineHeight.NORMAL,
                          textTheme: resolved.textTheme,
                          colorScheme: resolved.colorScheme,
                        ),
                        TopicTitleText(
                          subject: '已读普通标题',
                          miscStyle: TopicMiscStyle.empty,
                          titleSizeMultiple: 1.0,
                          lineHeight: CustomLineHeight.NORMAL,
                          textTheme: resolved.textTheme,
                          colorScheme: resolved.colorScheme,
                          isRead: true,
                        ),
                        TopicTitleText(
                          subject: 'Medium 标题',
                          miscStyle: TopicMiscStyle.empty,
                          titleSizeMultiple: 1.0,
                          titleFontWeight: TopicTitleFontWeight.medium,
                          lineHeight: CustomLineHeight.NORMAL,
                          textTheme: resolved.textTheme,
                          colorScheme: resolved.colorScheme,
                        ),
                        TopicTitleText(
                          subject: '加粗标题',
                          miscStyle: const TopicMiscStyle(
                            bits: TopicMiscStyle.boldMask,
                          ),
                          titleSizeMultiple: 1.0,
                          lineHeight: CustomLineHeight.NORMAL,
                          textTheme: resolved.textTheme,
                          colorScheme: resolved.colorScheme,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          findRichTitleStyle(tester, '普通标题')?.fontWeight,
          FontWeight.normal,
          reason: '$style normal title',
        );
        expect(
          findRichTitleStyle(tester, '已读普通标题')?.fontWeight,
          FontWeight.normal,
          reason: '$style read title keeps normal weight',
        );
        expect(
          findRichTitleStyle(tester, 'Medium 标题')?.fontWeight,
          FontWeight.w500,
          reason: '$style medium title',
        );
        expect(
          findRichTitleStyle(tester, '加粗标题')?.fontWeight,
          FontWeight.w700,
          reason: '$style bold title',
        );
      }
    },
  );

  testWidgets(
    'TopicHistoryListItemWidget and UserReplyListItemWidget follow interface titleFontWeight setting',
    (tester) async {
      setUpTestPreferences();
      final materialTheme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: false,
      );
      final appleTheme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: true,
      );

      final history = TopicHistory(
        tid: 1001,
        fid: 7,
        subject: '历史记录普通标题',
        author: '作者A',
        type: 0,
        topicParentName: '',
      );
      final userReplyTopic = Topic(
        tid: 1002,
        fid: 7,
        subject: '用户回复帖子标题',
        author: '作者B',
        lastPost: _sampleLastPostSec,
        replies: 12,
        type: 0,
      );

      for (final (style, theme) in [
        (AppDesignStyle.material, materialTheme),
        (AppDesignStyle.apple, appleTheme),
      ]) {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: AppDesignStyleScope(
              style: style,
              nativeLiquidGlassSupported: false,
              macTitlebarInset: 0,
              child: MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: Column(
                    children: [
                      TopicHistoryListItemWidget(topicHistory: history),
                      UserReplyListItemWidget(topic: userReplyTopic),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        for (final weight in TopicTitleFontWeight.values) {
          await container
              .read(interfaceSettingsProvider.notifier)
              .setTitleFontWeight(weight);
          await tester.pump();

          expect(
            findRichTitleStyle(tester, '历史记录普通标题')?.fontWeight,
            weight.fontWeight,
            reason: '$style history title with $weight',
          );
          expect(
            findRichTitleStyle(tester, '用户回复帖子标题')?.fontWeight,
            weight.fontWeight,
            reason: '$style user reply title with $weight',
          );
        }
      }
    },
  );
}
