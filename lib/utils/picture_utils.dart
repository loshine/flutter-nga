import 'dart:math' as math;

import 'package:flutter_nga/data/core/nga_domains.dart';

const _THUMB_SUFFIX = ".thumb.jpg";
const _THUMB_S_SUFFIX = ".thumb_s.jpg";
const _THUMB_SS_SUFFIX = ".thumb_ss.jpg";
const _MEDIUM_SUFFIX = ".medium.jpg";

/// 对齐 NGA 网页端 `js_bbscode_core.js` `_ATTACH_LIB.patt`：提取附件主文件名与缩略图后缀。
final _attachPathRegex = RegExp(
  r'(?:^|/)([a-zA-Z0-9_\-]+)\.([a-zA-Z0-9_\-]+(?:\.mp4)?)'
  r'(?:\.(thumb|thumb_s|thumb_ss|medium|org|t)\.[a-zA-Z0-9]+)?$',
);

/// 对齐 NGA 网页端 `_ATTACH_LIB.pdata`：从附件主文件名解析大小、缩略图位掩码与原图宽高。
final _attachMetaRegex = RegExp(
  r'^-?[a-z0-9]+Q[a-z0-9\-]+((?:[KZXM][a-z0-9]+)+)?'
  r'(?:T([a-z0-9]+))?(?:S([a-z0-9]+)-([a-z0-9]+))?',
);

final _attachSizeTokenRegex = RegExp(r'([KZXM])([a-z0-9]+)');

/// 常见视频直链扩展名集合（供附件分流与视频缩略图后缀清洗共用）。
const Set<String> ngaVideoExtensions = {'mp4', 'webm', 'mov', 'm4v', 'ogg'};

/// NGA 附件文件名内编码的元信息（对齐 `js_bbscode_core.js` `_ATTACH_LIB.parseName`）。
class NgaAttachmentMeta {
  const NgaAttachmentMeta({
    this.sizeKb = 0,
    this.thumb = 0,
    this.width,
    this.height,
    this.thumbKind,
  });

  /// 附件大致体积（KB），无法解析时为 0。
  final int sizeKb;

  /// 服务端生成的缩略图位掩码（`64=.medium.jpg`、`32=.thumb.jpg`、`16=.thumb_s.jpg`、`8=.thumb_ss.jpg`）。
  final int thumb;

  /// 原图或视频宽度（px），无法解析时为 null。
  final int? width;

  /// 原图或视频高度（px），无法解析时为 null。
  final int? height;

  /// URL 末尾已携带的缩略图后缀类型（`medium`/`thumb`/`thumb_s`/`thumb_ss`/`org`）。
  final String? thumbKind;

  /// 对齐 NGA 网页端 `_ATTACH_LIB.thumbPx`：按最大可用清晰度返回缩略图后缀。
  String? get posterSuffix {
    if ((thumb & 64) != 0) return _MEDIUM_SUFFIX;
    if ((thumb & 32) != 0) return _THUMB_SUFFIX;
    if ((thumb & 16) != 0) return _THUMB_S_SUFFIX;
    if ((thumb & 8) != 0) return _THUMB_SS_SUFFIX;
    return null;
  }

  /// 格式化为 NGA 网页端 `[img0]` 按钮所使用的体积文本（如 `64K`、`1.5M`）。
  String? formatSizeLabel() {
    if (sizeKb <= 0) return null;
    if (sizeKb > 1024) {
      return '${(sizeKb / 1024).toStringAsFixed(1)}M';
    }
    return '${sizeKb}K';
  }
}

