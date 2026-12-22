import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/picture_utils.dart';

void main() {
  group('isOriginalUrl & getOriginalUrl', () {
    test('detects and strips all NGA thumbnail suffixes', () {
      const original = 'https://img.nga.cn/attachments/mon_202612/18/a.jpg';
      expect(isOriginalUrl(original), isTrue);
      expect(getOriginalUrl(original), original);

      for (final suffix in [
        '.medium.jpg',
        '.thumb.jpg',
        '.thumb_s.jpg',
        '.thumb_ss.jpg',
      ]) {
        final thumbUrl = '$original$suffix';
        expect(isOriginalUrl(thumbUrl), isFalse);
        expect(getOriginalUrl(thumbUrl), original);
      }
    });
  });

  group('resolveNgaThumbUrl', () {
    const base = 'https://img.nga.cn/attachments/mon_202109/21';

    test('uses the 320px thumbnail of attachments like the web album', () {
      for (final original in [
        '$base/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg',
        '$base/-7Q5-1fz0XjZ5cT1kS5g-2y.gif',
        // 文件名里没有档位信息时也先尝试缩略图。
        '$base/-47218_5052bc587c6f9.png',
      ]) {
        expect(resolveNgaThumbUrl(original), '$original.thumb.jpg');
        expect(
          resolveNgaThumbUrl('$original.medium.jpg'),
          '$original.thumb.jpg',
        );
        expect(
          resolveNgaThumbUrl('$original.thumb.jpg'),
          '$original.thumb.jpg',
        );
      }
    });

    test('keeps attachments known to have no 320px thumbnail', () {
      // T8 只有 60px 一档，说明原图本身就很小。
      const small = '$base/abQ5-1fz0K2T8S2s-2s.png';
      expect(resolveNgaThumbUrl(small), small);
    });

    test('keeps images hosted elsewhere', () {
      for (final url in [
        'https://example.com/a.jpg',
        'https://img4.nga.cn/ngabbs/post/smile/ac0.png',
        'https://example.com/a.jpg.medium.jpg',
      ]) {
        expect(resolveNgaThumbUrl(url), url);
      }
    });
  });

  group('parseNgaAttachmentMeta', () {
    test('parses size, thumb bitmask, dimensions and thumbKind', () {
      final meta = parseNgaAttachmentMeta(
        './mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg.medium.jpg',
      );
      expect(meta, isNotNull);
      expect(meta!.sizeKb, 64); // 1s in base36 = 36 + 28
      expect(meta.thumb, 120); // 3c in base36 = 64 | 32 | 16 | 8
      expect(meta.width, 690); // j6 in base36
      expect(meta.height, 320); // 8w in base36
      expect(meta.thumbKind, 'medium');
      expect(meta.formatSizeLabel(), '64K');
    });

    test('parses multi-unit sizes and formats >1024KB as MB', () {
      final meta = parseNgaAttachmentMeta(
        'https://img.nga.cn/attachments/mon_202002/11/-7Q5-1fz0XjZ5cT1kS5g-2y.gif.medium.jpg',
      );
      expect(meta, isNotNull);
      // Xj = 19 * 100 = 1900, Z5c = 192 * 10 = 1920 => 3820K => 3.7M
      expect(meta!.sizeKb, 3820);
      expect(meta.thumb, 56); // 1k in base36 = 32 | 16 | 8
      expect(meta.width, 196);
      expect(meta.height, 106);
      expect(meta.formatSizeLabel(), '3.7M');
    });

    test('returns null for plain non-NGA URLs', () {
      expect(parseNgaAttachmentMeta('https://example.com/a.png'), isNull);
    });
  });

  group('resolveNgaImageSizeOptions', () {
    test('returns all 5 options when thumb bitmask includes 64|32|16|8', () {
      final options = resolveNgaImageSizeOptions(
        url: 'mon_202109/21/-10yuu8Qj7t-6vtlK1sT3cSj6-8w.jpg',
        thumb: 120,
      );
      expect(options.map((e) => e.label).toList(), [
        '完整大小',
        '640×?',
        '320×240',
        '130×97',
        '60×45',
      ]);
      expect(options.first.description, '原图 · 690×320');
      expect(
        options[0].buildImgTag('mon_202109/21/a.jpg'),
        '[img]./mon_202109/21/a.jpg[/img]',
      );
      expect(
        options[1].buildImgTag('mon_202109/21/a.jpg'),
        '[img]./mon_202109/21/a.jpg.medium.jpg[/img]',
      );
      expect(
        options[2].buildImgTag('mon_202109/21/a.jpg'),
        '[img]./mon_202109/21/a.jpg.thumb.jpg[/img]',
      );
      expect(
        options[3].buildImgTag('mon_202109/21/a.jpg'),
        '[img]./mon_202109/21/a.jpg.thumb_s.jpg[/img]',
      );
      expect(
        options[4].buildImgTag('mon_202109/21/a.jpg'),
        '[img]./mon_202109/21/a.jpg.thumb_ss.jpg[/img]',
      );
    });

    test('falls back to filename T bitmask when server thumb is absent', () {
      // T1k = 56 = 32 | 16 | 8 (无 640x?)
      final options = resolveNgaImageSizeOptions(
        url: 'mon_202002/11/-7Q5-1fz0K10T1kS5g-2y.jpg',
      );
      expect(options.map((e) => e.label).toList(), [
        '完整大小',
        '320×240',
        '130×97',
        '60×45',
      ]);
    });

    test('supports legacy thumb values 1, 2, 3', () {
      expect(
        resolveNgaImageSizeOptions(
          url: 'mon_202612/18/a.jpg',
          thumb: 1,
        ).map((e) => e.suffix).toList(),
        ['', '.thumb.jpg'],
      );
      expect(
        resolveNgaImageSizeOptions(
          url: 'mon_202612/18/a.jpg',
          thumb: 2,
        ).map((e) => e.suffix).toList(),
        ['', '.thumb_s.jpg'],
      );
      expect(
        resolveNgaImageSizeOptions(
          url: 'mon_202612/18/a.jpg',
          thumb: 3,
        ).map((e) => e.suffix).toList(),
        ['', '.thumb_ss.jpg'],
      );
    });

    test('returns only original when no thumbnails exist', () {
      final options = resolveNgaImageSizeOptions(
        url: 'mon_202612/18/small.png',
        thumb: 0,
      );
      expect(options.length, 1);
      expect(options.single.label, '完整大小');
      expect(options.single.suffix, '');
    });
  });

  group('image memory decode sizing helpers', () {
    test('isGifImageUrl detects gif regardless of case, query or fragment', () {
      expect(isGifImageUrl('https://img.nga.cn/a.gif'), isTrue);
      expect(isGifImageUrl('https://img.nga.cn/a.GIF?v=1#hash'), isTrue);
      expect(isGifImageUrl('  https://img.nga.cn/a.GiF#top  '), isTrue);
      expect(isGifImageUrl('https://img.nga.cn/a.gif.medium.jpg'), isFalse);
      expect(isGifImageUrl('https://img.nga.cn/a.png'), isFalse);
      expect(isGifImageUrl(''), isFalse);
      expect(isGifImageUrl('gif'), isFalse);
      expect(isGifImageUrl('?a=.gif'), isFalse);
    });

    test('resolveImageMemCacheExtent scales by DPR, clamps and skips GIFs', () {
      expect(resolveImageMemCacheExtent(48, 3.0), 144);
      expect(resolveImageMemCacheExtent(48, 2.5), 120);
      expect(resolveImageMemCacheExtent(1000, 3.0, maxPixels: 2048), 2048);
      expect(
        resolveImageMemCacheExtent(
          48,
          3.0,
          url: 'https://img.nga.cn/avatar.gif',
        ),
        isNull,
      );
      expect(resolveImageMemCacheExtent(0, 3.0), isNull);
      expect(resolveImageMemCacheExtent(double.nan, 3.0), isNull);
      expect(resolveImageMemCacheExtent(48, 0), isNull);
    });

    test(
      'resolveContentImageDecodeWidth buckets by 128px and clamps range',
      () {
        // 390 * 3 = 1170 -> 对齐到 1280
        expect(
          resolveContentImageDecodeWidth(
            viewportWidth: 390,
            devicePixelRatio: 3.0,
          ),
          1280,
        );
        // 桌面宽屏受 maxReadableWidth (840) 与 maxPixels (1920) 限制
        expect(
          resolveContentImageDecodeWidth(
            viewportWidth: 1600,
            devicePixelRatio: 3.0,
          ),
          1920,
        );
        // 窄视口下限保护为 640
        expect(
          resolveContentImageDecodeWidth(
            viewportWidth: 320,
            devicePixelRatio: 1.0,
          ),
          640,
        );
        // GIF 动图跳过降采样
        expect(
          resolveContentImageDecodeWidth(
            viewportWidth: 390,
            devicePixelRatio: 3.0,
            url: 'https://img.nga.cn/anim.gif?t=1',
          ),
          isNull,
        );
      },
    );
  });
}
