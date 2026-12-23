import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/notification/notification_list_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';

class _FakeHeaderNotifier extends HomeDrawerHeaderNotifier {
  @override
  UserInfo? build() => const UserInfo(uid: 1, username: '测试用户');
}

/// 模拟服务端：拉取或清空提醒后，未读提醒数归零。
class _FakeMessageRepository implements MessageRepository {
  int unreadReplies = 3;

  @override
  Future<NotificationInfo> getNotificationInfo() async =>
      NotificationInfo(unreadReplyCount: unreadReplies, unreadMessageCount: 5);

  @override
  Future<NotificationInfoListData> getNotificationList() async {
    unreadReplies = 0;
    return const NotificationInfoListData();
  }

  @override
  Future<void> clearNotifications() async => unreadReplies = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late ProviderContainer container;

  setUp(() async {
    container = ProviderContainer(
      overrides: [
        homeDrawerHeaderProvider.overrideWith(_FakeHeaderNotifier.new),
        messageRepositoryProvider.overrideWithValue(_FakeMessageRepository()),
      ],
    );
    addTearDown(container.dispose);
    container.listen(notificationListProvider, (_, _) {});
    await container.read(unreadCountProvider.notifier).refresh();
    expect(container.read(unreadCountProvider).notifications, 3);
  });

  test('refreshing notifications updates the unread badge', () async {
    await container.read(notificationListProvider.notifier).refresh();
    await pumpEventQueue();

    expect(container.read(unreadCountProvider).notifications, 0);
    expect(container.read(unreadCountProvider).messages, 5);
  });

  test('clearing notifications updates the unread badge', () async {
    await container.read(notificationListProvider.notifier).clear();
    await pumpEventQueue();

    expect(container.read(unreadCountProvider).notifications, 0);
    expect(container.read(unreadCountProvider).messages, 5);
  });
}
