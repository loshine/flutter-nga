import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/user_agent_settings_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/attachment_widget.dart';
import 'package:flutter_nga/ui/widget/block_mode_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/custom_forum_dialog.dart';
import 'package:flutter_nga/ui/widget/design_style_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/font_color_dialog.dart';
import 'package:flutter_nga/ui/widget/font_size_dialog.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/ui/widget/import_cookies_dialog.dart';
import 'package:flutter_nga/ui/widget/line_height_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/user_agent_selection_dialog.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/fake_upload_repository.dart';
import '../../test_utils/preferences.dart';

class _FakeFavouriteForumListNotifier extends FavouriteForumListNotifier {
  _FakeFavouriteForumListNotifier(this.completer);

  final Completer<bool> completer;

  @override
  Future<bool> add(int fid, String name, {int? iconId, int type = 0}) =>
      completer.future;
}

class _FakeUserAgentSettingsNotifier extends UserAgentSettingsNotifier {
  _FakeUserAgentSettingsNotifier();

  final List<UserAgentConfig> selected = [];

  @override
  UserAgentSettingsState build() => const UserAgentSettingsState(
    currentConfig: UserAgentPresets.auto,
    resolvedUserAgent: '',
    isLoading: false,
  );

  @override
  Future<void> setUserAgentConfig(UserAgentConfig config) async {
    selected.add(config);
  }
}

Widget _wrapApp(
  Widget child, {
  AppDesignStyle style = AppDesignStyle.material,
  List<Override> overrides = const [],
  MediaQueryData? mediaQuery,
}) {
  final theme = ThemeBuilder.applyDesignStyle(
    ThemeBuilder.buildLightTheme(Colors.brown),
    isAppleStyle: style == AppDesignStyle.apple,
  );
  Widget app = MaterialApp(
    theme: theme,
    home: Scaffold(body: child),
  );
  if (mediaQuery != null) {
    app = MediaQuery(data: mediaQuery, child: app);
  }
  return ProviderScope(
    overrides: overrides,
    child: AppDesignStyleScope(
      style: style,
      nativeLiquidGlassSupported: false,
      macTitlebarInset: 0,
      child: app,
    ),
  );
}

