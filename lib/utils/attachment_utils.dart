import 'package:path/path.dart' as p;

/// NGA 附件类型分类（用于发帖上传、插入标签与楼层附件渲染）。
enum NgaAttachmentKind { image, audio, file }

const Set<String> ngaImageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
  'heif',
};

/// 与内容解析器保持一致的常见音频扩展名（NGA 官方重点支持 mp3 / aac / ogg）。
const Set<String> ngaAudioExtensions = {
  'mp3',
  'aac',
  'ogg',
  'm4a',
  'wav',
  'flac',
};

/// 从本地路径、文件名或 URL 中提取小写扩展名（不含 `.`），提取不到返回空串。
String extractAttachmentExtension(String? pathOrUrl) {
  if (pathOrUrl == null || pathOrUrl.trim().isEmpty) return '';
  var value = pathOrUrl.trim();
  final queryIndex = value.indexOf('?');
  if (queryIndex != -1) value = value.substring(0, queryIndex);
  final hashIndex = value.indexOf('#');
  if (hashIndex != -1) value = value.substring(0, hashIndex);
  final dotIndex = value.lastIndexOf('.');
  final slashIndex = value.lastIndexOf('/');
  final backslashIndex = value.lastIndexOf(r'\');
  final sepIndex = slashIndex > backslashIndex ? slashIndex : backslashIndex;
  if (dotIndex <= sepIndex || dotIndex + 1 >= value.length) return '';
  return value.substring(dotIndex + 1).toLowerCase();
}

/// 按服务端字段与扩展名判断 NGA 附件类别。
///
/// - 显式 [isImgFlag] 为 `true` 或 `type == 'img'` 判定为图片；
/// - `type == 'audio'` 或命中 [ngaAudioExtensions] 判定为音频；
/// - 显式 [isImgFlag] 为 `false` 时即使扩展名像图片也不按图片处理（以服务端为准）。
NgaAttachmentKind resolveNgaAttachmentKind({
  String? type,
  String? ext,
  String? pathOrUrl,
  bool? isImgFlag,
}) {
  final normalizedType = type?.trim().toLowerCase() ?? '';
  if (isImgFlag == true || normalizedType == 'img') {
    return NgaAttachmentKind.image;
  }
  if (normalizedType == 'audio') {
    return NgaAttachmentKind.audio;
  }

  final normalizedExt = (ext != null && ext.trim().isNotEmpty)
      ? ext.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '')
      : extractAttachmentExtension(pathOrUrl);

  if (ngaAudioExtensions.contains(normalizedExt)) {
    return NgaAttachmentKind.audio;
  }
  if (isImgFlag != false && ngaImageExtensions.contains(normalizedExt)) {
    return NgaAttachmentKind.image;
  }
  return NgaAttachmentKind.file;
}

/// 对齐 NGA 网页版 `postfunc.rawUrlEncode`，用于 `attachment_file1_url_utf8_name`。
///
/// 保留 ASCII 字母与数字，其余单字节转为 `%xx`，非单字节字符按 UTF-8 百分号编码。
String encodeNgaAttachmentFileName(String fileName) {
  final buffer = StringBuffer();
  for (final rune in fileName.runes) {
    if (rune > 255) {
      buffer.write(Uri.encodeComponent(String.fromCharCode(rune)));
    } else if ((rune >= 48 && rune <= 57) ||
        (rune >= 65 && rune <= 90) ||
        (rune >= 97 && rune <= 122)) {
      buffer.writeCharCode(rune);
    } else {
      buffer.write('%${rune.toRadixString(16).padLeft(2, '0')}');
    }
  }
  return buffer.toString();
}

/// 安全解码 NGA 附件返回的 `url_utf8_org_name`；解码失败时回退原文本。
String decodeNgaAttachmentFileName(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '';
  final trimmed = raw.trim();
  try {
    return Uri.decodeComponent(trimmed);
  } catch (_) {
    return trimmed;
  }
}

/// 格式化 NGA 接口返回的附件大小（单位为 KB）。
String? formatAttachmentSizeKb(int? sizeKb) {
  if (sizeKb == null || sizeKb <= 0) return null;
  if (sizeKb < 1024) return '$sizeKb KB';
  final mb = sizeKb / 1024;
  return '${mb.toStringAsFixed(mb >= 10 ? 1 : 2)} MB';
}

/// 对齐 NGA 网页版 `js_postfunc_v2.js` 中 `attach.php` 的 `error_code` 文案映射。
String? mapNgaAttachUploadErrorCode(int? code) => switch (code) {
  1 => '附件上传关闭',
  2 => '附件上传版面错误',
  3 => '账号验证超时，请重新进入页面后重试',
  4 => '文件上传错误，请重试或回报管理员',
  5 => '无上传文件',
  6 => '不支持的文件类型',
  7 => '附件名过长',
  8 => '附件说明过长',
  9 => '附件过大',
  10 => '无法创建临时文件，请重试或回报管理员',
  13 => '发帖数超过 5 方可上传附件',
  100 => '未知错误，请回报管理员',
  _ => null,
};

String _normalizeRelativeAttachmentUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('./') ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://')) {
    return trimmed;
  }
  if (trimmed.startsWith('/')) {
    return '.$trimmed';
  }
  return './$trimmed';
}

/// 构造普通附件的 UBB 标签：`[attach]./mon_...[/attach]`。
String buildNgaAttachTag(String url) {
  final normalized = _normalizeRelativeAttachmentUrl(url);
  return '[attach]$normalized[/attach]';
}

/// 构造音频播放器的 UBB 标签：`[flash=audio]./mon_...[/flash]`。
String buildNgaAudioFlashTag(String url) {
  final normalized = _normalizeRelativeAttachmentUrl(url);
  return '[flash=audio]$normalized[/flash]';
}

/// 从附件字段中提取展示名（对齐 NGA 网页版优先使用服务端文件名 `name` / URL 文件名）。
String resolveAttachmentDisplayName({
  String? urlUtf8OrgName,
  String? name,
  String? attachUrl,
}) {
  if (name != null && name.trim().isNotEmpty) return name.trim();
  if (attachUrl != null && attachUrl.trim().isNotEmpty) {
    final base = p.basename(attachUrl.trim());
    if (base.isNotEmpty && base != '.' && base != '/') return base;
  }
  final decoded = decodeNgaAttachmentFileName(urlUtf8OrgName);
  if (decoded.isNotEmpty) return decoded;
  return '附件';
}
