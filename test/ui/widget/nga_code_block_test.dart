import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/widget_test_helpers.dart';

Future<void> _pumpUbb(
  WidgetTester tester,
  String ubb, {
  ThemeData? theme,
  double textScale = 1,
  double width = 360,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: ToastificationWrapper(
        child: MaterialApp(
          theme: theme ?? ThemeBuilder.buildLightTheme(Colors.brown),
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: NgaHtml(NgaContentParser.parse(ubb)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _code(String text) => find.textContaining(text, findRichText: true);

/// 代码所在的横向滚动视图。
ScrollPosition _codeScroll(WidgetTester tester, String text) =>
    Scrollable.of(tester.element(_code(text))).position;

void main() {
  for (final (open, label) in [
    ('[code]', '代码'),
    ('[code=lua]', 'Lua'),
    ('[code=js]', 'JavaScript'),
    ('[code=py]', 'Python'),
    ('[code=toml]', 'toml'),
  ]) {
    testWidgets('$open is labelled $label', (tester) async {
      await _pumpUbb(tester, '${open}x = 1[/code]');

      expect(find.text(label), findsOneWidget);
      expect(_code('x = 1'), findsOneWidget);
    });
  }

  testWidgets('copies the original code', (tester) async {
    final copied = <String?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String?);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pumpUbb(
      tester,
      '前[code=java]<br/>List&lt;String&gt; a;<br/><br/>'
      '  // [b]x[/b] &amp;amp;<br/>[/code]后',
    );

    await tester.tap(find.text('复制'));
    await tester.pump();

    expect(copied, ['List<String> a;\n\n  // [b]x[/b] &amp;']);
    await settleFrames(tester, frames: 5);
    expect(find.text('已复制代码'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('long lines scroll sideways with a visible scrollbar', (
    tester,
  ) async {
    await _pumpUbb(tester, '[code]${'long ' * 40}<br/>end[/code]');
    await tester.pumpAndSettle();

    final position = _codeScroll(tester, 'end');
    expect(position.axis, Axis.horizontal);
    expect(position.maxScrollExtent, greaterThan(0));
    final scrollbar = tester.widget<RawScrollbar>(
      find.ancestor(of: _code('end'), matching: find.byType(RawScrollbar)),
    );
    expect(scrollbar.thumbVisibility, isTrue);

    // 标题栏不随代码滚动。
    final copy = tester.getTopLeft(find.text('复制'));
    await tester.dragFrom(
      tester.getTopLeft(_code('end')) + const Offset(200, 10),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(tester.getTopLeft(find.text('复制')), copy);
  });

  testWidgets('select all leaves out the header', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionArea(
            onSelectionChanged: (value) => selected = value?.plainText,
            child: NgaHtml(NgaContentParser.parse('[code=lua]print(1)[/code]')),
          ),
        ),
      ),
    );
    await tester.pump();

    tester
        .state<SelectionAreaState>(find.byType(SelectionArea))
        .selectableRegion
        .selectAll();
    await tester.pump();

    expect(selected, 'print(1)');
  });

  for (final (name, theme) in [
    ('Material light', ThemeBuilder.buildLightTheme(Colors.brown)),
    ('Material dark', ThemeBuilder.buildDarkTheme(Colors.brown)),
    (
      'Apple',
      ThemeBuilder.buildLightTheme(Colors.brown)
          .copyWith(platform: TargetPlatform.iOS),
    ),
  ]) {
    testWidgets('nested blocks fit at a large text size in $name', (
      tester,
    ) async {
      for (final ubb in [
        '[quote]引用[code=javascript]${'x ' * 60}[/code][/quote]',
        '[table][tr][td]左[/td][td][code=lua]${'x ' * 60}[/code][/td][/tr]'
            '[/table]',
        '[list][*][code]短[/code][/list]',
      ]) {
        await _pumpUbb(tester, ubb, theme: theme, textScale: 2, width: 300);
        expect(tester.takeException(), isNull, reason: ubb);
        expect(find.text('复制'), findsOneWidget, reason: ubb);
      }

      await _pumpUbb(
        tester,
        '[collapse=剧透][code]折叠里的代码[/code][/collapse]',
        theme: theme,
        textScale: 2,
        width: 300,
      );
      await tester.tap(find.text('剧透'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
