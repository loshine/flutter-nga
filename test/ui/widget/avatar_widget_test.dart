import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/ui/widget/avatar_widget.dart';

const _avatar = 'https://img.nga.cn/avatars/1.jpg';
const _future = 4102444800;

UserBuff _buff(int type, int value) =>
    UserBuff(id: 1, type: type, end: _future, value: value);

void main() {
  Future<List<String>> pumpAvatar(
    WidgetTester tester,
    List<UserBuff> buffs,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: AvatarWidget(_avatar, buffs: buffs)),
      ),
    );
    return [
      for (final image in tester.widgetList<CachedNetworkImage>(
        find.byType(CachedNetworkImage),
      ))
        image.imageUrl,
    ];
  }

  testWidgets('shows the original avatar without buffs', (tester) async {
    expect(await pumpAvatar(tester, const []), [_avatar]);
  });

  testWidgets('replaces the avatar while morphed', (tester) async {
    expect(await pumpAvatar(tester, [_buff(UserBuff.typeMorph, 20)]), [
      'https://img4.nga.cn/ngabbs/face/a_paimon.png',
    ]);
  });

  testWidgets('falls back to the default avatar when hidden', (tester) async {
    expect(
      await pumpAvatar(tester, [_buff(UserBuff.typeHideAvatar, 0)]),
      isEmpty,
    );
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('draws the frame outside without changing layout size', (
    tester,
  ) async {
    final urls = await pumpAvatar(tester, [
      _buff(UserBuff.typeAvatarEffect, 25),
    ]);
    expect(urls, [
      _avatar,
      'https://img4.nga.cn/common_res/avatar_effect/120_25.png',
    ]);
    expect(tester.getSize(find.byType(AvatarWidget)), const Size(48, 48));
    final frame = tester.getRect(find.byType(CachedNetworkImage).last);
    expect(frame.width, closeTo(48 * (1 + 2 * 32 / 228), 0.01));
    expect(frame.center, tester.getCenter(find.byType(AvatarWidget)));
  });
}
