import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/attachment_utils.dart';

void main() {
  group('attachment_utils', () {
    test('extractAttachmentExtension extracts lowercase extension safely', () {
      expect(extractAttachmentExtension('mon_202612/18/clip.MP3'), 'mp3');
      expect(
        extractAttachmentExtension(
          'https://img.nga.cn/attachments/mon_202612/18/demo.aac?filename=a.aac#t=1',
        ),
        'aac',
      );
      expect(extractAttachmentExtension('/path/to/no_ext'), '');
      expect(extractAttachmentExtension('archive.tar.gz'), 'gz');
      expect(extractAttachmentExtension(null), '');
    });

    test('resolveNgaAttachmentKind classifies image, audio, and file', () {
      expect(
        resolveNgaAttachmentKind(pathOrUrl: 'photo.JPG'),
        NgaAttachmentKind.image,
      );
      expect(
        resolveNgaAttachmentKind(pathOrUrl: 'voice.mp3'),
        NgaAttachmentKind.audio,
      );
      expect(
        resolveNgaAttachmentKind(pathOrUrl: 'sound.ogg'),
        NgaAttachmentKind.audio,
      );
      expect(
        resolveNgaAttachmentKind(pathOrUrl: 'report.zip'),
        NgaAttachmentKind.file,
      );
      expect(
        resolveNgaAttachmentKind(type: 'img', pathOrUrl: 'noext'),
        NgaAttachmentKind.image,
      );
      expect(
        resolveNgaAttachmentKind(type: 'audio', pathOrUrl: 'noext'),
        NgaAttachmentKind.audio,
      );
      expect(
        resolveNgaAttachmentKind(pathOrUrl: 'fake.png', isImgFlag: false),
        NgaAttachmentKind.file,
      );
    });

    test('encode/decode NGA attachment filename aligns with rawUrlEncode', () {
      expect(encodeNgaAttachmentFileName('test.mp3'), 'test%2emp3');
      expect(
        encodeNgaAttachmentFileName('语音 测试 01.aac'),
        '%E8%AF%AD%E9%9F%B3%20%E6%B5%8B%E8%AF%95%2001%2eaac',
      );
      expect(
        decodeNgaAttachmentFileName(encodeNgaAttachmentFileName('我的录音🎵.mp3')),
        '我的录音🎵.mp3',
      );
      expect(decodeNgaAttachmentFileName('%ZZinvalid'), '%ZZinvalid');
    });

    test('formatAttachmentSizeKb formats KB and MB', () {
      expect(formatAttachmentSizeKb(null), isNull);
      expect(formatAttachmentSizeKb(0), isNull);
      expect(formatAttachmentSizeKb(241), '241 KB');
      expect(formatAttachmentSizeKb(1536), '1.50 MB');
      expect(formatAttachmentSizeKb(12288), '12.0 MB');
    });

    test('mapNgaAttachUploadErrorCode maps known codes', () {
      expect(mapNgaAttachUploadErrorCode(6), '不支持的文件类型');
      expect(mapNgaAttachUploadErrorCode(9), '附件过大');
      expect(mapNgaAttachUploadErrorCode(13), '发帖数超过 5 方可上传附件');
      expect(mapNgaAttachUploadErrorCode(999), isNull);
    });

    test('buildNgaAttachTag and buildNgaAudioFlashTag normalize prefix', () {
      expect(
        buildNgaAttachTag('mon_202612/18/demo.zip'),
        '[attach]./mon_202612/18/demo.zip[/attach]',
      );
      expect(
        buildNgaAttachTag('./mon_202612/18/demo.zip'),
        '[attach]./mon_202612/18/demo.zip[/attach]',
      );
      expect(
        buildNgaAudioFlashTag('mon_202612/18/demo.mp3'),
        '[flash=audio]./mon_202612/18/demo.mp3[/flash]',
      );
      expect(
        buildNgaAudioFlashTag('./mon_202612/18/demo.mp3'),
        '[flash=audio]./mon_202612/18/demo.mp3[/flash]',
      );
    });

    test('resolveAttachmentDisplayName prioritizes server filename', () {
      expect(
        resolveAttachmentDisplayName(
          urlUtf8OrgName: '%E6%B5%8B%E8%AF%95%2emp3',
          name: '7nQ64-dom1Zo.mp3',
          attachUrl: 'mon_202612/18/7nQ64-dom1Zo.mp3',
        ),
        '7nQ64-dom1Zo.mp3',
      );
      expect(
        resolveAttachmentDisplayName(
          urlUtf8OrgName: '%E6%B5%8B%E8%AF%95%2ezip',
          attachUrl: 'mon_202612/18/7nQ64-5hkwK0.zip',
        ),
        '7nQ64-5hkwK0.zip',
      );
      expect(
        resolveAttachmentDisplayName(
          urlUtf8OrgName: '%E6%B5%8B%E8%AF%95%2emp3',
        ),
        '测试.mp3',
      );
    });
  });
}
