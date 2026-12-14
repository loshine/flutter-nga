import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/utils/app_toast.dart';

void main() {
  Future<void> cleanUp(WidgetTester tester) async {
    AppToast.dismissAll();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Widget buildApp({Widget? home}) {
    return MaterialApp(
      builder: AppToast.builder,
      home: home ?? const Scaffold(),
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
      await cleanUp(tester);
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
      await cleanUp(tester);
    }
  });

  testWidgets('auto-closes after default duration', (tester) async {
    await tester.pumpWidget(buildApp());

    AppToast.info('短暂提示');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('短暂提示'), findsOneWidget);

    await tester.pump(AppToast.defaultDuration);
    await tester.pumpAndSettle();
    expect(find.text('短暂提示'), findsNothing);
  });

  testWidgets('can be closed manually via close button', (tester) async {
    await tester.pumpWidget(buildApp());

    AppToast.success('点叉关闭');
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('点叉关闭'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('关闭提示'));
    await tester.pumpAndSettle();
    expect(find.text('点叉关闭'), findsNothing);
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
      await cleanUp(tester);
    }
  });

  testWidgets('safely ignores toast calls when host is not mounted', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    expect(() => AppToast.info('无宿主提示'), returnsNormally);
    await tester.pump();
    expect(find.text('无宿主提示'), findsNothing);
  });
}
