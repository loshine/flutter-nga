import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/attachment_widget.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../test_utils/fake_upload_repository.dart';
import '../../test_utils/widget_test_helpers.dart';

void main() {
  Future<void> pumpAttachmentWidget(
    WidgetTester tester, {
    Future<XFile?> Function()? imagePicker,
    Future<XFile?> Function()? audioPicker,
    Future<XFile?> Function()? filePicker,
    required Future<Map<String, dynamic>> Function() uploader,
    required List<String> insertedTags,
    AppDesignStyle designStyle = AppDesignStyle.material,
    Size surfaceSize = const Size(390, 844),
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AttachmentUploadController(
      readRepository: () => FakeUploadRepository(uploader),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ToastificationWrapper(
        child: ProviderScope(
          child: AppDesignStyleScope(
            style: designStyle,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 0,
            child: MaterialApp(
              theme: ThemeBuilder.buildLightTheme(Colors.brown),
              home: Scaffold(
                body: SizedBox(
                  height: 260,
                  child: AttachmentWidget(
                    controller: controller,
                    fid: -7,
                    callback: (startTag, endTag, hasEnd) {
                      insertedTags.add(startTag);
                    },
                    imagePickerOverride: imagePicker,
                    audioPickerOverride: audioPicker,
                    filePickerOverride: filePicker,
                  ),
                ),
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
        imagePicker: () async => XFile('/nonexistent/photo.jpg'),
        uploader: () async => {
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
        imagePicker: () async => XFile('/nonexistent/photo.jpg'),
        uploader: () async => {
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
      imagePicker: () async => XFile('/nonexistent/tiny.png'),
      uploader: () async => {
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
      imagePicker: () async => XFile('/nonexistent/pending.jpg'),
      uploader: () => completer.future,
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
    await cleanUpToasts(tester);
  });

  testWidgets('uploads audio and lets user insert flash=audio or attach tag', (
    tester,
  ) async {
    final inserted = <String>[];
    const uploadedUrl = 'mon_202612/18/nga_audio_test.mp3';

    await pumpAttachmentWidget(
      tester,
      audioPicker: () async => XFile('/nonexistent/nga_audio_test.mp3'),
      uploader: () async => {
        'url': uploadedUrl,
        'attachments': 'att_audio',
        'attachments_check': 'chk_audio',
        'isImg': 0,
      },
      insertedTags: inserted,
    );

    await tester.tap(find.text('音频'));
    await tester.pumpAndSettle();

    expect(find.text('nga_audio_test.mp3'), findsOneWidget);
    expect(find.text('MP3'), findsOneWidget);

    await tester.tap(find.text('nga_audio_test.mp3'));
    await tester.pumpAndSettle();

    expect(find.text('插入音频'), findsOneWidget);
    await tester.tap(find.text('音频播放器'));
    await tester.pumpAndSettle();

    expect(inserted, ['[flash=audio]./$uploadedUrl[/flash]']);

    await tester.tap(find.text('nga_audio_test.mp3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('附件链接'));
    await tester.pumpAndSettle();

    expect(inserted, [
      '[flash=audio]./$uploadedUrl[/flash]',
      '[attach]./$uploadedUrl[/attach]',
    ]);
  });

  testWidgets('uploads generic file and inserts [attach] directly on tap', (
    tester,
  ) async {
    final inserted = <String>[];
    const uploadedUrl = 'mon_202612/18/logs.zip';

    await pumpAttachmentWidget(
      tester,
      filePicker: () async => XFile('/nonexistent/logs.zip'),
      uploader: () async => {
        'url': uploadedUrl,
        'attachments': 'att_zip',
        'attachments_check': 'chk_zip',
        'isImg': 0,
      },
      insertedTags: inserted,
    );

    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();

    expect(find.text('logs.zip'), findsOneWidget);
    expect(find.text('ZIP'), findsOneWidget);

    await tester.tap(find.text('logs.zip'));
    await tester.pumpAndSettle();

    expect(find.text('插入音频'), findsNothing);
    expect(inserted, ['[attach]./$uploadedUrl[/attach]']);
  });

  testWidgets('auto-detects audio chosen from generic file picker', (
    tester,
  ) async {
    final inserted = <String>[];
    const uploadedUrl = 'mon_202612/18/voice.aac';

    await pumpAttachmentWidget(
      tester,
      filePicker: () async => XFile('/nonexistent/voice.aac'),
      uploader: () async => {
        'url': uploadedUrl,
        'attachments': 'att_aac',
        'attachments_check': 'chk_aac',
        'isImg': 0,
      },
      insertedTags: inserted,
    );

    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('voice.aac'));
    await tester.pumpAndSettle();

    expect(find.text('插入音频'), findsOneWidget);
    await tester.tap(find.text('音频播放器'));
    await tester.pumpAndSettle();

    expect(inserted, ['[flash=audio]./$uploadedUrl[/flash]']);
  });

  testWidgets('renders all three picker entries in Apple style', (
    tester,
  ) async {
    await pumpAttachmentWidget(
      tester,
      designStyle: AppDesignStyle.apple,
      uploader: () async => const {},
      insertedTags: const [],
    );

    expect(find.byIcon(CupertinoIcons.photo_on_rectangle), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.music_note), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.doc), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('音频'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
  });
}
