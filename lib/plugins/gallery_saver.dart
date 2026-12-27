import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 鸿蒙端的相册保存插件，其他平台使用 gal。
class GallerySaver {
  static const _channel = MethodChannel(
    'io.github.loshine.flutternga.gallery_saver/plugin',
  );

  /// 弹出系统确认框，把 [bytes] 以 [name]（不含扩展名）保存到相册。
  ///
  /// 用户取消时返回 false，失败时抛出 [PlatformException]。
  static Future<bool> save(Uint8List bytes, {required String name}) async {
    final extension = imageExtensionFromBytes(bytes);
    final directory = await (await getTemporaryDirectory()).createTemp(
      'gallery_',
    );
    try {
      final file = File(p.join(directory.path, '$name.$extension'));
      await file.writeAsBytes(bytes, flush: true);
      return await _channel.invokeMethod<bool>('save', {
            'path': file.path,
            'title': name,
            'extension': extension,
          }) ??
          false;
    } finally {
      await directory.delete(recursive: true);
    }
  }
}

/// 按文件头判断图片扩展名，识别不出时按 jpg 处理。
///
/// 系统会校验内容与扩展名是否一致，而图床地址的扩展名不一定准确。
@visibleForTesting
String imageExtensionFromBytes(Uint8List bytes) {
  bool matches(int offset, String signature) =>
      bytes.length >= offset + signature.length &&
      String.fromCharCodes(bytes, offset, offset + signature.length) ==
          signature;

  if (matches(1, 'PNG')) return 'png';
  if (matches(0, 'GIF8')) return 'gif';
  if (matches(0, 'RIFF') && matches(8, 'WEBP')) return 'webp';
  if (matches(0, 'BM')) return 'bmp';
  return 'jpg';
}