void main() {
  group('表单弹窗 Material 回归标准 Outlined 输入框', () {
    testWidgets(
      'CustomForumDialog Material 分支继承主题输入框，禁用提交指示器使用 onSurfaceVariant',
      (tester) async {
        final completer = Completer<bool>();
        await tester.pumpWidget(
          _wrapApp(
            const CustomForumDialog(),
            overrides: [
              favouriteForumListProvider.overrideWith(
                () => _FakeFavouriteForumListNotifier(completer),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final fields = tester.widgetList<TextField>(find.byType(TextField));
        for (final field in fields) {
          expect(field.decoration?.filled, isNull);
          expect(field.decoration?.fillColor, isNull);
          expect(field.decoration?.border, isNull);
          expect(field.decoration?.focusedBorder, isNull);
        }

        await tester.enterText(find.byType(TextField).first, '-7');
        await tester.enterText(find.byType(TextField).last, '大漩涡');
        await tester.tap(find.text('添加'));
        await tester.pump();

        final indicator = tester.widget<AppActivityIndicator>(
          find.byType(AppActivityIndicator),
        );
        final colorScheme = Theme.of(
          tester.element(find.byType(CustomForumDialog)),
        ).colorScheme;
        expect(indicator.color, colorScheme.onSurfaceVariant);

        completer.complete(false);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('ImportCookiesDialog Material 继承主题输入框，Apple 保留原填充圆角边框', (
      tester,
    ) async {
      final completer = Completer<void>();
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => ImportCookiesDialog(
                  cookiesCallback: (_) => completer.future,
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final materialField = tester.widget<TextField>(find.byType(TextField));
      expect(materialField.decoration?.filled, isNull);
      expect(materialField.decoration?.fillColor, isNull);
      expect(materialField.decoration?.border, isNull);

      await tester.enterText(find.byType(TextField), 'ngaPassportUid=1');
      await tester.tap(find.text('确定'));
      await tester.pump();

      final indicator = tester.widget<AppActivityIndicator>(
        find.byType(AppActivityIndicator),
      );
      final colorScheme = Theme.of(
        tester.element(find.byType(ImportCookiesDialog)),
      ).colorScheme;
      expect(indicator.color, colorScheme.onSurfaceVariant);

      completer.complete();
      await tester.pumpAndSettle();
      expect(find.byType(ImportCookiesDialog), findsNothing);

      await tester.pumpWidget(
        _wrapApp(
          ImportCookiesDialog(cookiesCallback: (_) {}),
          style: AppDesignStyle.apple,
        ),
      );
      await tester.pumpAndSettle();

      final appleField = tester.widget<TextField>(find.byType(TextField));
      expect(appleField.decoration?.filled, isTrue);
      expect(appleField.decoration?.border, isA<OutlineInputBorder>());
    });
  });

  group('选择类弹窗收口 M3E 体系', () {
    testWidgets(
      'UserAgentSelectionDialog Material 使用 M3SelectionSheet 且无 RadioListTile',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final notifier = _FakeUserAgentSettingsNotifier();
          await tester.pumpWidget(
            _wrapApp(
              const UserAgentSelectionDialog(),
              overrides: [
                userAgentSettingsProvider.overrideWith(() => notifier),
              ],
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(M3SelectionSheet), findsOneWidget);
          expect(find.byType(RadioListTile<UserAgentConfig>), findsNothing);
          expect(
            find.byType(M3SelectionOptionTile),
            findsNWidgets(UserAgentPresets.all.length),
          );
          expect(
            tester.getSemantics(find.byType(M3SelectionOptionTile).first),
            matchesSemantics(
              isInMutuallyExclusiveGroup: true,
              hasCheckedState: true,
              isChecked: true,
              hasSelectedState: true,
              isSelected: true,
              hasEnabledState: true,
              isEnabled: true,
              hasTapAction: true,
              hasFocusAction: true,
              isFocusable: true,
              label: '${UserAgentPresets.auto.name}\n根据当前设备自动选择',
            ),
          );

          await tester.tap(find.text(UserAgentPresets.desktop.name));
          await tester.pumpAndSettle();
          expect(notifier.selected, [UserAgentPresets.desktop]);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'BlockModeSelectionDialog 与 LineHeightSelectionDialog 使用 M3SelectionSheet',
      (tester) async {
        setUpTestPreferences();
        await tester.pumpWidget(_wrapApp(const BlockModeSelectionDialog()));
        await tester.pumpAndSettle();

        expect(find.byType(M3SelectionSheet), findsOneWidget);
        expect(
          find.byType(M3SelectionOptionTile),
          findsNWidgets(BlockMode.values.length),
        );
        expect(
          tester.getSize(find.byType(M3SelectionOptionTile).first).height,
          greaterThanOrEqualTo(48),
        );

        await tester.pumpWidget(_wrapApp(const LineHeightSelectionDialog()));
        await tester.pumpAndSettle();

        expect(find.byType(M3SelectionSheet), findsOneWidget);
        expect(find.byType(M3SelectionOptionTile), findsNWidgets(5));
        expect(
          tester.getSize(find.byType(M3SelectionOptionTile).first).height,
          greaterThanOrEqualTo(48),
        );
      },
    );

    testWidgets('DesignStyleSelectionDialog Material 使用 M3E 标题与选中字阶', (
      tester,
    ) async {
      setUpTestPreferences();
      await tester.pumpWidget(
        _wrapApp(const DesignStyleSelectionDialog(embedded: true)),
      );
      await tester.pumpAndSettle();

      final theme = Theme.of(
        tester.element(find.byType(DesignStyleSelectionDialog)),
      );
      final titleText = tester.widget<Text>(find.text('界面风格'));
      expect(
        titleText.style?.fontWeight,
        theme.textTheme.headlineSmallEmphasizedOrDefault?.fontWeight,
      );

      final selectedTileText = tester.widget<Text>(
        find.text(DesignStylePreference.auto.label),
      );
      expect(
        selectedTileText.style?.fontWeight,
        theme.textTheme.bodyLargeEmphasizedOrSemiBold?.fontWeight,
      );

      final semantics = tester.ensureSemantics();
      try {
        expect(
          tester.getSemantics(find.text(DesignStylePreference.auto.label)),
          matchesSemantics(
            isInMutuallyExclusiveGroup: true,
            hasCheckedState: true,
            isChecked: true,
            hasSelectedState: true,
            isSelected: true,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
            hasFocusAction: true,
            isFocusable: true,
            label: '${DesignStylePreference.auto.label}\n当前平台默认使用 Material You',
          ),
        );
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('FontColorDialog 与 FontSizeDialog Material 使用内缩圆角行且行高 ≥48dp', (
      tester,
    ) async {
      await tester.pumpWidget(_wrapApp(const FontColorDialog(embedded: true)));
      await tester.pumpAndSettle();

      final colorTheme = Theme.of(tester.element(find.byType(FontColorDialog)));
      expect(
        tester.widget<Text>(find.text('颜色')).style?.fontWeight,
        colorTheme.textTheme.headlineSmallEmphasizedOrDefault?.fontWeight,
      );
      final colorInkWell = find.byType(InkWell).first;
      expect(
        tester.widget<InkWell>(colorInkWell).borderRadius,
        BorderRadius.circular(Dimen.radiusM),
      );
      expect(tester.getSize(colorInkWell).height, greaterThanOrEqualTo(48));

      await tester.pumpWidget(_wrapApp(const FontSizeDialog(embedded: true)));
      await tester.pumpAndSettle();

      final sizeTheme = Theme.of(tester.element(find.byType(FontSizeDialog)));
      expect(
        tester.widget<Text>(find.text('字号')).style?.fontWeight,
        sizeTheme.textTheme.headlineSmallEmphasizedOrDefault?.fontWeight,
      );
      final sizeInkWell = find.byType(InkWell).first;
      expect(
        tester.widget<InkWell>(sizeInkWell).borderRadius,
        BorderRadius.circular(Dimen.radiusM),
      );
      expect(tester.getSize(sizeInkWell).height, greaterThanOrEqualTo(48));
    });
  });

  group('发帖底部面板 Material 视觉收口与 Edge-to-Edge 兼容', () {
    testWidgets(
      'FontStyleWidget Material 使用圆角 surfaceContainerLow 瓦片并保持底部 padding',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            const SizedBox(height: 240, child: FontStyleWidget()),
            mediaQuery: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(bottom: 24),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final grid = tester.widget<GridView>(find.byType(GridView));
        expect(grid.padding, const EdgeInsets.only(bottom: 24));

        final theme = Theme.of(tester.element(find.byType(FontStyleWidget)));
        final boldLabel = tester.widget<Text>(find.text('加粗'));
        expect(
          boldLabel.style?.fontSize,
          theme.textTheme.labelMedium?.fontSize,
        );

        final tileMaterial = tester.widget<Material>(
          find
              .ancestor(of: find.text('加粗'), matching: find.byType(Material))
              .first,
        );
        expect(tileMaterial.color, theme.colorScheme.surfaceContainerLow);
        expect(tileMaterial.borderRadius, BorderRadius.circular(Dimen.radiusM));
      },
    );

    testWidgets('AttachmentWidget Material 选择磁贴无边框且窄屏文件标签无溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final controller = AttachmentUploadController(
        readRepository: () => FakeUploadRepository(
          () async => {
            'url': 'mon_202612/18/very_long_archive.zip',
            'attachments': 'a',
            'attachments_check': 'c',
            'isImg': 0,
          },
        ),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            height: 240,
            child: AttachmentWidget(
              controller: controller,
              fid: -7,
              filePickerOverride: () async =>
                  XFile('/tmp/very_long_archive.zip'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pickerDecoratedBox = tester.widget<DecoratedBox>(
        find
            .ancestor(of: find.text('图片'), matching: find.byType(DecoratedBox))
            .first,
      );
      final decoration = pickerDecoratedBox.decoration as BoxDecoration;
      final theme = Theme.of(tester.element(find.byType(AttachmentWidget)));
      expect(decoration.color, theme.colorScheme.surfaceContainerHigh);
      expect(decoration.border, isNull);
      expect(decoration.borderRadius, BorderRadius.circular(Dimen.radiusM));

      await tester.tap(find.text('文件'));
      await tester.pumpAndSettle();

      final fileLabel = tester.widget<Text>(find.text('very_long_archive.zip'));
      expect(fileLabel.style?.fontSize, theme.textTheme.labelSmall?.fontSize);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LineHeightSelectionDialog 高度受限时方向键切选同步将聚焦项滚入可见区域', (
      tester,
    ) async {
      setUpTestPreferences();
      await tester.pumpWidget(
        _wrapApp(
          const SizedBox(
            width: 360,
            height: 242,
            child: LineHeightSelectionDialog(embedded: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scrollRect = tester.getRect(find.byType(SingleChildScrollView));
      final lastTileFinder = find.byType(M3SelectionOptionTile).last;
      expect(
        tester.getRect(lastTileFinder).bottom,
        greaterThan(scrollRect.bottom),
      );

      // 默认选中第 1 项（MEDIUM），Tab 直达第 1 项后连续按 3 次向下键选中并滚动到最后一项
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }

      final lastTile = tester.widget<M3SelectionOptionTile>(lastTileFinder);
      expect(lastTile.selected, isTrue);
      final lastRect = tester.getRect(lastTileFinder);
      expect(lastRect.bottom, lessThanOrEqualTo(scrollRect.bottom + 0.5));
      expect(lastRect.top, greaterThanOrEqualTo(scrollRect.top - 0.5));

      // 再次按下向下键回绕到第 0 项，应同步滚回顶部可见区域
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final firstTileFinder = find.byType(M3SelectionOptionTile).first;
      expect(
        tester.widget<M3SelectionOptionTile>(firstTileFinder).selected,
        isTrue,
      );
      final firstRect = tester.getRect(firstTileFinder);
      expect(firstRect.top, greaterThanOrEqualTo(scrollRect.top - 0.5));
      expect(firstRect.bottom, lessThanOrEqualTo(scrollRect.bottom + 0.5));
    });

    testWidgets('M3SelectionOptionTile 选中且禁用时容器退回 onSurface 12% 禁用底色', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          M3SelectionOptionTile(
            title: '当前收藏夹',
            selected: true,
            enabled: false,
            onTap: () {},
          ),
        ),
      );

      final tileMaterial = tester.widget<Material>(
        find.descendant(
          of: find.byType(M3SelectionOptionTile),
          matching: find.byType(Material),
        ),
      );
      final colorScheme = Theme.of(
        tester.element(find.byType(M3SelectionOptionTile)),
      ).colorScheme;
      expect(tileMaterial.color, colorScheme.onSurface.withValues(alpha: 0.12));
    });

    testWidgets('CustomForumDialog Apple 校验失败保持 10dp 错误边框且支持滚动防溢出', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(const CustomForumDialog(), style: AppDesignStyle.apple),
      );
      await tester.pumpAndSettle();

      final dialog = tester.widget<M3Dialog>(find.byType(M3Dialog));
      expect(dialog.scrollable, isTrue);

      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(find.text('请输入有效的版块 ID'), findsOneWidget);
      expect(find.text('请输入版块名称'), findsOneWidget);
      for (final field in tester.widgetList<TextField>(
        find.byType(TextField),
      )) {
        final errorBorder =
            field.decoration?.errorBorder as OutlineInputBorder?;
        final focusedErrorBorder =
            field.decoration?.focusedErrorBorder as OutlineInputBorder?;
        expect(errorBorder?.borderRadius, BorderRadius.circular(10));
        expect(focusedErrorBorder?.borderRadius, BorderRadius.circular(10));
      }
    });

    testWidgets(
      'M3ActionListTile Apple 分支包裹透明 Material 且 M3SettingsSwitchTile 保留语义合并',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            Column(
              children: [
                M3ActionListTile(
                  leading: const Icon(Icons.add),
                  label: '新建收藏夹',
                  onTap: () {},
                ),
                M3SegmentedCardItem(
                  index: 0,
                  count: 2,
                  child: M3SettingsSwitchTile(
                    title: '隐藏内容',
                    value: false,
                    onChanged: (_) {},
                  ),
                ),
              ],
            ),
            style: AppDesignStyle.apple,
          ),
        );

        final appleTileMaterial = tester.widget<Material>(
          find.descendant(
            of: find.byType(M3ActionListTile),
            matching: find.byType(Material),
          ),
        );
        expect(appleTileMaterial.type, MaterialType.transparency);

        expect(
          find.descendant(
            of: find.byType(M3SettingsSwitchTile),
            matching: find.byType(MergeSemantics),
          ),
          findsOneWidget,
        );

        final mergedListTileTheme = tester.widget<ListTileTheme>(
          find.descendant(
            of: find.byType(M3SegmentedCardItem),
            matching: find.byType(ListTileTheme),
          ),
        );
        expect(
          mergedListTileTheme.data.shape,
          RoundedRectangleBorder(
            borderRadius: M3SettingsGroup.segmentedItemBorderRadius(0, 2),
          ),
        );
      },
    );
  });
}
