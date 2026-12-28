import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/providers/user/user_info_provider.dart';
import 'package:flutter_nga/ui/page/send_message/send_message_page.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/utils/route.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _FakeUserRepository extends Fake implements UserRepository {
  _FakeUserRepository(this._userInfo, {this.gate, this.onLoad});

  final UserInfo _userInfo;
  final Completer<void>? gate;
  final Future<UserInfo> Function(String? uid)? onLoad;

  @override
  Future<UserInfo> getUserInfoByUid(String? uid) async {
    if (onLoad != null) return onLoad!(uid);
    if (gate != null) await gate!.future;
    return _userInfo;
  }

  @override
  Future<UserInfo> getUserInfoByName(String? username) async {
    if (onLoad != null) return onLoad!(username);
    if (gate != null) await gate!.future;
    return _userInfo;
  }
}

Widget _buildTestApp({
  required UserRepository userRepository,
  int? currentUserUid = 1001,
  AppDesignStyle style = AppDesignStyle.material,
}) {
  final router = GoRouter(
    initialLocation: '${Routes.USER}?uid=2002',
    routes: buildRoutes(),
  );
  return ToastificationWrapper(
    child: ProviderScope(
      overrides: [
        userRepositoryProvider.overrideWithValue(userRepository),
        currentLoginUidProvider.overrideWith((_) async => currentUserUid),
      ],
      child: AppDesignStyleScope(
        style: style,
        nativeLiquidGlassSupported: false,
        macTitlebarInset: 0,
        child: MaterialApp.router(routerConfig: router),
      ),
    ),
  );
}

void main() {
  testWidgets('财富以金银铜图标精简显示', (tester) async {
    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人', money: 212453),
    );
    await tester.pumpWidget(_buildTestApp(userRepository: repo));
    await tester.pumpAndSettle();

    expect(find.text('财富'), findsOneWidget);
    expect(find.text('21\u2060\uFFFC 24\u2060\uFFFC'), findsOneWidget);
  });

  testWidgets('查看他人主页时顶栏显示发送短消息按钮，点击后经由生产路由预填对方 UID', (tester) async {
    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人', group: '正式会员'),
    );
    await tester.pumpWidget(_buildTestApp(userRepository: repo));
    await tester.pumpAndSettle();

    final sendButton = find.byTooltip('发送短消息');
    expect(sendButton, findsOneWidget);

    await tester.tap(sendButton);
    await tester.pumpAndSettle();

    expect(find.byType(SendMessagePage), findsOneWidget);
    expect(find.widgetWithText(InputChip, '2002'), findsOneWidget);
  });

  testWidgets('查看自己主页时顶栏不显示发送短消息按钮', (tester) async {
    final repo = _FakeUserRepository(
      const UserInfo(uid: 1001, username: '我自己', group: '正式会员'),
    );
    await tester.pumpWidget(_buildTestApp(userRepository: repo));
    await tester.pumpAndSettle();

    expect(find.byTooltip('发送短消息'), findsNothing);
  });

  testWidgets('用户信息加载中不显示发送短消息按钮，加载完成后出现', (tester) async {
    final gate = Completer<void>();
    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人'),
      gate: gate,
    );
    await tester.pumpWidget(_buildTestApp(userRepository: repo));
    await tester.pump();
    await tester.pump();

    expect(find.byTooltip('发送短消息'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.byTooltip('发送短消息'), findsOneWidget);
  });

  testWidgets('点击用户名与 UID 可分别复制到剪贴板', (tester) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<Object?, Object?>;
            copied.add('${args['text']}');
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人'),
    );
    await tester.pumpWidget(_buildTestApp(userRepository: repo));
    await tester.pumpAndSettle();

    try {
      await tester.tap(find.byTooltip('点击复制 UID'));
      await tester.pump();
      await tester.tap(find.byTooltip('点击复制用户名'));
      await tester.pump();

      expect(copied, ['2002', '艾泽拉斯旅人']);
    } finally {
      await cleanUpToasts(tester);
    }
  });

  testWidgets('Apple 风格加载失败点击重试时展示加载指示器而非空白资料页', (tester) async {
    var attempts = 0;
    final retryGate = Completer<UserInfo>();
    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人'),
      onLoad: (_) {
        attempts++;
        if (attempts == 1) {
          return Future<UserInfo>.error(StateError('network down'));
        }
        return retryGate.future;
      },
    );

    await tester.pumpWidget(
      _buildTestApp(userRepository: repo, style: AppDesignStyle.apple),
    );
    await tester.pumpAndSettle();

    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.byType(AppActivityIndicator), findsOneWidget);
    expect(find.text('发布的主题'), findsNothing);

    retryGate.complete(const UserInfo(uid: 2002, username: '艾泽拉斯旅人'));
    await tester.pumpAndSettle();

    expect(find.text('艾泽拉斯旅人'), findsWidgets);
    expect(find.text('发布的主题'), findsOneWidget);
  });

  test('UserInfoNotifier 在请求返回前被释放时返回初始状态且不抛异常', () async {
    final gate = Completer<void>();
    final repo = _FakeUserRepository(
      const UserInfo(uid: 2002, username: '艾泽拉斯旅人'),
      gate: gate,
    );
    final container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repo)],
    );

    final query = (uid: '2002', username: null);
    final future = container.read(userInfoProvider(query).notifier).load();
    container.dispose();
    gate.complete();

    final result = await future;
    expect(result.uid, 0);
    expect(result.isLoading, isFalse);
  });
}
