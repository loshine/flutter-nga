import 'package:flutter/services.dart';

import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/external_browser.dart';

/// 复制链接并提示；[label] 是链接的叫法，如「帖子链接」。
Future<void> copyLink(String url, {required String label}) async {
  await Clipboard.setData(ClipboardData(text: url));
  AppToast.success('已复制$label');
}

/// 在外部浏览器打开链接，失败时提示。
Future<void> openLinkInBrowser(String url) async {
  final opened = await openInExternalBrowser(Uri.parse(url));
  if (!opened) AppToast.error('无法打开浏览器');
}
