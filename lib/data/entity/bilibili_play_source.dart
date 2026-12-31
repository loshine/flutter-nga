/// 从 B 站接口取到的视频信息和播放地址。
class BilibiliPlaySource {
  const BilibiliPlaySource({
    required this.bvid,
    required this.cid,
    required this.title,
    required this.ownerName,
    required this.coverUrl,
    required this.quality,
    required this.url,
    required this.expiresAt,
  });

  final String bvid;
  final int cid;
  final String title;
  final String ownerName;
  final String coverUrl;

  /// 接口实际返回的清晰度编号，如 64 为 720P。
  final int quality;

  /// 带签名的 mp4 地址，每次请求都不同，过期后返回 403。
  final String url;
  final DateTime expiresAt;

  /// 同一视频的地址会变，缓存按视频内容区分。
  String get cacheIdentity => 'bilibili|$bvid|$cid|$quality';
}