/// 从 NGA 附件相对路径或完整 URL 中解析文件名编码的元信息。
NgaAttachmentMeta? parseNgaAttachmentMeta(String url) {
  final cleaned = url.trim().split('#').first.split('?').first;
  if (cleaned.isEmpty) return null;
  final pathMatch = _attachPathRegex.firstMatch(cleaned);
  if (pathMatch == null) return null;

  final baseName = pathMatch.group(1) ?? '';
  final thumbKind = pathMatch.group(3);
  final metaMatch = _attachMetaRegex.firstMatch(baseName);
  if (metaMatch == null) {
    if (thumbKind == null) return null;
    return NgaAttachmentMeta(thumbKind: thumbKind);
  }

  var sizeKb = 0;
  final rawSize = metaMatch.group(1);
  if (rawSize != null) {
    for (final token in _attachSizeTokenRegex.allMatches(rawSize)) {
      final unit = token.group(1);
      final value = int.tryParse(token.group(2) ?? '', radix: 36) ?? 0;
      switch (unit) {
        case 'K':
          sizeKb += value;
        case 'Z':
          sizeKb += value * 10;
        case 'X':
          sizeKb += value * 100;
        case 'M':
          sizeKb += value * 1000;
      }
    }
  }

  final rawThumb = metaMatch.group(2);
  final thumb = rawThumb == null ? 0 : (int.tryParse(rawThumb, radix: 36) ?? 0);
  final rawW = metaMatch.group(3);
  final rawH = metaMatch.group(4);
  final width = rawW == null ? null : int.tryParse(rawW, radix: 36);
  final height = rawH == null ? null : int.tryParse(rawH, radix: 36);

  if (sizeKb == 0 &&
      width != null &&
      height != null &&
      width < 64 &&
      height < 64) {
    sizeKb = 1;
  }

  return NgaAttachmentMeta(
    sizeKb: sizeKb,
    thumb: thumb,
    width: width,
    height: height,
    thumbKind: thumbKind,
  );
}

final _videoThumbTrailRegex = RegExp(
  r'\.(thumb|thumb_s|thumb_ss|medium|org|t)\.[a-zA-Z0-9]+$',
  caseSensitive: false,
);

bool _containsVideoExtensionHint(String lowerPath) {
  for (final ext in ngaVideoExtensions) {
    if (lowerPath.contains('.$ext.')) return true;
  }
  return false;
}

bool _endsWithVideoExtension(String lowerPath) {
  for (final ext in ngaVideoExtensions) {
    if (lowerPath.endsWith('.$ext')) return true;
  }
  return false;
}

/// 清洗 NGA 视频附件 URL 末尾误带的缩略图/截图后缀（例如网页端 `[img]` 转发产出的 `.gif.mp4.org.jpg`）。
String stripNgaVideoThumbSuffix(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  final hashIndex = trimmed.indexOf('#');
  final noHash = hashIndex == -1 ? trimmed : trimmed.substring(0, hashIndex);
  final queryIndex = noHash.indexOf('?');
  final pathPart = queryIndex == -1 ? noHash : noHash.substring(0, queryIndex);
  // 绝大多数普通图片缩略图（如 `.jpg.medium.jpg`）不含视频扩展名片段，提前跳过正则替换。
  if (!_containsVideoExtensionHint(pathPart.toLowerCase())) return trimmed;
  final suffixPart = queryIndex == -1 ? '' : noHash.substring(queryIndex);
  final strippedPath = pathPart.replaceFirst(_videoThumbTrailRegex, '');
  if (strippedPath == pathPart) return trimmed;
  if (_endsWithVideoExtension(strippedPath.toLowerCase())) {
    final hashPart = hashIndex == -1 ? '' : trimmed.substring(hashIndex);
    return '$strippedPath$suffixPart$hashPart';
  }
  return trimmed;
}

/// 根据 NGA 站内视频附件 URL 的缩略图位掩码构造封面图 URL（对齐 `js_bbscode_core.js` `thumbPx`）。
String? resolveNgaVideoPosterUrl(String url, {NgaAttachmentMeta? meta}) {
  final cleanVideoUrl = stripNgaVideoThumbSuffix(url)
      .split('#')
      .first
      .split('?')
      .first;
  if (cleanVideoUrl.isEmpty) return null;
  final resolvedMeta = meta ?? parseNgaAttachmentMeta(cleanVideoUrl);
  final suffix = resolvedMeta?.posterSuffix;
  if (suffix == null) return null;
  return '$cleanVideoUrl$suffix';
}

