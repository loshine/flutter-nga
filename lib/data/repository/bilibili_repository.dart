import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/bilibili_play_source.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 拿不到可以直接播放的地址：视频不存在、需要登录或付费、接口变动等。
class BilibiliUnavailableException implements Exception {
  const BilibiliUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract class BilibiliRepository {
  /// 把 `b23.tv` 短链换成真实视频，其余原样返回。
  Future<BilibiliVideoRef> resolveRef(BilibiliVideoRef ref);

  /// 取播放地址，有效期内重复调用使用缓存；[refresh] 为 true 时重新获取。
  Future<BilibiliPlaySource> resolvePlaySource(
    BilibiliVideoRef ref, {
    bool refresh = false,
  });
}

/// 使用 B 站网页端接口，不携带登录信息。接口并非公开文档，任何字段不符都按
/// [BilibiliUnavailableException] 处理，由界面改用官方外链播放器。
class BilibiliDataRepository implements BilibiliRepository {
  BilibiliDataRepository(this._dio, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const _maxCacheEntries = 32;

  /// 剩余有效期不足时提前换新地址，避免刚开始播放就过期。
  static const _expiryMargin = Duration(minutes: 10);
  static const _fallbackLifetime = Duration(minutes: 30);

  /// `platform=html5` 返回单个 mp4，且不校验 Referer；不登录最高 720P。
  static const _quality = 64;

  final Dio _dio;
  final DateTime Function() _now;
  final _refs = <String, BilibiliVideoRef>{};
  final _sources = <String, BilibiliPlaySource>{};
  final _pending = <String, Future<BilibiliPlaySource>>{};

  @override
  Future<BilibiliVideoRef> resolveRef(BilibiliVideoRef ref) async {
    if (ref.shortCode == null) return ref;
    final cached = _refs[ref.pageUrl];
    if (cached != null) return cached;
    final response = await _dio.get<List<int>>(
      'https://b23.tv/${ref.shortCode}',
      options: _options(
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    final target = BilibiliVideoRef.tryParse(
      response.headers.value('location'),
    );
    if (target == null || target.shortCode != null) {
      throw const BilibiliUnavailableException('短链接没有指向 B 站视频');
    }
    _put(_refs, ref.pageUrl, target);
    return target;
  }

  @override
  Future<BilibiliPlaySource> resolvePlaySource(
    BilibiliVideoRef ref, {
    bool refresh = false,
  }) {
    final key = ref.pageUrl;
    final cached = _sources[key];
    if (!refresh &&
        cached != null &&
        cached.expiresAt.isAfter(_now().add(_expiryMargin))) {
      return Future.value(cached);
    }
    return _pending[key] ??= _loadAndCache(key, ref);
  }

  Future<BilibiliPlaySource> _loadAndCache(
    String key,
    BilibiliVideoRef ref,
  ) async {
    try {
      final source = await _load(ref);
      _put(_sources, key, source);
      return source;
    } finally {
      unawaited(_pending.remove(key));
    }
  }

  Future<BilibiliPlaySource> _load(BilibiliVideoRef ref) async {
    final target = await resolveRef(ref);
    final view = await _getData('/x/web-interface/view', target.idQuery);
    final bvid = view['bvid']?.toString() ?? '';
    final rights = view['rights'] is Map ? view['rights'] as Map : const {};
    final isRestricted =
        // 番剧和影视的投稿页会跳到 /bangumi/，地址由另一套接口提供。
        (view['redirect_url']?.toString().isNotEmpty ?? false) ||
        view['is_upower_exclusive'] == true ||
        [
          'pay',
          'ugc_pay',
          'arc_pay',
          'is_stein_gate',
        ].any((key) => (asJsonInt(rights[key]) ?? 0) != 0);
    if (bvid.isEmpty || isRestricted) {
      throw const BilibiliUnavailableException('该视频需要在 B 站观看');
    }

    final pages = (view['pages'] is List ? view['pages'] as List : const [])
        .whereType<Map>()
        .toList();
    final part = pages
        .where((page) => asJsonInt(page['page']) == target.page)
        .firstOrNull;
    final cid = asJsonInt(part?['cid']);
    if (part == null || cid == null) {
      throw const BilibiliUnavailableException('找不到该分 P');
    }

    final play = await _getData('/x/player/playurl', {
      'bvid': bvid,
      'cid': '$cid',
      'platform': 'html5',
      'high_quality': '1',
      'qn': '$_quality',
      'fnval': '1',
    });
    final segments = play['durl'];
    final segment = segments is List && segments.length == 1
        ? segments.first
        : null;
    var url = segment is Map ? segment['url']?.toString() ?? '' : '';
    var uri = Uri.tryParse(url);
    if (uri != null && uri.isScheme('http') && !uri.hasPort) {
      // iOS 与 Android 都不允许明文请求，CDN 默认端口同时支持 https。
      uri = uri.replace(scheme: 'https');
      url = uri.toString();
    }
    if (uri == null || uri.host.isEmpty || !uri.isScheme('https')) {
      throw const BilibiliUnavailableException('没有取到播放地址');
    }
    // 只给试看片段时，返回的时长明显短于正片。
    final playSeconds = (asJsonInt(play['timelength']) ?? 0) / 1000;
    final fullSeconds = asJsonInt(part['duration']) ?? 0;
    if (playSeconds > 0 && playSeconds + 5 < fullSeconds * 0.9) {
      throw const BilibiliUnavailableException('该视频只能试看');
    }

    final title = view['title']?.toString() ?? '';
    final partTitle = part['part']?.toString() ?? '';
    final deadline = int.tryParse(uri.queryParameters['deadline'] ?? '');
    final owner = view['owner'];
    return BilibiliPlaySource(
      bvid: bvid,
      cid: cid,
      title: pages.length > 1 && partTitle.isNotEmpty
          ? '$title · P${target.page} $partTitle'
          : title,
      ownerName: owner is Map ? owner['name']?.toString() ?? '' : '',
      coverUrl: (view['pic']?.toString() ?? '').replaceFirst(
        'http://',
        'https://',
      ),
      quality: asJsonInt(play['quality']) ?? 0,
      url: url,
      expiresAt: deadline == null
          ? _now().add(_fallbackLifetime)
          : DateTime.fromMillisecondsSinceEpoch(deadline * 1000),
    );
  }

  Future<Map<String, dynamic>> _getData(
    String path,
    Map<String, String> query,
  ) async {
    final response = await _dio.getUri<List<int>>(
      Uri.https('api.bilibili.com', path, query),
      options: _options(),
    );
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.data ?? const []));
    } on FormatException {
      // 触发风控时返回网页，按不可用处理。
    }
    if (body is Map<String, dynamic> &&
        body['code'] == 0 &&
        body['data'] is Map<String, dynamic>) {
      return body['data'] as Map<String, dynamic>;
    }
    final message = body is Map ? body['message']?.toString() ?? '' : '';
    throw BilibiliUnavailableException(message.isEmpty ? 'B 站接口返回异常' : message);
  }

  /// 共用的 Dio 只给 NGA 域名附带 Cookie，这里只需跳过 GBK 解码。
  static Options _options({
    bool? followRedirects,
    ValidateStatus? validateStatus,
  }) => Options(
    responseType: ResponseType.bytes,
    followRedirects: followRedirects,
    validateStatus: validateStatus,
    extra: const {NgaDioConfigurator.rawResponseKey: true},
  );

  static void _put<T>(Map<String, T> cache, String key, T value) {
    cache.remove(key);
    cache[key] = value;
    if (cache.length > _maxCacheEntries) cache.remove(cache.keys.first);
  }
}
