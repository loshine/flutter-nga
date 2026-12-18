import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/attachment_widget.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  Future<void> pumpAttachmentWidget(
    WidgetTester tester, {
    required Future<XFile?> Function() picker,
    required AttachmentUploader uploader,
    required List<String> insertedTags,
    Size surfaceSize = const Size(390, 844),
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: Scaffold(
            body: SizedBox(
              height: 260,
              child: AttachmentWidget(
                fid: -7,
                callback: (startTag, endTag, hasEnd) {
                  insertedTags.add(startTag);
                },
                imagePickerOverride: picker,
                uploaderOverride: uploader,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'tapping uploaded image opens size BottomSheet and inserts chosen suffix',
    (tester) async {
      final inserted = <String>[];
      const uploadedUrl = 'mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg';

      await pumpAttachmentWidget(
        tester,
        picker: () async => XFile('/nonexistent/photo.jpg'),
        uploader: (_) async => {
          'url': uploadedUrl,
          'attachments': 'att_1',
          'attachments_check': 'chk_1',
          'thumb': 120,
        },
        insertedTags: inserted,
      );

      await tester.tap(find.byIcon(Icons.add_photo_alternate));
      await tester.pumpAndSettle();

      // 点击刚上传的附件格
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();

      expect(find.text('选择图片大小'), findsOneWidget);
      expect(find.text('完整大小'), findsOneWidget);
      expect(find.text('原图 · 690×320'), findsOneWidget);
      expect(find.text('640×?'), findsOneWidget);
      expect(find.text('320×240'), findsOneWidget);
      expect(find.text('130×97'), findsOneWidget);
      expect(find.text('60×45'), findsOneWidget);

      await tester.tap(find.text('640×?'));
      await tester.pumpAndSettle();

      expect(inserted, ['[img]./$uploadedUrl.medium.jpg[/img]']);
      expect(find.text('选择图片大小'), findsNothing);

      // 再次点击可选择另一档大小
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.tap(find.text('320×240'));
      await tester.pumpAndSettle();

      expect(inserted, [
        '[img]./$uploadedUrl.medium.jpg[/img]',
        '[img]./$uploadedUrl.thumb.jpg[/img]',
      ]);
    },
  );

  testWidgets(
    'falls back to filename thumb bitmask when response omits thumb',
    (tester) async {
      final inserted = <String>[];
      // T1k => 56 = 32 | 16 | 8 (无 640×?)
      const uploadedUrl = 'mon_202002/11/-7Q5-1fz0K10T1kS5g-2y.jpg';

      await pumpAttachmentWidget(
        tester,
        picker: () async => XFile('/nonexistent/photo.jpg'),
        uploader: (_) async => {
          'url': uploadedUrl,
          'attachments': 'att_2',
          'attachments_check': 'chk_2',
        },
        insertedTags: inserted,
      );

      await tester.tap(find.byIcon(Icons.add_photo_alternate));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();

      expect(find.text('选择图片大小'), findsOneWidget);
      expect(find.text('640×?'), findsNothing);
      expect(find.text('320×240'), findsOneWidget);

      await tester.tap(find.text('130×97'));
      await tester.pumpAndSettle();

      expect(inserted, ['[img]./$uploadedUrl.thumb_s.jpg[/img]']);
    },
  );

  testWidgets('inserts directly without BottomSheet when no thumbnails exist', (
    tester,
  ) async {
    final inserted = <String>[];
    const uploadedUrl = 'mon_202612/18/tiny.png';

    await pumpAttachmentWidget(
      tester,
      picker: () async => XFile('/nonexistent/tiny.png'),
      uploader: (_) async => {
        'url': uploadedUrl,
        'attachments': 'att_3',
        'attachments_check': 'chk_3',
        'thumb': 0,
      },
      insertedTags: inserted,
    );

    await tester.tap(find.byIcon(Icons.add_photo_alternate));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();

    expect(find.text('选择图片大小'), findsNothing);
    expect(inserted, ['[img]./$uploadedUrl[/img]']);
  });

  testWidgets('does not open sheet while upload is still in progress', (
    tester,
  ) async {
    final inserted = <String>[];
    final completer = Completer<Map<String, dynamic>>();

    await pumpAttachmentWidget(
      tester,
      picker: () async => XFile('/nonexistent/pending.jpg'),
      uploader: (_) => completer.future,
      insertedTags: inserted,
    );

    await tester.tap(find.byIcon(Icons.add_photo_alternate));
    await tester.pump();

    await tester.tap(find.byType(Image));
    await tester.pump();

    expect(find.text('选择图片大小'), findsNothing);
    expect(inserted, isEmpty);

    completer.complete({
      'url': 'mon_202612/18/done.jpg',
      'attachments': 'att_4',
      'attachments_check': 'chk_4',
      'thumb': 64,
    });
    await tester.pumpAndSettle();
  });
}
