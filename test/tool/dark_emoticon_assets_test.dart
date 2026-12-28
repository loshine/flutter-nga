import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:flutter_nga/data/repository/expression_repository.dart';

void main() {
  test('pubspec declares images/emoticons_dark/ asset directory', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- $emoticonDarkAssetBase'));
  });

  test(
    'every dark emoticon asset exists, decodes cleanly, and has no orphans',
    () {
      final groups = EmoticonDataRepository().getEmoticonGroups();
      final expectedPaths = <String>{
        for (final group in groups)
          for (final emoticon in group.expressionList)
            if (emoticon.darkAsset != null) emoticon.darkAsset!,
      };

      expect(expectedPaths, hasLength(124));

      final diskPaths = Directory(emoticonDarkAssetBase)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.png'))
          .map((f) => f.path.replaceAll('\\', '/'))
          .toSet();
      expect(diskPaths, equals(expectedPaths));

      for (final path in expectedPaths) {
        final decoded = img.decodePng(File(path).readAsBytesSync());
        expect(decoded, isNotNull, reason: '$path 应为合法 PNG');
        expect(decoded!.height, 64, reason: '$path 高度应为原图 60 + 上下各 2px 留白');
        expect(decoded.width, inInclusiveRange(62, 85), reason: path);

        // 外围保留透明留白且四角无实心底框（允许贴边人物有 1px 抗锯齿羽化）。
        expect(
          decoded.getPixel(0, 0).a,
          lessThan(32),
          reason: '$path 左上角不应有实心底框',
        );
        expect(
          decoded.getPixel(decoded.width - 1, decoded.height - 1).a,
          lessThan(32),
          reason: '$path 右下角不应有实心底框',
        );

        // 轮廓外保持透明背景、轮廓内有足够比例的低眩光浅底（确保深色底上清晰可见）。
        var transparentCount = 0;
        var lightOpaqueCount = 0;
        var opaqueCount = 0;
        for (var y = 0; y < decoded.height; y++) {
          for (var x = 0; x < decoded.width; x++) {
            final p = decoded.getPixel(x, y);
            if (p.a == 0) {
              transparentCount++;
            } else if (p.a > 200) {
              opaqueCount++;
              if (p.r >= 170 && p.g >= 170 && p.b >= 170) {
                lightOpaqueCount++;
              }
            }
          }
        }
        expect(
          transparentCount / (decoded.width * decoded.height),
          greaterThan(0.05),
          reason: '$path 轮廓外应保持透明背景（非实心方框）',
        );
        expect(
          lightOpaqueCount / opaqueCount,
          greaterThan(0.2),
          reason: '$path 应包含闭合轮廓内的浅色贴纸底衬',
        );
      }

      // 抽检 dt28.png（脸红）保留红色红晕像素。
      final dt28 = img.decodePng(
        File('${emoticonDarkAssetBase}dt28.png').readAsBytesSync(),
      )!;
      var hasRedBlush = false;
      for (var y = 0; y < dt28.height && !hasRedBlush; y++) {
        for (var x = 0; x < dt28.width; x++) {
          final p = dt28.getPixel(x, y);
          if (p.a > 200 && p.r > p.g + 25 && p.r > p.b + 25) {
            hasRedBlush = true;
            break;
          }
        }
      }
      expect(hasRedBlush, isTrue, reason: 'dt28.png 应保留红色红晕细节');
    },
  );
}
