import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/base_url_config.dart';
import 'package:flutter_nga/providers/settings/base_url_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/base_url_selection_dialog.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

class _FakeBaseUrlSettingsNotifier extends BaseUrlSettingsNotifier {
  _FakeBaseUrlSettingsNotifier({
    required this.isLoading,
    this.initialConfig = BaseUrlPresets.ngaOfficial,
  });

  final bool isLoading;
  final BaseUrlConfig initialConfig;
  final List<BaseUrlConfig> selected = [];

  @override
  BaseUrlSettingsState build() =>
      BaseUrlSettingsState(currentConfig: initialConfig, isLoading: isLoading);

  @override
  Future<void> setBaseUrlConfig(BaseUrlConfig config) async {
    selected.add(config);
    state = state.copyWith(currentConfig: config);
  }
}

Future<_FakeBaseUrlSettingsNotifier> _pumpDialog(
  WidgetTester tester, {
  bool isLoading = false,
  BaseUrlConfig initialConfig = BaseUrlPresets.ngaOfficial,
  AppDesignStyle style = AppDesignStyle.material,
}) async {
  final notifier = _FakeBaseUrlSettingsNotifier(
    isLoading: isLoading,
    initialConfig: initialConfig,
  );
  final theme = ThemeBuilder.applyDesignStyle(
    ThemeBuilder.buildLightTheme(Colors.brown),
    isAppleStyle: style == AppDesignStyle.apple,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [baseUrlSettingsProvider.overrideWith(() => notifier)],
      child: AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp(
          theme: theme,
          home: const Scaffold(body: BaseUrlSelectionDialog()),
        ),
      ),
    ),
  );
  return notifier;
}

void main() {
  testWidgets(
    'Material branch uses M3SelectionSheet and marks current config selected',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await _pumpDialog(tester);

        expect(find.byType(M3SelectionSheet), findsOneWidget);
        expect(find.byType(RadioListTile<BaseUrlConfig>), findsNothing);
        final tiles = tester
            .widgetList<M3SelectionOptionTile>(
              find.byType(M3SelectionOptionTile),
            )
            .toList();
        expect(tiles, hasLength(3));
        expect(tiles[0].title, BaseUrlPresets.ngaOfficial.name);
        expect(tiles[0].selected, isTrue);
        expect(tiles[1].selected, isFalse);
        expect(tiles[2].selected, isFalse);
        expect(
          tester.getSize(find.byType(M3SelectionOptionTile).first).height,
          greaterThanOrEqualTo(48),
        );

        // 读屏语义树暴露单选组、选中与勾选状态
        expect(
          tester.getSemantics(find.byType(M3SelectionOptionTile).at(0)),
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
            label:
                '${BaseUrlPresets.ngaOfficial.name}\n${BaseUrlPresets.ngaOfficial.url}',
          ),
        );
        expect(
          tester.getSemantics(find.byType(M3SelectionOptionTile).at(1)),
          matchesSemantics(
            isInMutuallyExclusiveGroup: true,
            hasCheckedState: true,
            isChecked: false,
            hasSelectedState: true,
            isSelected: false,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
            hasFocusAction: true,
            isFocusable: true,
            label:
                '${BaseUrlPresets.ngaBbs.name}\n${BaseUrlPresets.ngaBbs.url}',
          ),
        );
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets('tapping another option switches the base url', (tester) async {
    final notifier = await _pumpDialog(tester);

    await tester.tap(find.text(BaseUrlPresets.ngaBbs.name));
    await tester.pumpAndSettle();

    expect(notifier.selected, [BaseUrlPresets.ngaBbs]);
  });

  testWidgets('tapping the selected option does nothing', (tester) async {
    final notifier = await _pumpDialog(tester);

    await tester.tap(find.text(BaseUrlPresets.ngaOfficial.name));
    await tester.pumpAndSettle();

    expect(notifier.selected, isEmpty);
  });

  testWidgets('options are disabled while loading', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final notifier = await _pumpDialog(tester, isLoading: true);

      await tester.tap(
        find.text(BaseUrlPresets.ngaBbs.name),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();

      expect(notifier.selected, isEmpty);
      final tiles = tester.widgetList<M3SelectionOptionTile>(
        find.byType(M3SelectionOptionTile),
      );
      expect(tiles.every((t) => !t.enabled), isTrue);
      final disabledText = tester.widget<Text>(
        find.text(BaseUrlPresets.ngaBbs.name),
      );
      final colorScheme = Theme.of(
        tester.element(find.byType(BaseUrlSelectionDialog)),
      ).colorScheme;
      expect(
        disabledText.style?.color,
        colorScheme.onSurface.withValues(alpha: 0.38),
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
          isEnabled: false,
          label:
              '${BaseUrlPresets.ngaOfficial.name}\n${BaseUrlPresets.ngaOfficial.url}',
        ),
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'Apple branch uses M3SelectionDialogFrame instead of raw AlertDialog',
    (tester) async {
      final notifier = await _pumpDialog(tester, style: AppDesignStyle.apple);

      expect(find.byType(AppleSheetHeader), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(M3SelectionDialogFrame), findsOneWidget);

      await tester.tap(find.text(BaseUrlPresets.ngaBbs.name));
      await tester.pumpAndSettle();

      expect(notifier.selected, [BaseUrlPresets.ngaBbs]);
    },
  );

  testWidgets(
    'Material radio group moves focus on arrows without closing and commits on Space/Enter',
    (tester) async {
      final notifier = _FakeBaseUrlSettingsNotifier(
        isLoading: false,
        initialConfig: BaseUrlPresets.ngaOfficial,
      );
      final theme = ThemeBuilder.applyDesignStyle(
        ThemeBuilder.buildLightTheme(Colors.brown),
        isAppleStyle: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [baseUrlSettingsProvider.overrideWith(() => notifier)],
          child: AppDesignStyleScope(
            style: AppDesignStyle.material,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => BaseUrlSelectionDialog.show(context),
                    child: const Text('打开服务器选择'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开服务器选择'));
      await tester.pumpAndSettle();

      FocusNode tileFocusNode(int index) => tester
          .widget<InkWell>(
            find.descendant(
              of: find.byType(M3SelectionOptionTile).at(index),
              matching: find.byType(InkWell),
            ),
          )
          .focusNode!;

      // 按 Tab 进入单选组直接聚焦当前选中项（索引 0：ngaOfficial）
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(tileFocusNode(0).hasFocus, isTrue);

      // 连续按向下键可在未关闭面板的前提下依次移焦到第 2 项、第 3 项
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.byType(M3SelectionSheet), findsOneWidget);
      expect(notifier.selected, isEmpty);
      expect(tileFocusNode(1).hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.byType(M3SelectionSheet), findsOneWidget);
      expect(notifier.selected, isEmpty);
      expect(tileFocusNode(2).hasFocus, isTrue);

      // 再按 Tab 直接跳出单选组到「关闭」按钮，不遍历未选项
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(tileFocusNode(0).hasFocus, isFalse);
      expect(tileFocusNode(1).hasFocus, isFalse);
      expect(tileFocusNode(2).hasFocus, isFalse);

      // Shift+Tab 回到单选组仍聚焦当前选中项 ngaOfficial
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(tileFocusNode(0).hasFocus, isTrue);

      // 移焦到第 2 项后按 Space 提交选中并关闭面板
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tileFocusNode(1).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(notifier.selected, [BaseUrlPresets.ngaBbs]);
      expect(find.byType(M3SelectionSheet), findsNothing);
    },
  );
}
