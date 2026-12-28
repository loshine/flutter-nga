import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  group('P2-5: iOS / macOS AppIcon Asset Catalog 完整性校验', () {
    test(
      'iOS AppIcon 提供 1024×1024 Default / Dark / Tinted 无 Alpha 变体且无孤立文件',
      () {
        const dirPath = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
        final contents = jsonDecode(
          File('$dirPath/Contents.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        final images = (contents['images'] as List<dynamic>)
            .cast<Map<String, dynamic>>();

        expect(images, hasLength(3));

        String? appearanceOf(Map<String, dynamic> entry) {
          final appearances = entry['appearances'] as List<dynamic>?;
          if (appearances == null || appearances.isEmpty) return 'default';
          final first = appearances.first as Map<String, dynamic>;
          expect(first['appearance'], 'luminosity');
          return first['value'] as String;
        }

        final byAppearance = <String, Map<String, dynamic>>{
          for (final entry in images) appearanceOf(entry)!: entry,
        };
        expect(byAppearance.keys, containsAll(['default', 'dark', 'tinted']));

        final referencedFiles = <String>{};
        for (final MapEntry(key: mode, value: entry) in byAppearance.entries) {
          expect(entry['idiom'], 'universal');
          expect(entry['platform'], 'ios');
          expect(entry['size'], '1024x1024');
          final filename = entry['filename'] as String;
          referencedFiles.add(filename);

          final decoded = img.decodePng(
            File('$dirPath/$filename').readAsBytesSync(),
          );
          expect(decoded, isNotNull, reason: '$filename 应为合法 PNG');
          expect(decoded!.width, 1024);
          expect(decoded.height, 1024);
          expect(
            decoded.hasAlpha,
            isFalse,
            reason: 'iOS AppIcon ($mode) 不应携带 Alpha 通道',
          );

          if (mode == 'tinted') {
            // 采样校验着色图标为纯灰度（r == g == b），避免色偏影响系统着色
            for (var y = 0; y < decoded.height; y += 32) {
              for (var x = 0; x < decoded.width; x += 32) {
                final pixel = decoded.getPixel(x, y);
                expect(pixel.r, pixel.g);
                expect(pixel.g, pixel.b);
              }
            }
          }
        }

        final diskPngs = Directory(dirPath)
            .listSync()
            .whereType<File>()
            .map((f) => f.uri.pathSegments.last)
            .where((name) => name.endsWith('.png'))
            .toSet();
        expect(diskPngs, equals(referencedFiles));
      },
    );

    test('macOS AppIcon 所有声明尺寸文件存在、像素匹配且无孤立文件', () {
      const dirPath = 'macos/Runner/Assets.xcassets/AppIcon.appiconset';
      final contents = jsonDecode(
        File('$dirPath/Contents.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final images = (contents['images'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

      expect(images, isNotEmpty);
      final referencedFiles = <String>{};
      for (final entry in images) {
        expect(entry['idiom'], 'mac');
        final filename = entry['filename'] as String;
        referencedFiles.add(filename);
        final baseSize = int.parse((entry['size'] as String).split('x').first);
        final scale = int.parse((entry['scale'] as String).replaceAll('x', ''));
        final expectedPx = baseSize * scale;

        final decoded = img.decodePng(
          File('$dirPath/$filename').readAsBytesSync(),
        );
        expect(decoded, isNotNull, reason: '$filename 应为合法 PNG');
        expect(decoded!.width, expectedPx);
        expect(decoded.height, expectedPx);
      }

      final diskPngs = Directory(dirPath)
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((name) => name.endsWith('.png'))
          .toSet();
      expect(diskPngs, equals(referencedFiles));
    });
  });
}