/// 发图插入正文时可选的图片尺寸档位（对齐 `js_postfunc_v2.js` `getDispThumb`）。
class NgaImageSizeOption {
  const NgaImageSizeOption({
    required this.suffix,
    required this.label,
    required this.description,
  });

  /// 追加在附件路径末尾的后缀（原图为空串）。
  final String suffix;

  /// 选项标题（对齐网页端：`完整大小` / `640×?` / `320×240` / `130×97` / `60×45`）。
  final String label;

  /// 副标题说明。
  final String description;

  /// 生成插入正文的 `[img]...[/img]` UBB 标签。
  String buildImgTag(String attachmentUrl) {
    final trimmed = attachmentUrl.trim();
    final prefixed =
        trimmed.startsWith('./') ||
            trimmed.startsWith('http://') ||
            trimmed.startsWith('https://')
        ? trimmed
        : './$trimmed';
    return '[img]$prefixed$suffix[/img]';
  }
}

/// 根据服务端返回的 [thumb] 位掩码（缺省时回退从 [url] 文件名解析）返回可用的尺寸选项列表。
List<NgaImageSizeOption> resolveNgaImageSizeOptions({
  required String url,
  int? thumb,
}) {
  final meta = parseNgaAttachmentMeta(url);
  final effectiveThumb = (thumb != null && thumb > 0)
      ? thumb
      : (meta?.thumb ?? 0);

  final originalDesc = (meta?.width != null && meta?.height != null)
      ? '原图 · ${meta!.width}×${meta.height}'
      : '原图';

  final options = <NgaImageSizeOption>[
    NgaImageSizeOption(suffix: '', label: '完整大小', description: originalDesc),
  ];

  if (effectiveThumb <= 0) return options;

  if ((effectiveThumb & 64) != 0) {
    options.add(
      const NgaImageSizeOption(
        suffix: _MEDIUM_SUFFIX,
        label: '640×?',
        description: '中等缩略图（宽 640px）',
      ),
    );
  }
  if ((effectiveThumb & 32) != 0 || effectiveThumb == 1) {
    options.add(
      const NgaImageSizeOption(
        suffix: _THUMB_SUFFIX,
        label: '320×240',
        description: '标准缩略图（最大 320×240）',
      ),
    );
  }
  if ((effectiveThumb & 16) != 0 || effectiveThumb == 2) {
    options.add(
      const NgaImageSizeOption(
        suffix: _THUMB_S_SUFFIX,
        label: '130×97',
        description: '小缩略图（最大 130×97）',
      ),
    );
  }
  if ((effectiveThumb & 8) != 0 || effectiveThumb == 3) {
    options.add(
      const NgaImageSizeOption(
        suffix: _THUMB_SS_SUFFIX,
        label: '60×45',
        description: '微缩略图（最大 60×45）',
      ),
    );
  }

  return options;
}

/// 是否是原图模式
bool isOriginalUrl(String url) {
  bool originalMode = true;
  if (url.endsWith(_THUMB_SUFFIX) ||
      url.endsWith(_THUMB_S_SUFFIX) ||
      url.endsWith(_THUMB_SS_SUFFIX) ||
      url.endsWith(_MEDIUM_SUFFIX)) {
    originalMode = false;
  }
  return originalMode;
}

String getOriginalUrl(String url) {
  if (url.endsWith(_THUMB_SUFFIX)) {
    return url.substring(0, url.length - _THUMB_SUFFIX.length);
  } else if (url.endsWith(_THUMB_S_SUFFIX)) {
    return url.substring(0, url.length - _THUMB_S_SUFFIX.length);
  } else if (url.endsWith(_THUMB_SS_SUFFIX)) {
    return url.substring(0, url.length - _THUMB_SS_SUFFIX.length);
  } else if (url.endsWith(_MEDIUM_SUFFIX)) {
    return url.substring(0, url.length - _MEDIUM_SUFFIX.length);
  } else {
    return url;
  }
}

