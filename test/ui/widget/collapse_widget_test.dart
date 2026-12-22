import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const longTitle = '很长的折叠标题需要换行显示才能看完整很长的折叠标题需要换行显示才能看完整';

  Future<void> pump(WidgetTester tester, String title, double scale) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: NgaHtml("<collapse title='$title'>内容</collapse>"),
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('header is vertically centered at text scale $scale', (
      tester,
    ) async {
      await pump(tester, 'fold', scale);
      final row = tester.getRect(find.byType(InkWell));
      expect(tester.getCenter(find.text('fold')).dy, closeTo(row.center.dy, 1));
      expect(
        tester.getCenter(find.byIcon(Icons.add)).dy,
        closeTo(row.center.dy, 1),
      );
    });

    testWidgets('badge stays on the first line at text scale $scale', (
      tester,
    ) async {
      await pump(tester, longTitle, scale);
      final title = tester.getRect(find.text(longTitle));
      final lineHeight = 14 * 1.4 * scale;
      expect(title.height, greaterThan(lineHeight * 1.5));
      expect(
        tester.getCenter(find.byIcon(Icons.add)).dy,
        closeTo(title.top + lineHeight / 2, 1),
      );
    });
  }
}
