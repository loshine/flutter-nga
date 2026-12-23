import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';
import 'package:flutter_nga/ui/page/home/inbox_hub_page.dart';
import 'package:flutter_nga/ui/page/notification/notification_list_page.dart';

class _FakeHeaderNotifier extends HomeDrawerHeaderNotifier {
  @override
  UserInfo? build() => const UserInfo(uid: 1, username: '测试用户');
}

/// 模拟服务端：拉取提醒列表后，未读提醒数归零。
class _FakeMessageRepository extends Fake implements MessageRepository {
  int unreadReplies = 3;

  @override
  Future<NotificationInfo> getNotificationInfo() async =>
      NotificationInfo(unreadReplyCount: unreadReplies);

  @override
  Future<NotificationInfoListData> getNotificationList() async {
    unreadReplies = 0;
    return const NotificationInfoListData();
  }
}

void main() {
  testWidgets('unread badge stays until the notifications tab is opened', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        homeDrawerHeaderProvider.overrideWith(_FakeHeaderNotifier.new),
        messageRepositoryProvider.overrideWithValue(_FakeMessageRepository()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(unreadCountProvider.notifier).refresh();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: InboxHubPage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('提醒 (3)'), findsOneWidget);

    await tester.tap(find.text('提醒 (3)'));
    await tester.pumpAndSettle();
    expect(find.text('提醒 (3)'), findsNothing);
    expect(find.text('提醒'), findsOneWidget);

    // 切换账号后重新等到打开提醒才加载
    await tester.tap(find.text('短消息'));
    await tester.pumpAndSettle();
    final notificationList = find.byType(
      NotificationListPage,
      skipOffstage: false,
    );
    expect(notificationList, findsOneWidget);
    container.read(accountSessionVersionProvider.notifier).bump();
    await tester.pumpAndSettle();
    expect(notificationList, findsNothing);

    // 等待 EasyRefresh 收起刷新头的定时器结束
    await tester.pump(const Duration(seconds: 1));
  });
}
