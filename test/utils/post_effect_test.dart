import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_item.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/ui/widget/nga_html_content_widget.dart';
import 'package:flutter_nga/ui/widget/post_effect_background.dart';
import 'package:flutter_nga/utils/avatar_look.dart';
import 'package:flutter_nga/utils/post_effect.dart';

const _future = 4102444800;
const _pink = Color(0xFFA84979);

List<UserBuff> _morph(int value, {int end = _future}) => [
  UserBuff(id: 1, type: UserBuff.typeMorph, end: end, value: value),
];

void main() {
  test('多个特效取 id 最大的一个', () {
    expect(PostEffect.of(const []), isNull);
    expect(PostEffect.of(const [PostItem(13, 9)]), isNull);
    final effect = PostEffect.of(const [PostItem(23, 5), PostItem(25, 1)])!;
    expect(effect.backgroundUrl, endsWith('/nga_classic/hordebg.png'));
    expect(effect.textColor(Brightness.light), _pink);
    expect(effect.textColor(Brightness.dark), const Color(0xFFC48FA5));
  });

  test('正文后缀只用于部分头像，到期后消失', () {
    expect(morphContentSuffix(_morph(1)), ' [color=silver]……咩~[/color]');
    expect(morphContentSuffix(_morph(7)), contains('……poi~'));
    expect(morphContentSuffix(_morph(20)), isEmpty);
    expect(morphContentSuffix(_morph(1, end: 1)), isEmpty);
    expect(morphContentSuffix(const []), isEmpty);
  });

  test('未收录的新头像框和新道具直接用在线图片', () {
    AvatarFrame? frame(int value) => resolveAvatarLook('a', [
      UserBuff(
        id: 1,
        type: UserBuff.typeAvatarEffect,
        end: _future,
        value: value,
      ),
    ]).frame;
    expect(frame(6), isNull);
    expect(frame(27)!.url, endsWith('/avatar_effect/120_27.png'));
    expect(const PostItem(29, 1).kind!.iconUrl, endsWith('/items/5_29.png'));
    expect(const PostItem(19, 1).kind, isNull);
    expect(const PostItem(27, 1).kind, isNull);
  });

  group('楼层', () {
    Future<void> pumpFloor(
      WidgetTester tester, {
      List<PostItem> items = const [],
      List<UserBuff> buffs = const [],
      Reply? commentSource,
      String body = '正文',
      Brightness brightness = Brightness.light,
    }) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TopicReplyItemWidget(
                reply: Reply(
                  content: commentSource == null ? body : '',
                  subject: '标题',
                  tid: 1,
                  pid: 2,
                  lou: 1,
                  authorId: 1,
                  commentList: [],
                  attachmentList: [],
                  items: items,
                ),
                commentSource: commentSource,
                user: User(uid: 1, username: '测试用户', buffs: buffs),
              ),
            ),
          ),
        ),
      ),
    );
    NgaHtmlContentWidget content(WidgetTester tester) =>
        tester.widget(find.byType(NgaHtmlContentWidget));
    String? background(WidgetTester tester) => tester
        .widget<PostEffectBackground>(find.byType(PostEffectBackground))
        .imageUrl;

    testWidgets('没有道具时不变', (tester) async {
      await pumpFloor(tester);
      expect(content(tester).content, '正文');
      expect(content(tester).textColor, isNull);
      expect(background(tester), isNull);
    });

    testWidgets('发帖特效改变标题、正文颜色和背景', (tester) async {
      await pumpFloor(tester, items: const [PostItem(25, 1)]);
      expect(content(tester).textColor, _pink);
      expect(tester.widget<Text>(find.text('标题')).style!.color, _pink);
      expect(background(tester), endsWith('hordebg.png'));
    });

    testWidgets('切换到深色后引用底色和背景图一起更新', (tester) async {
      Future<void> pump(Brightness brightness) async {
        await pumpFloor(
          tester,
          items: const [PostItem(25, 1)],
          body: '[quote]引用[/quote]',
          brightness: brightness,
        );
        // 逐帧播放主题切换动画，不能一步跳到结束。
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      Color? tint() => tester
          .widget<CachedNetworkImage>(
            find.descendant(
              of: find.byType(PostEffectBackground),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is CachedNetworkImage &&
                    widget.imageUrl.endsWith('hordebg.png'),
              ),
            ),
          )
          .color;

      await pump(Brightness.light);
      expect(tint(), isNull);
      await pump(Brightness.dark);
      expect(tint(), isNotNull);

      final quoteColor = ThemeData(brightness: Brightness.dark)
          .colorScheme
          .surfaceContainerHigh;
      final colors = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(NgaHtmlContentWidget),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.color?.toARGB32());
      expect(colors, contains(quoteColor.toARGB32()));
    });

    testWidgets('变头像给正文加后缀，贴条不加', (tester) async {
      await pumpFloor(tester, buffs: _morph(1));
      expect(content(tester).content, '正文 [color=silver]……咩~[/color]');
      expect(find.textContaining('……咩~', findRichText: true), findsOneWidget);

      await pumpFloor(
        tester,
        buffs: _morph(1),
        commentSource: Reply(
          content: '贴条',
          commentList: [],
          attachmentList: [],
        ),
      );
      expect(content(tester).content, '贴条');
    });
  });
}
