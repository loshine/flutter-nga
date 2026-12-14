import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/deep_link_service.dart';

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
}
