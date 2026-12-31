import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/bilibili_play_source.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';

/// 传给原生播放器的完整播放请求参数（URL、缓存键与按域隔离后的请求头），供音视频共用。
class PlayerRequest {
  const PlayerRequest({
    required this.url,
    required this.cacheKey,
    required this.headers,
    this.allowedCredentialDomains = const [],
    this.allowedCredentialExactHosts = const [],
    this.title,
    this.subtitle,
    this.mimeType,
    this.extension,
  });

  /// 经规范化（去除 fragment、改写旧图床域名）的远端媒体地址。
  final String url;

  /// SHA-256 缓存键（含协议版本与账号隔离作用域），不含敏感 Cookie 原文。
  final String cacheKey;

  /// 仅允许在初始同源或 NGA 允许域发送的请求头；跨域重定向时由原生层剥离敏感头。
  final Map<String, String> headers;

  /// 允许在重定向后保留敏感请求头的 NGA 域名后缀白名单（允许子域匹配）。
  final List<String> allowedCredentialDomains;

  /// 允许在重定向后保留敏感请求头的精确主机白名单（如自定义 `baseUrl`，不允许子域匹配）。
  final List<String> allowedCredentialExactHosts;

  /// 展示在系统播控中心与媒体通知上的标题（优先提取文件名）。
  final String? title;

  /// 展示在系统播控中心与媒体通知上的副标题（默认 FNGA）。
  final String? subtitle;

  final String? mimeType;
  final String? extension;

  Map<String, dynamic> toChannelMap({required int sessionId}) => {
    'sessionId': sessionId,
    'url': url,
    'cacheKey': cacheKey,
    'headers': headers,
    'allowedCredentialDomains': allowedCredentialDomains,
    'allowedCredentialExactHosts': allowedCredentialExactHosts,
    if (title != null) 'title': title,
    if (subtitle != null) 'subtitle': subtitle,
    if (mimeType != null) 'mimeType': mimeType,
    if (extension != null) 'extension': extension,
  };
}

/// 规范化媒体 URL：改写失效旧 NGA 图床域名并移除 `#fragment`，保留影响鉴权的 query。
String normalizePlayerUrl(String rawUrl) {
  final trimmed = normalizeNgaImageUrl(rawUrl.trim());
  if (trimmed.isEmpty) return '';
  final hashIndex = trimmed.indexOf('#');
  return hashIndex == -1 ? trimmed : trimmed.substring(0, hashIndex);
}

