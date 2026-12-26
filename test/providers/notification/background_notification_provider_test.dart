import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/notification/background_notification_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/unread_notification_service.dart';

import '../../test_utils/fake_check_in.dart';
import '../../test_utils/preferences.dart';

class _FakeHeaderNotifier extends HomeDrawerHeaderNotifier {
  @override
  UserInfo? build() => const UserInfo(uid: 7, username: '测试用户');
}

class _FakeMessageRepository extends Fake implements MessageRepository {
  @override
  Future<NotificationInfo> getNotificationInfo() async => NotificationInfo(
    unreadReplyCount: 2,
    unreadMessageCount: 5,
    unreadSystemNotificationCount: 1,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late bool permissionGranted;
  late FakeLoginUserRepository users;

  setUp(() {
    calls = [];
    permissionGranted = true;
    users = FakeLoginUserRepository(fakeLoginUser('7'));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(UnreadNotificationService.channel, (
      call,
    ) async {
      calls.add(call);
      return switch (call.method) {
        'requestPermission' => permissionGranted,
        'openSettings' => true,
        _ => null,
      };
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        UnreadNotificationService.channel,
        null,
      ),
    );
  });

  List<String> methods() => [for (final call in calls) call.method];

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      overrides: [
        userRepositoryProvider.overrideWithValue(users),
        messageRepositoryProvider.overrideWithValue(_FakeMessageRepository()),
        homeDrawerHeaderProvider.overrideWith(_FakeHeaderNotifier.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('默认关闭，同步时不把登录信息交给原生端', () async {
    setUpTestPreferences();
    final container = createContainer();

    await container.read(backgroundNotificationProvider.notifier).sync();

    expect(container.read(backgroundNotificationProvider).enabled, isFalse);
    expect(methods(), ['disable']);
  });

  test('开启后保存设置并同步账号与网络配置', () async {
    setUpTestPreferences();
    final container = createContainer();
    final notifier = container.read(backgroundNotificationProvider.notifier);

    expect(await notifier.enable(), isTrue);
    expect(methods(), ['requestPermission', 'enable']);
    expect(calls.last.arguments, {
      'uid': '7',
      'cookie': 'ngaPassportUid=7;ngaPassportCid=cid-7',
      'baseUrl': Data().baseUrl,
      'userAgent': Data().currentUserAgent,
      'intervalMinutes': 30,
    });

    await notifier.setInterval(15);
    expect((calls.last.arguments as Map)['intervalMinutes'], 15);

    final prefs = await AppPreferences.instance();
    expect(prefs.getBool(PrefsKeys.backgroundNotificationEnabled), isTrue);
    expect(prefs.getInt(PrefsKeys.backgroundNotificationInterval), 15);

    await notifier.disable();
    expect(calls.last.method, 'disable');
  });

  test('未获得通知权限时保持关闭', () async {
    setUpTestPreferences();
    permissionGranted = false;
    final container = createContainer();

    expect(
      await container.read(backgroundNotificationProvider.notifier).enable(),
      isFalse,
    );
    expect(container.read(backgroundNotificationProvider).enabled, isFalse);
    expect(methods(), ['requestPermission']);
  });

  test('切换账号更新登录信息，退出登录后清除', () async {
    setUpTestPreferences(
      current: {PrefsKeys.backgroundNotificationEnabled: true},
    );
    final container = createContainer();
    final notifier = container.read(backgroundNotificationProvider.notifier);
    await notifier.sync();

    users.user = fakeLoginUser('8');
    await notifier.sync();
    expect((calls.last.arguments as Map)['uid'], '8');

    users.user = null;
    await notifier.sync();
    expect(methods(), ['enable', 'enable', 'disable']);
  });

  test('App 内刷新未读数后更新通知基线', () async {
    final container = createContainer();
    await container.read(unreadCountProvider.notifier).refresh();

    expect(calls.single.method, 'updateBaseline');
    expect(calls.single.arguments, {
      'uid': '7',
      'notifications': 3,
      'messages': 5,
    });
  });

  test('只识别通知使用的站内链接', () {
    expect(
      UnreadNotificationService.routeForLink('fnga://notifications'),
      Routes.NOTIFICATIONS,
    );
    expect(
      UnreadNotificationService.routeForLink('fnga://messages'),
      Routes.CONVERSATIONS,
    );
    expect(
      UnreadNotificationService.routeForLink(
        'https://bbs.nga.cn/read.php?tid=1',
      ),
      isNull,
    );
  });

  group('设置页', () {
    Future<void> pumpSettings(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [userRepositoryProvider.overrideWithValue(users)],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('开启后显示检查间隔并可修改', (tester) async {
      setUpTestPreferences();
      await pumpSettings(tester);
      expect(find.text('检查间隔'), findsNothing);

      await tester.tap(find.text('后台消息通知'));
      await tester.pumpAndSettle();
      expect(find.textContaining('30 分钟 ·'), findsOneWidget);

      await tester.tap(find.text('检查间隔'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('60 分钟'));
      await tester.pumpAndSettle();
      expect((calls.last.arguments as Map)['intervalMinutes'], 60);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('没有权限时引导到系统设置', (tester) async {
      setUpTestPreferences();
      permissionGranted = false;
      await pumpSettings(tester);

      await tester.tap(find.text('后台消息通知'));
      await tester.pumpAndSettle();
      expect(find.text('需要通知权限'), findsOneWidget);

      await tester.tap(find.text('去设置'));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'openSettings');
      expect(find.text('检查间隔'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('其他平台不显示', (tester) async {
      setUpTestPreferences();
      await pumpSettings(tester);
      expect(find.text('后台消息通知'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
