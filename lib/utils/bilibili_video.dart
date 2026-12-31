/// 帖子里引用的一个 B 站视频：BV 号、av 号或 `b23.tv` 短链三者之一。
///
/// 识别范围取自网页版 `js_bbscode_core.js` 的 `ubbcode.parseFlash`，另外接受不带
/// `www` 的地址和 `m.bilibili.com`。番剧、直播、专栏等不是普通投稿，不识别。
class BilibiliVideoRef {
  const BilibiliVideoRef._({
    this.bvid,
    this.aid,
    this.shortCode,
    this.page = 1,
  });

  final String? bvid;
  final String? aid;

  /// `b23.tv` 后面的短码，需要请求一次才知道指向哪个视频。
  final String? shortCode;

  /// 分 P，从 1 开始。
  final int page;

  // BV 号区分大小写，只有前缀 `BV` 不区分。
  static final _videoPathRegex = RegExp(
    r'^/video/(?:av(\d{1,18})|bv([0-9a-z]{10}))(?:/|$)',
    caseSensitive: false,
  );
  static final _bvidRegex = RegExp(r'^bv([0-9a-z]{10})$', caseSensitive: false);
  static final _aidRegex = RegExp(r'^(?:av)?(\d{1,18})$', caseSensitive: false);
  static final _idPrefixRegex = RegExp('[ab]v', caseSensitive: false);
  static final _legacyHostRegex = RegExp(r'bilibili\.(?:us|tv)$');
  static final _shortCodeRegex = RegExp(
    r'^/([0-9a-z]{1,32})/?$',
    caseSensitive: false,
  );

  static BilibiliVideoRef? tryParse(String? rawUrl) {
    var value = rawUrl?.trim() ?? '';
    if (value.isEmpty || value.length > 512) return null;
    if (value.startsWith('//')) value = 'https:$value';
    final uri = Uri.tryParse(value.replaceAll('&amp;', '&'));
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final Map<String, String> query;
    try {
      query = uri.queryParameters;
    } on FormatException {
      return null;
    }
    // 网页版把旧域名 bilibili.us / bilibili.tv 当作 bilibili.com。
    final host = uri.host.toLowerCase().replaceFirst(
      _legacyHostRegex,
      'bilibili.com',
    );
    final page = int.tryParse(query['p'] ?? query['page'] ?? '') ?? 1;

    switch (host) {
      case 'www.bilibili.com' || 'bilibili.com' || 'm.bilibili.com':
        final match = _videoPathRegex.firstMatch(uri.path);
        return match == null
            ? null
            : _create(aid: match.group(1), bvBody: match.group(2), page: page);
      case 'player.bilibili.com':
        return _fromId(query['bvid'] ?? query['aid'], page);
      case 'static.hdslb.com' when uri.path == '/miniloader.swf':
      case 'share.acg.tv' when uri.path == '/flash.swf':
        return _fromId(query['aid'], page);
      case 'b23.tv':
        final code = _shortCodeRegex.firstMatch(uri.path)?.group(1);
        if (code == null) return null;
        // 也有人写成 b23.tv/BV…，不需要再请求。
        final direct = code.startsWith(_idPrefixRegex)
            ? _fromId(code, page)
            : null;
        return direct ?? BilibiliVideoRef._(shortCode: code, page: _safe(page));
    }
    return null;
  }

  static BilibiliVideoRef? _fromId(String? id, int page) {
    if (id == null) return null;
    final bvBody = _bvidRegex.firstMatch(id)?.group(1);
    if (bvBody != null) return _create(bvBody: bvBody, page: page);
    return _create(aid: _aidRegex.firstMatch(id)?.group(1), page: page);
  }

  static BilibiliVideoRef? _create({
    String? aid,
    String? bvBody,
    required int page,
  }) {
    if (aid == null && bvBody == null) return null;
    return BilibiliVideoRef._(
      aid: aid,
      bvid: bvBody == null ? null : 'BV$bvBody',
      page: _safe(page),
    );
  }

  static int _safe(int page) => page < 1 ? 1 : page;

  /// 稳定的视频页地址，用来跳转 B 站，也用来在播放器里标识这个视频。
  String get pageUrl {
    final code = shortCode;
    final base = code != null
        ? 'https://b23.tv/$code'
        : 'https://www.bilibili.com/video/${bvid ?? 'av$aid'}';
    return page > 1 ? '$base?p=$page' : base;
  }

  /// 接口与外链播放器共用的视频参数；短链需要先换成真实视频。
  Map<String, String> get idQuery => bvid != null
      ? {'bvid': bvid!}
      : aid != null
      ? {'aid': aid!}
      : const {};

  /// 官方外链播放器地址，短链没有对应地址。
  Uri? get embedUri => shortCode != null
      ? null
      : Uri.https('player.bilibili.com', '/player.html', {
          ...idQuery,
          'high_quality': '1',
          // 电脑版播放页认 page，手机版只认 p。
          'page': '$page',
          'p': '$page',
          'autoplay': '1',
        });

  @override
  bool operator ==(Object other) =>
      other is BilibiliVideoRef && other.pageUrl == pageUrl;

  @override
  int get hashCode => pageUrl.hashCode;

  @override
  String toString() => pageUrl;
}
