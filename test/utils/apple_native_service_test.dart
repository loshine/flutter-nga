import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/utils/apple_native_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(AppleNativeService.channel, null);
    AppleNativeService.resetForTesting();
    debugDefaultTargetPlatformOverride = null;
  });

  test('isLiquidGlassSupported returns false without channel call on non-Apple platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var invoked = false;
    messenger.setMockMethodCallHandler(AppleNativeService.channel, (
      call,
    ) async {
      invoked = true;
      return true;
    });

    expect(await AppleNativeService.isLiquidGlassSupported(), isFalse);
    expect(invoked, isFalse);
  });

  test('isLiquidGlassSupported queries native channel once and caches result on Apple platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    var calls = 0;
    messenger.setMockMethodCallHandler(AppleNativeService.channel, (
      call,
    ) async {
      if (call.method == 'isLiquidGlassSupported') {
        calls++;
        return true;
      }
      return null;
    });

    expect(await AppleNativeService.isLiquidGlassSupported(), isTrue);
    expect(await AppleNativeService.isLiquidGlassSupported(), isTrue);
    expect(calls, 1);
  });

  test('setMacWindowStyle sends appleStyle flag and falls back to 72.0 / 0.0 when native returns null', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final recordedArgs = <Object?>[];
    double? mockResult = 78.0;

    messenger.setMockMethodCallHandler(AppleNativeService.channel, (
      call,
    ) async {
      if (call.method == 'setWindowStyle') {
        recordedArgs.add(call.arguments);
        return mockResult;
      }
      return null;
    });

    expect(await AppleNativeService.setMacWindowStyle(appleStyle: true), 78.0);
    expect(recordedArgs.last, {'appleStyle': true});

    mockResult = null;
    expect(await AppleNativeService.setMacWindowStyle(appleStyle: true), 72.0);
    expect(await AppleNativeService.setMacWindowStyle(appleStyle: false), 0.0);
  });

  test(
    'forwards native traffic light inset and menu navigate callbacks on macOS',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final insets = <double>[];
      final routes = <String>[];

      AppleNativeService.setTrafficLightInsetListener(insets.add);
      AppleNativeService.setMenuNavigateListener(routes.add);

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        AppleNativeService.channel.name,
        codec.encodeMethodCall(
          const MethodCall('onTrafficLightInsetChanged', 74.5),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        AppleNativeService.channel.name,
        codec.encodeMethodCall(const MethodCall('onMenuNavigate', '/search')),
        (_) {},
      );

      expect(insets, [74.5]);
      expect(routes, ['/search']);
    },
  );

  test('isReduceTransparencyEnabled returns false without channel call on non-Apple platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var invoked = false;
    messenger.setMockMethodCallHandler(AppleNativeService.channel, (
      call,
    ) async {
      invoked = true;
      return true;
    });

    expect(await AppleNativeService.isReduceTransparencyEnabled(), isFalse);
    expect(invoked, isFalse);
  });

  test(
    'isReduceTransparencyEnabled queries native channel on iOS and macOS',
    () async {
      var mockValue = true;
      messenger.setMockMethodCallHandler(AppleNativeService.channel, (
        call,
      ) async {
        if (call.method == 'isReduceTransparencyEnabled') {
          return mockValue;
        }
        return null;
      });

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(await AppleNativeService.isReduceTransparencyEnabled(), isTrue);

      mockValue = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(await AppleNativeService.isReduceTransparencyEnabled(), isFalse);
    },
  );

  test(
    'forwards native reduce transparency updates on both iOS and macOS',
    () async {
      const codec = StandardMethodCodec();
      final updates = <bool>[];

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      AppleNativeService.setReduceTransparencyListener(updates.add);
      await messenger.handlePlatformMessage(
        AppleNativeService.channel.name,
        codec.encodeMethodCall(
          const MethodCall('onReduceTransparencyChanged', true),
        ),
        (_) {},
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      AppleNativeService.setReduceTransparencyListener(updates.add);
      await messenger.handlePlatformMessage(
        AppleNativeService.channel.name,
        codec.encodeMethodCall(
          const MethodCall('onReduceTransparencyChanged', false),
        ),
        (_) {},
      );

      expect(updates, [true, false]);
    },
  );

  test('forwards native macOS menu commands and syncs menu state', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final commands = <String>[];
    final syncedPayloads = <Object?>[];

    messenger.setMockMethodCallHandler(AppleNativeService.channel, (
      call,
    ) async {
      if (call.method == 'updateMenuState') {
        syncedPayloads.add(call.arguments);
      }
      return null;
    });

    AppleNativeService.setMenuCommandListener(commands.add);
    const codec = StandardMethodCodec();
    await messenger.handlePlatformMessage(
      AppleNativeService.channel.name,
      codec.encodeMethodCall(
        const MethodCall('onMenuCommand', AppleMenuCommand.toggleSidebar),
      ),
      (_) {},
    );
    expect(commands, [AppleMenuCommand.toggleSidebar]);

    const menuState = AppleMenuState(
      canNewPost: true,
      newPostLabel: '回复主题',
      canCloseDetail: true,
      canToggleSidebar: true,
      sidebarCollapsed: true,
      canRefresh: true,
      canPrevPage: true,
      canNextPage: false,
      canJumpPage: true,
    );
    await AppleNativeService.updateMacMenuState(menuState);
    expect(syncedPayloads, [menuState.toMap()]);
  });
}
