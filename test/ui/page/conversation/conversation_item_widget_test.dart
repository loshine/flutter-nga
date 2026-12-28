import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/conversation.dart';
import 'package:flutter_nga/ui/page/conversation/conversation_item_widget.dart';

void main() {
  final sample = Conversation(
    1001,
    1700000000,
    0,
    '测试短消息',
    10,
    1700000000,
    20,
    3,
    0,
    'alice',
    'bob',
  );

  testWidgets('Material 短消息未选中时 Ripple 铺满整行，双栏选中时内缩为圆角胶囊', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: ConversationItemWidget(conversation: sample),
          ),
        ),
      ),
    );

    final unselectedInkRect = tester.getRect(
      find.descendant(
        of: find.byType(ConversationItemWidget),
        matching: find.byType(InkWell),
      ),
    );
    expect(unselectedInkRect.left, 0);
    expect(unselectedInkRect.width, 390);

    final unselectedMaterial = tester.widget<Material>(
      find.descendant(
        of: find.byType(ConversationItemWidget),
        matching: find.byType(Material),
      ),
    );
    expect(unselectedMaterial.borderRadius, BorderRadius.zero);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: ConversationItemWidget(conversation: sample, selected: true),
          ),
        ),
      ),
    );

    final selectedInkRect = tester.getRect(
      find.descendant(
        of: find.byType(ConversationItemWidget),
        matching: find.byType(InkWell),
      ),
    );
    expect(selectedInkRect.left, 8);
    expect(selectedInkRect.width, 374);
  });
}
