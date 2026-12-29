import 'package:path/path.dart' as p;

import 'package:flutter_nga/utils/picture_utils.dart';

export 'package:flutter_nga/utils/picture_utils.dart' show ngaVideoExtensions;

/// NGA 附件类型分类（用于发帖上传、插入标签与楼层附件渲染）。
enum NgaAttachmentKind { image, audio, file }

/// 帖子内联视频的播放模式（对齐 NGA 网页端 `js_bbscode_core.js` `parseFlash` 分流规则）。
enum NgaVideoPlayMode {
  /// 动图转 MP4（`*.gif.mp4`）：无控制条、静音、滚入视口自动循环播放。
  autoplayLoop,

  /// 实况图（`*.mp.mp4`）或 `< 1024 KB` 的站内短视频：无控制条、静音、滚入视口自动播放一次，点击可呼出控制条。
  autoplayOnce,

  /// `>= 1024 KB` 站内视频或外链直链视频：标准带控制条播放器，不自动播放。
  standardPlayer;

  bool get isAutoplay => this == autoplayLoop || this == autoplayOnce;
  bool get isLooping => this == autoplayLoop;

  String get htmlAttr => switch (this) {
    NgaVideoPlayMode.autoplayLoop => 'loop',
    NgaVideoPlayMode.autoplayOnce => 'auto',
    NgaVideoPlayMode.standardPlayer => 'controls',
  };

  static NgaVideoPlayMode fromHtmlAttr(String? value) {
    return switch (value?.trim().toLowerCase()) {
      'loop' => NgaVideoPlayMode.autoplayLoop,
      'auto' => NgaVideoPlayMode.autoplayOnce,
      _ => NgaVideoPlayMode.standardPlayer,
    };
  }
}

/// 判断 [url] 是否为可直接交给原生视频播放器播放的视频直链。
bool isDirectVideoUrl(String? url) {
  if (url == null || url.trim().isEmpty) return false;
  final cleaned = stripNgaVideoThumbSuffix(url);
  final ext = extractAttachmentExtension(cleaned);
  return ngaVideoExtensions.contains(ext);
}

/// 按 NGA 规则决定内联视频的播放模式：
/// - 站外视频：统一走 [NgaVideoPlayMode.standardPlayer]；
/// - 站内 `*.gif.mp4`：[NgaVideoPlayMode.autoplayLoop]；
/// - 站内 `*.mp.mp4` 或 `< 1024 KB` 的视频：[NgaVideoPlayMode.autoplayOnce]；
/// - 其余（`>= 1024 KB` 或无法解析体积）：[NgaVideoPlayMode.standardPlayer]。
NgaVideoPlayMode resolveNgaVideoPlayMode(
  String url, {
  required bool isExternal,
  NgaAttachmentMeta? meta,
}) {
  if (isExternal) return NgaVideoPlayMode.standardPlayer;
  final cleaned = stripNgaVideoThumbSuffix(url)
      .split('#')
      .first
      .split('?')
      .first;
  final lower = cleaned.toLowerCase();
  if (lower.endsWith('.gif.mp4')) {
    return NgaVideoPlayMode.autoplayLoop;
  }
  if (lower.endsWith('.mp.mp4')) {
    return NgaVideoPlayMode.autoplayOnce;
  }
  final resolvedMeta = meta ?? parseNgaAttachmentMeta(cleaned);
  if (resolvedMeta != null &&
      resolvedMeta.sizeKb > 0 &&
      resolvedMeta.sizeKb < 1024) {
    return NgaVideoPlayMode.autoplayOnce;
  }
  return NgaVideoPlayMode.standardPlayer;
}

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

/// 常见音频扩展名有序列表（NGA 官方重点支持 mp3 / aac / ogg）。
const List<String> ngaAudioExtensionList = [
  'mp3',
  'aac',
  'ogg',
  'm4a',
  'wav',
  'flac',
];

/// 与内容解析器、附件选择器共用的音频扩展名集合。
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

/// 根据小写扩展名（不含 `.`）推断常见附件 MIME 类型。
String mimeTypeFromExtension(String ext) {
  return switch (ext.trim().toLowerCase()) {
    'mp3' => 'audio/mpeg',
    'aac' => 'audio/aac',
    'ogg' => 'audio/ogg',
    'm4a' => 'audio/mp4',
    'wav' => 'audio/wav',
    'flac' => 'audio/flac',
    'mp4' => 'video/mp4',
    'webm' => 'video/webm',
    'zip' => 'application/zip',
    'rar' => 'application/vnd.rar',
    '7z' => 'application/x-7z-compressed',
    'pdf' => 'application/pdf',
    'txt' => 'text/plain',
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    _ => 'application/octet-stream',
  };
}

/// 根据文件名或 URL 推断常见附件 MIME 类型，供系统保存与媒体播放识别。
String mimeTypeFromFileName(String fileName) =>
    mimeTypeFromExtension(extractAttachmentExtension(fileName));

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

  final trimmedExt = ext?.trim().toLowerCase() ?? '';
  final normalizedExt = trimmedExt.isNotEmpty
      ? (trimmedExt.startsWith('.') ? trimmedExt.substring(1) : trimmedExt)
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

/// 安全解码 NGA 附件返回的 `url_utf8_org_name` 或 URL 路径段；解码失败时回退原文本。
String decodeNgaAttachmentFileName(String? raw) {
  if (raw == null) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  try {
    return Uri.decodeComponent(trimmed).trim();
  } catch (_) {
    return trimmed;
  }
}

/// 从附件或音频 URL 提取可读文件名：优先取 `filename` 查询参数，其次倒序取首个非空路径段。
String extractAttachmentFileNameFromUrl(
  String? url, {
  bool checkQueryFilename = true,
}) {
  final trimmed = url?.trim() ?? '';
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return '';
  if (checkQueryFilename) {
    final queryName = decodeNgaAttachmentFileName(
      uri.queryParameters['filename'],
    );
    if (queryName.isNotEmpty) return queryName;
  }
  for (final segment in uri.pathSegments.reversed) {
    final decoded = decodeNgaAttachmentFileName(segment);
    if (decoded.isNotEmpty) return decoded;
  }
  return '';
}

/// 从本地文件选择器的 `fileName` 或 `filePath` 提取展示/上传文件名，空或非法时回退 [fallback]。
String resolveLocalAttachmentFileName({
  String? fileName,
  String? filePath,
  String fallback = '附件',
}) {
  final candidate = fileName?.trim() ?? '';
  if (candidate.isNotEmpty) {
    final base = p.basename(candidate);
    if (base.isNotEmpty && base != '.' && base != '/') return base;
  }
  final pathTrimmed = filePath?.trim() ?? '';
  if (pathTrimmed.isNotEmpty) {
    final base = p.basename(pathTrimmed);
    if (base.isNotEmpty && base != '.' && base != '/') return base;
  }
  return fallback;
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
