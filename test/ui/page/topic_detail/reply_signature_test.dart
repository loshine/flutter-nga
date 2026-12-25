import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/ui/page/topic_detail/reply_signature.dart';
import 'package:flutter_nga/ui/page/topic_detail/topic_reply_item_widget.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

const _longContent = '这是一段超过二十个字的楼层正文，用来满足网页版显示签名的长度要求。';

User _user({
  int uid = 42,
  String? signature = '测试签名',
  int postNum = 100,
  int yz = 1,
}) => User(
  uid: uid,
  username: '测试用户',
  signature: signature,
  postNum: postNum,
  yz: yz,
);

Reply _reply(String content) => Reply(
  pid: 1001,
  tid: 47983700,
  fid: 275,
  lou: 1,
  authorId: 42,
  content: content,
  commentList: const [],
  attachmentList: const [],
);

void main() {
  group('shouldShowSignature', () {
    bool visible(User user, {int? currentUid, int contentLength = 21}) =>
        shouldShowSignature(
          user,
          currentUid: currentUid,
          contentLength: () => contentLength,
        );

    test('其他人的楼层要求正文和发帖数都超过 20', () {
      expect(visible(_user(postNum: 21)), isTrue);
      expect(visible(_user(postNum: 20)), isFalse);
      expect(visible(_user(), contentLength: 20), isFalse);
    });

    test('自己的楼层不受正文长度和发帖数限制', () {
      expect(
        visible(_user(postNum: 0), currentUid: 42, contentLength: 0),
        isTrue,
      );
    });

    test('没有签名、匿名或被锁定的账号不显示', () {
      expect(visible(_user(signature: ' ')), isFalse);
      expect(visible(_user(signature: null)), isFalse);
      expect(visible(_user(uid: -1), currentUid: -1), isFalse);
      expect(visible(_user(yz: -1), currentUid: 42), isFalse);
    });
  });

  Future<void> pumpFloor(
    WidgetTester tester, {
    bool enabled = true,
    String content = _longContent,
    String signature = '测试签名',
    BlockMode? blockMode,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentLoginUidProvider.overrideWith((_) async => null),
          interfaceSettingsProvider.overrideWith(
            () => FixedInterfaceSettingsNotifier(
              InterfaceSettingsState(showSignature: enabled),
            ),
          ),
        ],
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TopicReplyItemWidget(
                reply: _reply(content),
                user: _user(signature: signature),
                blockMode: blockMode,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final signatureText = find.textContaining('测试签名', findRichText: true);

  testWidgets('开启后在楼层显示签名，关闭时不显示', (tester) async {
    await pumpFloor(tester, enabled: false);
    expect(signatureText, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await pumpFloor(tester);
    expect(signatureText, findsOneWidget);
    expect(find.text('展开签名'), findsNothing);
  });

  testWidgets('正文过短和被屏蔽的楼层不显示签名', (tester) async {
    await pumpFloor(tester, content: '短');
    expect(signatureText, findsNothing);

    await pumpFloor(tester, blockMode: BlockMode.DELETE_LINE);
    expect(signatureText, findsNothing);
  });

  testWidgets('超过 300 高的签名折叠，可展开和收起', (tester) async {
    await pumpFloor(
      tester,
      signature: List.generate(60, (i) => '测试签名 $i').join('<br/>'),
    );
    final viewport = find.descendant(
      of: find.byType(ReplySignature),
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getSize(viewport).height, 300);
    expect(find.byType(ShaderMask), findsOneWidget);

    await tester.ensureVisible(find.text('展开签名'));
    await tester.tap(find.text('展开签名'));
    await tester.pumpAndSettle();
    expect(tester.getSize(viewport).height, greaterThan(300));
    expect(find.byType(ShaderMask), findsNothing);

    await tester.ensureVisible(find.text('收起签名'));
    await tester.tap(find.text('收起签名'));
    await tester.pumpAndSettle();
    expect(tester.getSize(viewport).height, 300);
    expect(find.text('展开签名'), findsOneWidget);
  });
}