/// 纯函数构造播放请求，便于单测验证账号隔离、请求头策略与缓存键一致性。
PlayerRequest buildPlayerRequest({
  required String rawUrl,
  String? baseUrl,
  String? userAgent,
  String? userUid,
  String? loginCookie,
  String? title,
  String? subtitle,
}) {
  final normalizedUrl = normalizePlayerUrl(rawUrl);
  final uri = Uri.tryParse(normalizedUrl);
  final host = uri?.host.toLowerCase() ?? '';
  final baseUri = baseUrl != null ? Uri.tryParse(baseUrl.trim()) : null;
  final baseHost = baseUri?.host.toLowerCase();

  final allowNgaCredentials =
      host.isNotEmpty && isAllowedNgaHost(host, extraAllowedHost: baseHost);

  final headers = <String, String>{'Accept-Encoding': 'identity'};
  final trimmedUa = userAgent?.trim() ?? '';
  if (trimmedUa.isNotEmpty) {
    headers['User-Agent'] = trimmedUa;
  }

  var accountScope = 'anonymous';
  if (allowNgaCredentials) {
    final trimmedCookie = loginCookie?.trim() ?? '';
    final trimmedUid = userUid?.trim() ?? '';
    if (trimmedCookie.isNotEmpty) {
      headers['Cookie'] = trimmedCookie;
      if (trimmedUid.isNotEmpty) {
        accountScope = 'account:$trimmedUid';
      } else {
        final cookieHash = sha256
            .convert(utf8.encode(trimmedCookie))
            .toString()
            .substring(0, 16);
        accountScope = 'account:$cookieHash';
      }
    }
    if (baseUri != null && baseUri.hasScheme && baseUri.host.isNotEmpty) {
      headers['Referer'] = '${baseUri.origin}/';
    } else if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      headers['Referer'] = '${uri.origin}/';
    }
    if (trimmedUa.isNotEmpty) {
      headers['X-User-Agent'] = trimmedUa;
    }
  }

  final allowedCredentialDomains = allowNgaCredentials
      ? List<String>.unmodifiable(ngaDomainSuffixes)
      : const <String>[];
  final allowedCredentialExactHosts =
      (allowNgaCredentials &&
          baseHost != null &&
          baseHost.isNotEmpty &&
          !isNgaHost(baseHost))
      ? List<String>.unmodifiable([baseHost])
      : const <String>[];

  final fileName = extractAttachmentFileNameFromUrl(normalizedUrl);
  final ext = extractAttachmentExtension(
    fileName.isNotEmpty ? fileName : normalizedUrl,
  );
  final resolvedExt = ext.isNotEmpty ? ext : null;
  final mime = resolvedExt != null ? mimeTypeFromExtension(resolvedExt) : null;
  final resolvedMime = (mime != null && mime != 'application/octet-stream')
      ? mime
      : null;

  final digest = sha256
      .convert(utf8.encode('v1|$accountScope|$normalizedUrl'))
      .toString();
  final resolvedTitle = (title?.trim().isNotEmpty == true)
      ? title!.trim()
      : (fileName.isNotEmpty ? fileName : '音频');
  final resolvedSubtitle = (subtitle?.trim().isNotEmpty == true)
      ? subtitle!.trim()
      : 'FNGA';

  return PlayerRequest(
    url: normalizedUrl,
    cacheKey: digest,
    headers: Map.unmodifiable(headers),
    allowedCredentialDomains: allowedCredentialDomains,
    allowedCredentialExactHosts: allowedCredentialExactHosts,
    title: resolvedTitle,
    subtitle: resolvedSubtitle,
    mimeType: resolvedMime,
    extension: resolvedExt,
  );
}

/// B 站播放地址会过期且每次不同，缓存键改用视频编号，换地址后仍能命中缓存。
PlayerRequest buildBilibiliPlayerRequest(
  BilibiliPlaySource source, {
  String? userAgent,
}) {
  final trimmedUa = userAgent?.trim() ?? '';
  return PlayerRequest(
    url: source.url,
    cacheKey: sha256
        .convert(utf8.encode('v1|${source.cacheIdentity}'))
        .toString(),
    headers: Map.unmodifiable({
      'Accept-Encoding': 'identity',
      if (trimmedUa.isNotEmpty) 'User-Agent': trimmedUa,
    }),
    title: source.title,
    subtitle: source.ownerName,
    mimeType: 'video/mp4',
    extension: 'mp4',
  );
}

/// 结合全局 [Data] 构造当前账号上下文下的播放/缓存导出请求；未初始化时安全降级为匿名请求。
Future<PlayerRequest> resolvePlayerRequestFromData(String rawUrl) async {
  String? baseUrl;
  String? userAgent;
  String? uid;
  String? cookie;

  if (Data().isInitialized) {
    // 播放器拿到的是稳定的视频页地址，每次创建时才换成真实播放地址，
    // 因此重播、画中画重建和重试都不会用到过期地址。
    final bilibiliRef = BilibiliVideoRef.tryParse(rawUrl);
    if (bilibiliRef != null) {
      return buildBilibiliPlayerRequest(
        await Data().bilibiliRepository.resolvePlaySource(bilibiliRef),
        userAgent: Data().currentUserAgent,
      );
    }
    baseUrl = Data().baseUrl;
    userAgent = Data().currentUserAgent;
    try {
      final user = await Data().userRepository.getDefaultUser();
      if (user != null) {
        uid = user.uid;
        cookie = user.loginCookie;
      }
    } catch (_) {
      // 读取账号失败时安全退回匿名请求，不阻断播放或缓存查询
    }
  }

  return buildPlayerRequest(
    rawUrl: rawUrl,
    baseUrl: baseUrl,
    userAgent: userAgent,
    userUid: uid,
    loginCookie: cookie,
  );
}
