import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/app_toast.dart';

import '../test_utils/widget_test_helpers.dart';

void main() {
  Widget buildApp({
    Widget? home,
    AppDesignStyle style = AppDesignStyle.material,
  }) {
    return AppDesignStyleScope(
      style: style,
      nativeLiquidGlassSupported: false,
      macTitlebarInset: 0,
      child: ToastificationWrapper(
        config: const ToastificationConfig(
          themeMode: ToastificationThemeMode.followAppTheme,
          animationDuration: AppToast.defaultAnimationDuration,
          animationBuilder: AppToast.toastAnimationBuilder,
        ),
        child: MaterialApp(home: home ?? const Scaffold()),
      ),
    );
  }

  testWidgets('shows all semantic toast types without context', (tester) async {
    await tester.pumpWidget(buildApp());

    try {
      AppToast.success('成功消息');
      AppToast.error('错误消息');
      AppToast.warning('警告消息');
      AppToast.info('信息消息');
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('成功消息'), findsOneWidget);
      expect(find.text('错误消息'), findsOneWidget);
      expect(find.text('警告消息'), findsOneWidget);
      expect(find.text('信息消息'), findsOneWidget);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  test('uses top center on mobile platforms', () {
    expect(
      AppToast.alignmentForPlatform(TargetPlatform.android),
      Alignment.topCenter,
    );
    expect(
      AppToast.alignmentForPlatform(TargetPlatform.iOS),
      Alignment.topCenter,
    );
  });

  test('uses top right on desktop platforms', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      expect(AppToast.alignmentForPlatform(platform), Alignment.topRight);
    }
  });

  testWidgets('uses a fallback for null error messages', (tester) async {
    await tester.pumpWidget(buildApp());

    try {
      AppToast.error(null);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('操作失败'), findsOneWidget);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  testWidgets('auto-closes after default duration', (tester) async {
    await tester.pumpWidget(buildApp());

    try {
      AppToast.info('短暂提示');
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('短暂提示'), findsOneWidget);

      await tester.pump(AppToast.defaultDuration);
      await tester.pumpAndSettle();
      expect(find.text('短暂提示'), findsNothing);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  testWidgets('does not block taps on underlying page', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      buildApp(
        home: Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => tapped++,
              child: const Text('底层按钮'),
            ),
          ),
        ),
      ),
    );

    try {
      AppToast.info('顶部提示');
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.text('底层按钮'));
      await tester.pump();
      expect(tapped, 1);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  testWidgets('uses Material Spring transition only in Material style', (
    tester,
  ) async {
    await tester.pumpWidget(buildApp(style: AppDesignStyle.material));
    try {
      AppToast.info('M3E 弹簧提示');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(find.byKey(AppToast.springTransitionKey), findsOneWidget);
      expect(find.byType(DefaultToastificationTransition), findsNothing);
    } finally {
      await cleanUpToasts(tester);
    }

    await tester.pumpWidget(buildApp(style: AppDesignStyle.apple));
    try {
      AppToast.info('Apple 平滑提示');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      expect(find.byType(DefaultToastificationTransition), findsOneWidget);
      expect(find.byKey(AppToast.springTransitionKey), findsNothing);
    } finally {
      await cleanUpToasts(tester);
    }
  });
}
