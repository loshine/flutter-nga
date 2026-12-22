import 'package:flutter_test/flutter_test.dart';

import '../../test_utils/widget_test_helpers.dart';

void main() {
  testWidgets('tapping a content image opens the photo preview', (
    tester,
  ) async {
    const url = 'https://img.nga.178.com/attachments/中文 a.jpg?x=1&y=2';
    final preview = await pumpHtmlWithPreviewRoute(
      tester,
      "<img src='$url' />",
    );

    expect(imagePreviewTargets, findsOneWidget);
    await tester.tap(imagePreviewTargets);
    await tester.pumpAndSettle();

    expect(preview()?.uri.queryParameters['url'], url);
  });

  testWidgets('emoticons are not previewable', (tester) async {
    await pumpHtmlWithPreviewRoute(
      tester,
      "前<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png' "
      "height='32' descent='4'></nga_emoticon>后",
    );

    expect(imagePreviewTargets, findsNothing);
  });

  testWidgets('images inside links keep the link behavior', (tester) async {
    await pumpHtmlWithPreviewRoute(
      tester,
      "<a href='https://example.com'>"
      "<img src='https://img.nga.178.com/attachments/a.jpg' /></a>",
    );

    expect(imagePreviewTargets, findsNothing);
  });
}
