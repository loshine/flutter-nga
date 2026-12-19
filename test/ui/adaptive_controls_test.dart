import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoActivityIndicator,
        CupertinoAlertDialog,
        CupertinoSlider,
        CupertinoSlidingSegmentedControl,
        CupertinoSwitch;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_action_menu.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_scaffold.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_list_tile.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../test_utils/widget_test_helpers.dart';

Widget _wrapWithStyle(
  AppDesignStyle style,
  Widget child, {
  bool useAppTheme = false,
}) {
  final theme = useAppTheme
      ? ThemeBuilder.applyDesignStyle(
          ThemeBuilder.buildLightTheme(Colors.brown),
          isAppleStyle: style == AppDesignStyle.apple,
        )
      : null;
  return AppDesignStyleScope(
    style: style,
    nativeLiquidGlassSupported: false,
    macTitlebarInset: 0,
    child: MaterialApp(
      theme: theme,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('AppSwitch and AppSlider switch between Material and Cupertino', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.material,
        Column(
          children: [
            AppSwitch(value: true, onChanged: (_) {}),
            AppSlider(value: 1.5, min: 1, max: 2, onChanged: (_) {}),
          ],
        ),
      ),
    );
    expect(find.byType(Switch), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byType(CupertinoSwitch), findsNothing);
    expect(find.byType(CupertinoSlider), findsNothing);

    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.apple,
        Column(
          children: [
            AppSwitch(value: true, onChanged: (_) {}),
            AppSlider(value: 1.5, min: 1, max: 2, onChanged: (_) {}),
          ],
        ),
      ),
    );
    expect(find.byType(CupertinoSwitch), findsOneWidget);
    expect(find.byType(CupertinoSlider), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('AppSegmentedControl switches widget implementation by style', (
    tester,
  ) async {
    const segments = [
      AppSegment(value: 0, label: 'A'),
      AppSegment(value: 1, label: 'B'),
    ];
    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.material,
        AppSegmentedControl<int>(
          segments: segments,
          selected: 0,
          onChanged: (_) {},
        ),
      ),
    );
    expect(find.byType(SegmentedButton<int>), findsOneWidget);

    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.apple,
        AppSegmentedControl<int>(
          segments: segments,
          selected: 0,
          onChanged: (_) {},
        ),
      ),
    );
    expect(find.byType(CupertinoSlidingSegmentedControl<int>), findsOneWidget);
  });

  testWidgets('M3ConfirmDialog renders CupertinoAlertDialog in Apple style', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.apple,
        const M3ConfirmDialog(
          title: '确认退出',
          content: '是否退出当前账号？',
          destructive: true,
        ),
      ),
    );
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.text('确认退出'), findsOneWidget);
  });

  testWidgets('M3SettingsSwitchTile uses CupertinoSwitch in Apple style', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.apple,
        M3SettingsGroup(
          title: '开关组',
          children: [
            M3SettingsSwitchTile(
              icon: Icons.block,
              title: '开启屏蔽',
              value: true,
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    );
    expect(find.byType(CupertinoSwitch), findsOneWidget);
  });

  testWidgets(
    'AppActivityIndicator uses LoadingIndicator on Material standard size and CircularProgressIndicator on compact size',
    (tester) async {
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          const Center(child: AppActivityIndicator()),
          useAppTheme: true,
        ),
      );
      expect(find.byType(LoadingIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(CupertinoActivityIndicator), findsNothing);

      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          const Center(child: AppActivityIndicator(radius: 8, strokeWidth: 2)),
          useAppTheme: true,
        ),
      );
      final compactFinder = find.byType(CircularProgressIndicator);
      expect(compactFinder, findsOneWidget);
      expect(
        Theme.of(tester.element(compactFinder))
            .progressIndicatorTheme
            .circularTrackColor,
        isNull,
      );
      expect(find.byType(LoadingIndicator), findsNothing);
    },
  );

  testWidgets(
    'AppActivityIndicator keeps CupertinoActivityIndicator on Apple style',
    (tester) async {
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.apple,
          const Center(child: AppActivityIndicator()),
          useAppTheme: true,
        ),
      );
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(find.byType(LoadingIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'M3SettingsGroup uses M3E segmented radii and 2dp gaps on Material while keeping Inset Grouped on Apple',
    (tester) async {
      // 单条目 Material：四角 16dp，无 Divider
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          const M3SettingsGroup(
            title: '单项组',
            children: [M3SettingsTile(title: '唯一条目')],
          ),
          useAppTheme: true,
        ),
      );
      expect(find.byType(Divider), findsNothing);
      final singleMaterial = tester.widget<Material>(
        find.ancestor(
          of: find.byType(M3SettingsTile),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.shape is RoundedRectangleBorder,
          ),
        ),
      );
      final singleRadius =
          (singleMaterial.shape! as RoundedRectangleBorder).borderRadius;
      expect(
        singleRadius,
        const BorderRadius.vertical(
          top: Radius.circular(Dimen.radiusL),
          bottom: Radius.circular(Dimen.radiusL),
        ),
      );

      // 多条目 Material：16/4、4/4、4/16 + 2dp 间隙 + surfaceContainer，无 Divider
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          const M3SettingsGroup(
            title: '多项组',
            children: [
              M3SettingsTile(title: '首项'),
              M3SettingsTile(title: '中项'),
              M3SettingsTile(title: '末项'),
            ],
          ),
          useAppTheme: true,
        ),
      );
      final colorScheme = Theme.of(tester.element(find.byType(M3SettingsGroup)))
          .colorScheme;
      expect(find.byType(Divider), findsNothing);

      final segmentMaterials = tester
          .widgetList<Material>(
            find.descendant(
              of: find.byType(M3SettingsGroup),
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.shape is RoundedRectangleBorder,
              ),
            ),
          )
          .toList();
      expect(segmentMaterials, hasLength(3));
      for (final m in segmentMaterials) {
        expect(m.color, colorScheme.surfaceContainer);
      }
      expect(
        (segmentMaterials[0].shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(Dimen.radiusL),
          bottom: Radius.circular(Dimen.radiusXS),
        ),
      );
      expect(
        (segmentMaterials[1].shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(Dimen.radiusXS),
          bottom: Radius.circular(Dimen.radiusXS),
        ),
      );
      expect(
        (segmentMaterials[2].shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(
          top: Radius.circular(Dimen.radiusXS),
          bottom: Radius.circular(Dimen.radiusL),
        ),
      );

      // 校验条目间 2dp 间隙
      final firstRect = tester.getRect(find.byType(M3SettingsTile).at(0));
      final secondRect = tester.getRect(find.byType(M3SettingsTile).at(1));
      expect(secondRect.top - firstRect.bottom, closeTo(2.0, 0.01));

      // Apple 风格保持单卡片 Inset Grouped + Divider
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.apple,
          const M3SettingsGroup(
            title: 'Apple 组',
            children: [
              M3SettingsTile(title: '首项'),
              M3SettingsTile(title: '末项'),
            ],
          ),
          useAppTheme: true,
        ),
      );
      expect(find.byType(Divider), findsOneWidget);
    },
  );

  testWidgets(
    'ListStatusView uses softBurst secondaryContainer badge and emphasized title on Material only',
    (tester) async {
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          const ListStatusView(icon: Icons.inbox_outlined, message: '暂无内容'),
          useAppTheme: true,
        ),
      );
      final theme = Theme.of(tester.element(find.byType(ListStatusView)));
      final badgeContainer = tester.widget<Container>(
        find.descendant(
          of: find.byType(ListStatusView),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is ShapeDecoration,
          ),
        ),
      );
      final decoration = badgeContainer.decoration! as ShapeDecoration;
      expect(decoration.color, theme.colorScheme.secondaryContainer);
      expect(decoration.shape, isA<MaterialShapeBorder>());
      expect(
        (decoration.shape as MaterialShapeBorder).shape,
        MaterialShapes.softBurst,
      );
      final iconWidget = tester.widget<Icon>(
        find.descendant(
          of: find.byType(ListStatusView),
          matching: find.byType(Icon),
        ),
      );
      expect(iconWidget.color, theme.colorScheme.onSecondaryContainer);
      final titleWidget = tester.widget<Text>(find.text('暂无内容'));
      expect(
        titleWidget.style?.fontWeight,
        theme.textTheme.titleMediumEmphasized?.fontWeight,
      );

      // Apple 风格不使用 MaterialShapeBorder
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.apple,
          const ListStatusView(icon: Icons.inbox_outlined, message: '暂无内容'),
          useAppTheme: true,
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is ShapeDecoration &&
              (w.decoration! as ShapeDecoration).shape is MaterialShapeBorder,
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'M3ListTile selected title uses bodyLargeEmphasized on Material and AppScaffold loading FAB uses onPrimaryContainer',
    (tester) async {
      await tester.pumpWidget(
        _wrapWithStyle(
          AppDesignStyle.material,
          AppScaffold(
            title: const Text('测试'),
            primaryAction: AppPrimaryAction(
              tooltip: '提交',
              icon: const Icon(Icons.send),
              loading: true,
              onPressed: () {},
            ),
            body: const M3ListTile(title: '已选中条目', selected: true),
          ),
          useAppTheme: true,
        ),
      );

      final theme = Theme.of(tester.element(find.byType(M3ListTile)));
      final selectedText = tester.widget<Text>(find.text('已选中条目'));
      expect(
        selectedText.style?.fontWeight,
        theme.textTheme.bodyLargeEmphasized?.fontWeight,
      );

      final indicator = tester.widget<AppActivityIndicator>(
        find.descendant(
          of: find.byType(FloatingActionButton),
          matching: find.byType(AppActivityIndicator),
        ),
      );
      expect(indicator.radius, 10);
      expect(indicator.strokeWidth, 2);
      expect(indicator.color, theme.colorScheme.onPrimaryContainer);
    },
  );

  testWidgets('showAppActionMenu uses 48dp item height in Material style', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithStyle(
        AppDesignStyle.material,
        Builder(
          builder: (context) => FilledButton(
            onPressed: () => showAppActionMenu<String>(
              context: context,
              actions: const [
                AppMenuAction(value: 'copy', label: '复制', icon: Icons.copy),
              ],
            ),
            child: const Text('打开菜单'),
          ),
        ),
        useAppTheme: true,
      ),
    );

    await tester.tap(find.text('打开菜单'));
    await tester.pumpAndSettle();

    final item = tester.widget<PopupMenuItem<String>>(
      find.byType(PopupMenuItem<String>),
    );
    expect(item.height, 48);
  });

  testWidgets(
    'AppMoreMenuButton with icons wraps long labels without overflow at 360dp and 3x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? selected;
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 640),
              textScaler: TextScaler.linear(3.0),
            ),
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: false,
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topRight,
                  child: AppMoreMenuButton<String>(
                    tooltip: '楼层操作',
                    onSelected: (v) => selected = v,
                    actionsBuilder: () => const [
                      AppMenuAction(
                        value: 'copy_link',
                        label: '复制楼层链接',
                        icon: Icons.link_outlined,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('楼层操作'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('复制楼层链接'));
      await tester.pumpAndSettle();
      expect(selected, 'copy_link');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppBarScrollGate blocks scroll and metrics notifications when inactive',
    (tester) async {
      var active = false;
      var scrollCount = 0;
      var metricsCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              metricsCount++;
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (_) {
                scrollCount++;
                return false;
              },
              child: AppBarScrollGate(
                isActive: () => active,
                child: ListView.builder(
                  itemCount: 30,
                  itemBuilder: (_, i) =>
                      SizedBox(height: 60, child: Text('$i')),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(scrollCount, 0);
      expect(metricsCount, 0);

      active = true;
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(scrollCount, greaterThan(0));
    },
  );

  testWidgets(
    'AppToast Material uses >=44dp close button, onContainer icons, and high contrast colors',
    (tester) async {
      final highContrastTheme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildHighContrastLightTheme(Colors.brown),
        isAppleStyle: false,
        isHighContrast: true,
      );
      await tester.pumpWidget(
        AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MediaQuery(
            data: const MediaQueryData(highContrast: true),
            child: MaterialApp(
              theme: highContrastTheme,
              builder: AppToast.builder,
              home: const Scaffold(),
            ),
          ),
        ),
      );

      try {
        AppToast.info('信息');
        AppToast.error('错误');
        await tester.pump();
        await tester.pumpAndSettle();

        final closeSize = tester.getSize(find.bySemanticsLabel('关闭提示').first);
        expect(closeSize.width, greaterThanOrEqualTo(44));
        expect(closeSize.height, greaterThanOrEqualTo(44));

        final infoIcon = tester.widget<Icon>(find.byIcon(Icons.info_outline));
        expect(
          infoIcon.color,
          highContrastTheme.colorScheme.onPrimaryContainer,
        );

        final errorIcon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
        expect(errorIcon.color, highContrastTheme.colorScheme.onErrorContainer);
      } finally {
        await cleanUpToasts(tester);
      }
    },
  );
}
