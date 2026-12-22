import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/widget_test_helpers.dart';

final _theme = ThemeBuilder.buildLightTheme(Colors.brown);

Future<void> _pump(WidgetTester tester, String html) =>
    pumpContent(tester, NgaHtml(html), theme: _theme);

/// 包住 [text] 的各层引用块装饰，由外到内。
List<BoxDecoration> _quotesAround(WidgetTester tester, String text) => tester
    .widgetList<Container>(
      find.ancestor(
        of: find.text(text, findRichText: true),
        matching: find.byType(Container),
      ),
    )
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .where((d) => d.borderRadius != null)
    .toList()
    .reversed
    .toList();

Matcher _hasColor(Color color) => isA<BoxDecoration>().having(
  (d) => d.color?.toARGB32(),
  'color',
  color.toARGB32(),
);

void main() {
  final colorScheme = _theme.colorScheme;

  testWidgets('quote has rounded corners', (tester) async {
    await _pump(tester, NgaContentParser.parse('[quote]引用[/quote]'));

    final quote = _quotesAround(tester, '引用').single;
    expect(quote.borderRadius, BorderRadius.circular(Dimen.radiusS));
    expect(quote, _hasColor(colorScheme.surfaceContainerHigh));
  });

  testWidgets('nested quotes alternate colors with smaller corners', (
    tester,
  ) async {
    await _pump(
      tester,
      NgaContentParser.parse(
        '[quote]外[quote]中[quote]内[/quote][/quote][/quote]',
      ),
    );

    final quotes = _quotesAround(tester, '内');
    expect(quotes, [
      _hasColor(colorScheme.surfaceContainerHigh),
      _hasColor(colorScheme.surfaceContainerLow),
      _hasColor(colorScheme.surfaceContainerHigh),
    ]);
    expect(quotes.map((q) => q.borderRadius), [
      BorderRadius.circular(Dimen.radiusS),
      BorderRadius.circular(Dimen.radiusXS),
      BorderRadius.circular(Dimen.radiusXS),
    ]);
  });

  testWidgets('quote inside a reply card stands out from the card', (
    tester,
  ) async {
    await _pump(
      tester,
      "<nga_quote pid='1' tid='1' author='a'>"
      '<blockquote>引用</blockquote></nga_quote>',
    );

    expect(
      _quotesAround(tester, '引用').last,
      _hasColor(colorScheme.surfaceContainerLow),
    );
  });
}
