import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android 12+ 系统「默认打开」域名授权状态快照。
@immutable
class AppLinksStatus {
  const AppLinksStatus({
    required this.supported,
    this.linkHandlingAllowed = false,
    this.approvedCount = 0,
    this.totalCount = 0,
  });

  static const unsupported = AppLinksStatus(supported: false);

  /// 当前系统是否支持查询 Android 12+（API 31+）域名验证状态。
  final bool supported;

  /// 系统设置中的「打开受支持的链接」总开关是否开启。
  final bool linkHandlingAllowed;

  /// 已通过或用户手动勾选的域名数量。
  final int approvedCount;

  /// 清单中声明的全部域名数量。
  final int totalCount;

  /// 用于设置页展示的简明状态描述。
  String get subtitle {
    if (!supported) {
      return '管理支持直接用本应用打开的 NGA 网页链接';
    }
    if (!linkHandlingAllowed) {
      return '系统默认打开已关闭 · 点击前往系统设置开启';
    }
    if (totalCount > 0 && approvedCount > 0) {
      return '已启用 $approvedCount/$totalCount 个 NGA 域名 · 点击前往系统设置';
    }
    return '尚未勾选 NGA 域名 · 点击前往系统设置添加链接';
  }

  factory AppLinksStatus.fromMap(Map<Object?, Object?>? map) {
    if (map == null || map['supported'] != true) {
      return unsupported;
    }
    return AppLinksStatus(
      supported: true,
      linkHandlingAllowed: map['linkHandlingAllowed'] == true,
      approvedCount: (map['approvedCount'] as num?)?.toInt() ?? 0,
      totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppLinksStatus &&
          other.supported == supported &&
          other.linkHandlingAllowed == linkHandlingAllowed &&
          other.approvedCount == approvedCount &&
          other.totalCount == totalCount;

  @override
  int get hashCode =>
      Object.hash(supported, linkHandlingAllowed, approvedCount, totalCount);
}

/// 封装 Android 原生应用链接（Deep Link）桥接能力。
///
/// 非 Android 平台或未注册原生通道（如单元测试）时均安全降级。
abstract final class DeepLinkService {
  static const MethodChannel channel = MethodChannel(
    'io.github.loshine.flutternga/deep_link',
  );

  static ValueChanged<String>? _linkListener;

  /// 当前宿主是否为真实 Android 平台（排除 Web）。
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 注册热启动新链接回调（传入 `null` 解绑）。
  static void setLinkListener(ValueChanged<String>? listener) {
    _linkListener = listener;
    if (!isAndroid) return;
    channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method == 'onLink') {
                final link = call.arguments as String?;
                if (link != null && link.isNotEmpty) {
                  _linkListener?.call(link);
                }
              }
            },
    );
  }

  /// 获取冷启动携带的初始链接（原生端消费一次后清空）。
  static Future<String?> getInitialLink() async {
    if (!isAndroid) return null;
    try {
      final link = await channel.invokeMethod<String>('getInitialLink');
      if (link == null || link.isEmpty) return null;
      return link;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 跳转到 Android 系统「默认打开」或应用详情页。
  static Future<bool> openAppLinksSettings() async {
    if (!isAndroid) return false;
    try {
      return await channel.invokeMethod<bool>('openAppLinksSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 查询 Android 12+「默认打开」域名勾选状态。
  static Future<AppLinksStatus> getAppLinksStatus() async {
    if (!isAndroid) return AppLinksStatus.unsupported;
    try {
      final raw = await channel.invokeMethod<Map<Object?, Object?>>(
        'getAppLinksStatus',
      );
      return AppLinksStatus.fromMap(raw);
    } on MissingPluginException {
      return AppLinksStatus.unsupported;
    } on PlatformException {
      return AppLinksStatus.unsupported;
    }
  }

  /// 通过原生显式排除本应用自身后使用外部浏览器打开 [url]。
  static Future<bool> openInExternalBrowser(String url) async {
    if (!isAndroid) return false;
    try {
      return await channel.invokeMethod<bool>('openInExternalBrowser', url) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// 协调深链的冷启动暂存与热启动即时分发，确保在应用完成初始化进入首页后再跳转。
class DeepLinkController {
  DeepLinkController({required this.onDispatch});

  final void Function(String link) onDispatch;
  bool _isReady = false;
  String? _pendingLink;

  bool get isReady => _isReady;

  @visibleForTesting
  String? get pendingLink => _pendingLink;

  /// 接收外部传入的链接：初始化未完成时暂存（覆盖旧值），就绪后立即分发。
  void handleIncomingLink(String? link) {
    final trimmed = link?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    if (!_isReady) {
      _pendingLink = trimmed;
      return;
    }
    onDispatch(trimmed);
  }

  /// 标记路由已离开启动页并完成初始化，若有挂起的初始链接则立即消费。
  void markReady() {
    if (_isReady) return;
    _isReady = true;
    final link = _pendingLink;
    _pendingLink = null;
    if (link != null) {
      onDispatch(link);
    }
  }
}
