import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_nga/utils/deep_link_service.dart';
import 'package:flutter_nga/utils/route.dart';

/// 封装 Android 原生的未读消息后台检查与系统通知（`UnreadNotifications.kt`）。
///
/// 非 Android 平台或未注册原生通道（如单元测试）时均安全降级。
abstract final class UnreadNotificationService {
  static const MethodChannel channel = MethodChannel(
    'io.github.loshine.flutternga/unread_notification',
  );

  static bool get isSupported => DeepLinkService.isAndroid;

  /// 开启后台检查，或用新的账号、网络配置和间隔更新已开启的检查。
  static Future<void> enable({
    required String uid,
    required String cookie,
    required String baseUrl,
    required String userAgent,
    required int intervalMinutes,
  }) => _invoke<void>('enable', {
    'uid': uid,
    'cookie': cookie,
    'baseUrl': baseUrl,
    'userAgent': userAgent,
    'intervalMinutes': intervalMinutes,
  });

  /// 停止后台检查，并删除原生端保存的登录信息。
  static Future<void> disable() => _invoke<void>('disable');

  /// 把 App 内刷新到的未读数告诉后台检查，只有之后新增的才会通知。
  static Future<void> updateBaseline({
    required int uid,
    required int notifications,
    required int messages,
  }) => _invoke<void>('updateBaseline', {
    'uid': '$uid',
    'notifications': notifications,
    'messages': messages,
  });

  /// 需要时弹出系统授权框，返回最终能否发送通知。
  static Future<bool> requestPermission() async =>
      await _invoke<bool>('requestPermission') ?? false;

  /// 打开系统的应用通知设置。
  static Future<bool> openSettings() async =>
      await _invoke<bool>('openSettings') ?? false;

  /// 点击通知时原生端经深链通道传来的链接对应的页面，其他链接返回 null。
  static String? routeForLink(String link) => switch (link) {
    'fnga://notifications' => Routes.NOTIFICATIONS,
    'fnga://messages' => Routes.CONVERSATIONS,
    _ => null,
  };

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!isSupported) return null;
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (err) {
      debugPrint('未读通知: $method 失败: $err');
      return null;
    }
  }
}
