import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/picture_utils.dart';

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

    test('isDirectVideoUrl recognizes direct video links and strips thumb', () {
      expect(
        isDirectVideoUrl(
          'https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4',
        ),
        isTrue,
      );
      expect(
        isDirectVideoUrl(
          'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4.org.jpg',
        ),
        isTrue,
      );
      expect(
        isDirectVideoUrl('https://example.com/clip.webm?token=1#t=2'),
        isTrue,
      );
      expect(
        isDirectVideoUrl(
          'https://player.bilibili.com/player.html?bvid=BV1WHag6DE77',
        ),
        isFalse,
      );
      expect(isDirectVideoUrl('https://img.nga.cn/a.jpg'), isFalse);
    });

    test('resolveNgaVideoPlayMode follows NGA rules', () {
      // gif.mp4 → 无控制条静音循环
      expect(
        resolveNgaVideoPlayMode(
          'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4',
          isExternal: false,
        ),
        NgaVideoPlayMode.autoplayLoop,
      );
      // mp.mp4 → 无控制条静音滚入自动播一次
      expect(
        resolveNgaVideoPlayMode(
          'https://img.nga.cn/attachments/mon_202611/28/-7knvQ63-2im3Z29T6wS140-1hc.mp.mp4',
          isExternal: false,
        ),
        NgaVideoPlayMode.autoplayOnce,
      );
      // 站内 <1024KB mp4 → autoplayOnce (Z28 = 80*10 = 800KB)
      expect(
        resolveNgaVideoPlayMode(
          'https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4',
          isExternal: false,
        ),
        NgaVideoPlayMode.autoplayOnce,
      );
      // 站内 >=1024KB mp4 → standardPlayer (XlZ5t = 21*100 + 209*10 > 1024KB)
      expect(
        resolveNgaVideoPlayMode(
          'https://img.nga.cn/attachments/mon_202212/14/-1r99Qjo8-4xrsXlZ5tT6wS8w-6d.mp4',
          isExternal: false,
        ),
        NgaVideoPlayMode.standardPlayer,
      );
      // 站外直链视频 → standardPlayer
      expect(
        resolveNgaVideoPlayMode(
          'https://cdn.example.com/demo.gif.mp4',
          isExternal: true,
        ),
        NgaVideoPlayMode.standardPlayer,
      );
    });

    test('stripNgaVideoThumbSuffix and resolveNgaVideoPosterUrl work', () {
      expect(
        stripNgaVideoThumbSuffix(
          'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4.org.jpg',
        ),
        'https://img.nga.cn/attachments/mon_202511/10/-cckxQkr5-l9pmXaT6wSew-qm.gif.mp4',
      );
      // T6w = 248 (含 64 -> .medium.jpg)
      expect(
        resolveNgaVideoPosterUrl(
          'https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4',
        ),
        'https://img.nga.cn/attachments/mon_202204/19/7nQ0-b6tZ28T6wS8w-8w.mp4.medium.jpg',
      );
      // T54 = 184 (不含 64、含 32 -> .thumb.jpg)
      expect(
        resolveNgaVideoPosterUrl(
          'https://img.nga.cn/attachments/mon_202612/03/56Q38-hxnkZ1yT54Sdc-dc.mp4',
        ),
        'https://img.nga.cn/attachments/mon_202612/03/56Q38-hxnkZ1yT54Sdc-dc.mp4.thumb.jpg',
      );
    });
  });
}
