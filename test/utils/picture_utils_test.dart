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
}
