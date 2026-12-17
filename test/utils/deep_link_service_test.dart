import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/my_app.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/utils/deep_link_service.dart';
import 'package:flutter_nga/utils/route.dart';

import '../test_utils/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppLinksStatus', () {
    test('未支持平台（Android 11 及以下）展示通用引导文案', () {
      const status = AppLinksStatus.unsupported;
      expect(status.supported, isFalse);
      expect(status.subtitle, contains('NGA'));
    });

    test('Android 12+ 区分关闭总开关、未勾选域名和已启用域名', () {
      final disabled = AppLinksStatus.fromMap(const {
        'supported': true,
        'linkHandlingAllowed': false,
        'approvedCount': 0,
        'totalCount': 6,
      });
      expect(disabled.subtitle, contains('已关闭'));

      final noneApproved = AppLinksStatus.fromMap(const {
        'supported': true,
        'linkHandlingAllowed': true,
        'approvedCount': 0,
        'totalCount': 6,
      });
      expect(noneApproved.subtitle, contains('尚未勾选'));

      final partialApproved = AppLinksStatus.fromMap(const {
        'supported': true,
        'linkHandlingAllowed': true,
        'approvedCount': 4,
        'totalCount': 6,
      });
      expect(partialApproved.subtitle, contains('4/6'));
    });
  });

  group('DeepLinkController', () {
    test('未就绪时暂存冷启动链接并在 markReady 后一次性消费', () {
      final dispatched = <String>[];
      final controller = DeepLinkController(onDispatch: dispatched.add);

      controller.handleIncomingLink('https://bbs.nga.cn/read.php?tid=100');
      expect(dispatched, isEmpty);
      expect(controller.pendingLink, 'https://bbs.nga.cn/read.php?tid=100');

      // 就绪前又收到更新链接时保留最新一条
      controller.handleIncomingLink('https://ngabbs.com/read.php?tid=200');
      expect(dispatched, isEmpty);

      controller.markReady();
      expect(dispatched, ['https://ngabbs.com/read.php?tid=200']);
      expect(controller.pendingLink, isNull);

      // 重复调用 markReady 不重复派发
      controller.markReady();
      expect(dispatched, ['https://ngabbs.com/read.php?tid=200']);
    });

    test('就绪后收到的热启动链接立即派发，忽略空白链接', () {
      final dispatched = <String>[];
      final controller = DeepLinkController(onDispatch: dispatched.add);

      controller.markReady();
      controller.handleIncomingLink('   ');
      controller.handleIncomingLink(null);
      expect(dispatched, isEmpty);

      controller.handleIncomingLink('  https://nga.178.com/thread.php?fid=-7 ');
      expect(dispatched, ['https://nga.178.com/thread.php?fid=-7']);
    });
  });

  group('DeepLinkService channel', () {
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      DeepLinkService.setLinkListener(null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeepLinkService.channel, null);
    });

    test('在 Android 上正确调用原生通道方法', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeepLinkService.channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'getInitialLink' => 'https://bbs.nga.cn/read.php?tid=42',
              'openAppLinksSettings' => true,
              'openInExternalBrowser' => true,
              'getAppLinksStatus' => {
                'supported': true,
                'linkHandlingAllowed': true,
                'approvedCount': 2,
                'totalCount': 6,
              },
              _ => null,
            };
          });

      expect(
        await DeepLinkService.getInitialLink(),
        'https://bbs.nga.cn/read.php?tid=42',
      );
      expect(await DeepLinkService.openAppLinksSettings(), isTrue);
      expect(
        await DeepLinkService.openInExternalBrowser('https://bbs.nga.cn'),
        isTrue,
      );
      expect(
        await DeepLinkService.getAppLinksStatus(),
        const AppLinksStatus(
          supported: true,
          linkHandlingAllowed: true,
          approvedCount: 2,
          totalCount: 6,
        ),
      );
      expect(calls.map((c) => c.method).toList(), [
        'getInitialLink',
        'openAppLinksSettings',
        'openInExternalBrowser',
        'getAppLinksStatus',
      ]);
    });

    test('非 Android 平台静默降级不调用原生通道', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      var called = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeepLinkService.channel, (call) async {
            called = true;
            return null;
          });

      expect(await DeepLinkService.getInitialLink(), isNull);
      expect(await DeepLinkService.openAppLinksSettings(), isFalse);
      expect(
        await DeepLinkService.openInExternalBrowser('https://bbs.nga.cn'),
        isFalse,
      );
      expect(
        await DeepLinkService.getAppLinksStatus(),
        AppLinksStatus.unsupported,
      );
      expect(called, isFalse);
    });
  });

  group('dispatchDeepLink', () {
    testWidgets('压栈打开帖子与版面、对栈顶同地址去重，不支持的路径走外部浏览器兜底', (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final router = GoRouter(
        navigatorKey: navigatorKey,
        initialLocation: Routes.HOME,
        routes: [
          GoRoute(
            path: Routes.HOME,
            builder: (context, state) => const Text('HOME'),
          ),
          GoRoute(
            path: Routes.TOPIC_DETAIL,
            builder: (context, state) => Text(
              'TOPIC:${state.uri.queryParameters['tid']}:${state.uri.queryParameters['page'] ?? '1'}',
            ),
          ),
          GoRoute(
            path: Routes.FORUM_DETAIL,
            builder: (context, state) => Text(
              'FORUM:${state.uri.queryParameters['fid']}:${state.uri.queryParameters['type']}',
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);

      final fallbackUris = <Uri>[];

      // 打开帖子并透传页码
      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://bbs.nga.cn/read.php?tid=12345&page=4',
        onUnsupportedLink: fallbackUris.add,
      );
      await tester.pumpAndSettle();
      expect(find.text('TOPIC:12345:4'), findsOneWidget);
      expect(router.canPop(), isTrue);

      // 重复收到同一链接时不重复压栈
      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://ngabbs.com/read.php?tid=12345&page=4',
        onUnsupportedLink: fallbackUris.add,
      );
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);

      // 打开合集版面
      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://nga.178.com/thread.php?stid=88',
        onUnsupportedLink: fallbackUris.add,
      );
      await tester.pumpAndSettle();
      expect(find.text('FORUM:88:1'), findsOneWidget);

      // 不支持的 NGA 路径交给外部浏览器兜底
      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://bbs.nga.cn/nuke.php?func=message',
        onUnsupportedLink: fallbackUris.add,
      );
      expect(fallbackUris, [
        Uri.parse('https://bbs.nga.cn/nuke.php?func=message'),
      ]);
    });

    testWidgets('read.php?tid=...&pid=... 按 replyOpenMode 决定定位原帖或单条回复模式', (
      tester,
    ) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final router = GoRouter(
        navigatorKey: navigatorKey,
        initialLocation: Routes.HOME,
        routes: [
          GoRoute(
            path: Routes.HOME,
            builder: (context, state) => const Text('HOME'),
          ),
          GoRoute(
            path: Routes.TOPIC_DETAIL,
            builder: (context, state) => Text(
              'TOPIC:${state.uri.queryParameters['tid']}:${state.uri.queryParameters['pid']}:${state.uri.queryParameters['onlyPost'] ?? '0'}',
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://bbs.nga.cn/read.php?tid=47983700&pid=890779490',
        replyOpenMode: ReplyOpenMode.locateInTopic,
      );
      await tester.pumpAndSettle();
      expect(find.text('TOPIC:47983700:890779490:0'), findsOneWidget);

      dispatchDeepLink(
        router: router,
        navigatorState: navigatorKey.currentState,
        link: 'https://bbs.nga.cn/read.php?tid=47983700&pid=890779490',
        replyOpenMode: ReplyOpenMode.singleReply,
      );
      await tester.pumpAndSettle();
      expect(find.text('TOPIC:47983700:890779490:1'), findsOneWidget);
    });
  });

  group('SettingsPage 默认打开链接入口', () {
    setUp(() {
      setUpTestPreferences();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeepLinkService.channel, null);
    });

    testWidgets('Android 显示默认打开链接状态并支持跳转系统设置', (tester) async {
      var openedSettingsCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DeepLinkService.channel, (call) async {
            if (call.method == 'getAppLinksStatus') {
              return {
                'supported': true,
                'linkHandlingAllowed': true,
                'approvedCount': 3,
                'totalCount': 6,
              };
            }
            if (call.method == 'openAppLinksSettings') {
              openedSettingsCount++;
              return true;
            }
            return null;
          });

      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: SettingsPage())),
      );
      await tester.pumpAndSettle();

      expect(find.text('默认打开链接'), findsOneWidget);
      expect(find.textContaining('已启用 3/6 个 NGA 域名'), findsOneWidget);

      await tester.tap(find.text('默认打开链接'));
      await tester.pumpAndSettle();
      expect(openedSettingsCount, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('非 Android 平台不展示默认打开链接设置项', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: SettingsPage())),
      );
      await tester.pumpAndSettle();

      expect(find.text('默认打开链接'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
