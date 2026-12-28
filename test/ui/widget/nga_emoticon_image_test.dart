import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/repository/expression_repository.dart';
import 'package:flutter_nga/ui/widget/nga_emoticon_image.dart';
import 'package:flutter_nga/ui/widget/nga_html_extensions.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

void main() {
  const acHtml =
      "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ac0.png'"
      " height='60' descent='12'></nga_emoticon>";
  const a2Html =
      "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/a2_02.png'"
      " height='60' descent='12'></nga_emoticon>";
  const dtHtml =
      "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/dt28.png'"
      " height='60' descent='12'></nga_emoticon>";
  const ngHtml =
      "<nga_emoticon src='https://img4.nga.cn/ngabbs/post/smile/ng_1.png'"
      " height='60' descent='12'></nga_emoticon>";

  testWidgets('dark mode renders local sticker assets only for ac/a2/dt', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeBuilder.buildDarkTheme(Colors.brown),
        home: const Scaffold(body: NgaHtml('$acHtml$a2Html$dtHtml$ngHtml')),
      ),
    );

    // 3 组纯黑透明线稿表情直接走原生 AssetImage（不包 ResizeImage，正文与选择器共享缓存），
    // NG 娘继续走网络原图。
    final assetImages = tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => image.image)
        .whereType<AssetImage>()
        .map((a) => a.assetName)
        .toList();
    expect(assetImages, [
      '${emoticonDarkAssetBase}ac0.png',
      '${emoticonDarkAssetBase}a2_02.png',
      '${emoticonDarkAssetBase}dt28.png',
    ]);

    final networkImages = tester
        .widgetList<CachedNetworkImage>(find.byType(CachedNetworkImage))
        .toList();
    expect(networkImages, hasLength(1));
    expect(networkImages.single.imageUrl, endsWith('ng_1.png'));

    // 加载占位与基线对齐在深色模式下保持稳定（高 60，基线 48）。
    final baseline = find.byType(EmoticonBaseline).first;
    expect(tester.getSize(baseline), const Size(64, 60));
    final box = tester.renderObject<RenderBox>(baseline);
    expect(box.getDryBaseline(box.constraints, TextBaseline.alphabetic), 48);
  });

  testWidgets(
    'switches smoothly between network image in light and asset in dark',
    (tester) async {
      Widget buildApp(ThemeData theme) => MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: NgaEmoticonImage(
            url: '${emoticonImageBase}ac0.png',
            height: 60,
            memCacheHeight: 180,
            disableFade: true,
            placeholder: SizedBox.square(dimension: 60),
            errorWidget: Text('[表情]'),
          ),
        ),
      );

      await tester.pumpWidget(
        buildApp(ThemeBuilder.buildLightTheme(Colors.brown)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CachedNetworkImage), findsOneWidget);

      await tester.pumpWidget(
        buildApp(ThemeBuilder.buildDarkTheme(Colors.brown)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CachedNetworkImage), findsNothing);
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        '${emoticonDarkAssetBase}ac0.png',
      );

      await tester.pumpWidget(
        buildApp(ThemeBuilder.buildLightTheme(Colors.brown)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CachedNetworkImage), findsOneWidget);
    },
  );
}
