import 'package:url_launcher/url_launcher.dart';

import 'package:flutter_nga/utils/deep_link_service.dart';

/// 在外部浏览器中打开链接。
///
/// Android 端在用户启用「默认打开 NGA 链接」后，普通 `launchUrl` 可能会把
/// NGA 链接再次路由回 FNGA 自身形成循环，因此对 `http`/`https` 链接优先通过
/// 原生排除自身包名后再拉起外部浏览器，其余平台回落到 `url_launcher`。
Future<bool> openInExternalBrowser(Uri uri) async {
  final scheme = uri.scheme.toLowerCase();
  if (DeepLinkService.isAndroid && (scheme == 'http' || scheme == 'https')) {
    final openedByNative = await DeepLinkService.openInExternalBrowser(
      uri.toString(),
    );
    if (openedByNative) return true;
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
