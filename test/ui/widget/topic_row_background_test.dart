import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';

const _imageUrl = 'https://img.nga.cn/attachments/mon_202109/16/a.jpg';

Future<void> _pump(
  WidgetTester tester, {
  String? imageUrl = _imageUrl,
  BlockMode? blockMode,
  AppDesignStyle style = AppDesignStyle.material,
  bool selected = false,
  VoidCallback? onTap,
}) => tester.pumpWidget(
  ProviderScope(
    key: UniqueKey(),
    child: AppDesignStyleScope(
      style: style,
      nativeLiquidGlassSupported: false,
      macTitlebarInset: 0,
      child: MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              TopicListItemWidget(
                topic: Topic(
                  tid: 1,
                  author: '作者',
                  subject: '带图主题',
                  lastPost: 0,
                  replies: 0,
                  type: 0,
                  backgroundImageUrl: imageUrl,
                ),
                blockMode: blockMode,
                selected: selected,
                onTap: onTap,
              ),
            ],
          ),
        ),
      ),
    ),
  ),
);

void main() {
  for (final (style, platform) in [
    (AppDesignStyle.material, TargetPlatform.android),
    (AppDesignStyle.apple, TargetPlatform.iOS),
    (AppDesignStyle.apple, TargetPlatform.macOS),
  ]) {
    testWidgets(
      'shows the image without changing the row size ($style, $platform)',
      (tester) async {
        for (final selected in [false, true]) {
          await _pump(tester, style: style, imageUrl: null, selected: selected);
          final plainSize = tester.getSize(find.byType(TopicListItemWidget));
          final plainTitle = tester.getTopLeft(find.textContaining('带图主题'));
          expect(find.byType(CachedNetworkImage), findsNothing);

          var taps = 0;
          await _pump(
            tester,
            style: style,
            selected: selected,
            onTap: () => taps++,
          );
          final image = find.byType(CachedNetworkImage);
          expect(tester.widget<CachedNetworkImage>(image).imageUrl, _imageUrl);
          expect(tester.getSize(find.byType(TopicListItemWidget)), plainSize);
          expect(tester.getTopLeft(find.textContaining('带图主题')), plainTitle);

          // 点在图片上仍打开主题
          await tester.tapAt(tester.getCenter(image));
          expect(taps, 1);
        }
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('masks the image inside the fade-in animation', (tester) async {
    await _pump(tester);
    final image = find.byType(CachedNetworkImage);
    // 遮罩包在淡入动画外面时，画面会停在动画的第一帧
    expect(
      find.ancestor(of: image, matching: find.byType(ShaderMask)),
      findsNothing,
    );
    final built = tester.widget<CachedNetworkImage>(image).imageBuilder!(
      tester.element(image),
      const AssetImage('unused'),
    );
    expect(built, isA<ShaderMask>());
  });

  testWidgets('hides the image for blocked topics', (tester) async {
    for (final mode in BlockMode.values) {
      await _pump(tester, blockMode: mode);
      expect(find.byType(CachedNetworkImage), findsNothing, reason: '$mode');
    }
  });
}