/// 站内附件图片的 320px 宽缩略图地址，其他图片原样返回。
///
/// 对齐网页版相册封面：附件一律使用 `.thumb.jpg`（GIF 也显示为静态图）。文件名里
/// 的位掩码表明没有这一档时返回原图；没有位掩码的旧附件不保证存在，调用方需要在
/// 加载失败时退回原图。
String resolveNgaThumbUrl(String url) {
  if (!url.startsWith('$ngaAttachmentBase/')) return url;
  final original = getOriginalUrl(url);
  final thumb = parseNgaAttachmentMeta(original)?.thumb ?? 0;
  if (thumb != 0 && (thumb & 32) == 0) return original;
  return '$original$_THUMB_SUFFIX';
}

/// 判断图片 URL 是否指向 GIF 动图（忽略查询参数与锚点）。
///
/// GIF 动图不套用内存降采样，避免部分平台解码器出现丢帧或静帧退化。
bool isGifImageUrl(String url) {
  var end = url.length;
  while (end > 0 && url.codeUnitAt(end - 1) <= 0x20) {
    end--;
  }
  for (var i = 0; i < end; i++) {
    final c = url.codeUnitAt(i);
    if (c == 0x23 /* # */ || c == 0x3F /* ? */ ) {
      end = i;
      break;
    }
  }
  return end >= 4 &&
      url.codeUnitAt(end - 4) == 0x2E /* . */ &&
      (url.codeUnitAt(end - 3) | 0x20) == 0x67 /* g */ &&
      (url.codeUnitAt(end - 2) | 0x20) == 0x69 /* i */ &&
      (url.codeUnitAt(end - 1) | 0x20) == 0x66 /* f */;
}

/// 将展示逻辑尺寸换算为 `CachedNetworkImage` 的单边内存解码上限（物理像素）。
///
/// 仅传单边维度（`memCacheWidth` 或 `memCacheHeight`）可保持原图纵横比、避免非正方图拉伸变形；
/// GIF 动图或非法尺寸返回 `null`。
int? resolveImageMemCacheExtent(
  double logicalSize,
  double devicePixelRatio, {
  String? url,
  int maxPixels = 2048,
}) {
  if (url != null && isGifImageUrl(url)) return null;
  if (!logicalSize.isFinite ||
      logicalSize <= 0 ||
      !devicePixelRatio.isFinite ||
      devicePixelRatio <= 0) {
    return null;
  }
  return (logicalSize * devicePixelRatio).ceil().clamp(1, maxPixels);
}

/// 计算帖子正文大图（`<img>` / `[img0]` / 视频封面）的内存解码宽度上限（物理像素）。
///
/// 按视口宽度与最大阅读宽度取较小值乘以 DPR，并向上对齐至 128px 档位，
/// 在保持屏幕 1:1 清晰度的同时限制大图内存占用，并提高桌面端缩放窗口时的缓存命中率。
/// GIF 动图返回 `null`。
int? resolveContentImageDecodeWidth({
  required double viewportWidth,
  required double devicePixelRatio,
  String? url,
  double maxReadableWidth = 840,
  int minPixels = 640,
  int maxPixels = 1920,
}) {
  if (url != null && isGifImageUrl(url)) return null;
  final effectiveLogical = (viewportWidth.isFinite && viewportWidth > 0)
      ? math.min(viewportWidth, maxReadableWidth)
      : maxReadableWidth;
  final effectiveDpr = (devicePixelRatio.isFinite && devicePixelRatio > 0)
      ? devicePixelRatio
      : 1.0;
  final rawPixels = (effectiveLogical * effectiveDpr).ceil();
  final bucketed = ((rawPixels + 127) ~/ 128) * 128;
  return bucketed.clamp(minPixels, maxPixels);
}
