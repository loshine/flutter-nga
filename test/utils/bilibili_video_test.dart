import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/player_request.dart';
import 'package:flutter_nga/data/entity/bilibili_play_source.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/plain_text.dart';

void main() {
  const bv = 'https://www.bilibili.com/video/BV1GJ411x7h7';

  test('识别 BV、av、外链播放器和旧域名', () {
    for (final (url, page) in [
      (bv, bv),
      ('http://www.bilibili.com/video/BV1GJ411x7h7/?spm_id_from=333', bv),
      ('//www.bilibili.com/video/bv1GJ411x7h7', bv),
      ('https://m.bilibili.com/video/BV1GJ411x7h7', bv),
      ('https://www.bilibili.tv/video/BV1GJ411x7h7', bv),
      ('$bv?p=3', '$bv?p=3'),
      ('$bv?a=1&amp;p=3', '$bv?p=3'),
      ('$bv?p=-2', bv),
      (
        'https://www.bilibili.com/video/av80433022',
        'https://www.bilibili.com/video/av80433022',
      ),
      (
        'https://player.bilibili.com/player.html?bvid=BV1GJ411x7h7&page=2',
        '$bv?p=2',
      ),
      (
        'https://share.acg.tv/flash.swf?aid=170001',
        'https://www.bilibili.com/video/av170001',
      ),
      ('https://b23.tv/BV1GJ411x7h7', bv),
      ('https://b23.tv/aB3dE9x', 'https://b23.tv/aB3dE9x'),
    ]) {
      expect(BilibiliVideoRef.tryParse(url)?.pageUrl, page, reason: url);
    }
  });

  test('不识别其他页面和伪装域名', () {
    for (final url in [
      null,
      '',
      'BV1GJ411x7h7',
      'https://www.bilibili.com/',
      'https://www.bilibili.com/video/BV1GJ411x7h',
      'https://www.bilibili.com/bangumi/play/ep1',
      'https://live.bilibili.com/6',
      'https://www.bilibili.com.evil.com/video/BV1GJ411x7h7',
      'https://evil.com/www.bilibili.com/video/BV1GJ411x7h7',
      'https://player.bilibili.com/player.html?bvid=xxx',
      'https://b23.tv/',
      'https://b23.tv/a/b',
      'javascript:alert(1)',
      '$bv?p=%FF',
    ]) {
      expect(BilibiliVideoRef.tryParse(url), isNull, reason: '$url');
    }
  });

  test('外链播放器地址同时带 page 和 p，短链没有外链地址', () {
    final uri = BilibiliVideoRef.tryParse('$bv?p=2')!.embedUri!;
    expect(uri.host, 'player.bilibili.com');
    expect(uri.queryParameters, containsPair('bvid', 'BV1GJ411x7h7'));
    expect(uri.queryParameters, containsPair('page', '2'));
    expect(uri.queryParameters, containsPair('p', '2'));
    expect(BilibiliVideoRef.tryParse('https://b23.tv/aB3dE9x')!.embedUri, null);
  });

  group('解析器', () {
    setUp(NgaContentParser.clearCache);

    test('[flash] / [media] 里的 B 站视频输出 nga_bilibili', () {
      for (final ubb in [
        '[flash]$bv[/flash]',
        '[flash=video]$bv[/flash]',
        '[media]$bv[/media]',
      ]) {
        final html = NgaContentParser.parse(ubb);
        expect(html, "<nga_bilibili src='$bv'></nga_bilibili>");
        expect(htmlToPlainText(html), '[视频]');
      }
    });

    test('无图模式和其他站点不变，普通链接后面加播放按钮', () {
      expect(
        NgaContentParser.parse('[flash]$bv[/flash]', noImg: true),
        "<a href='$bv'>[站外视频]</a>",
      );
      expect(
        NgaContentParser.parse('[url]$bv[/url]'),
        "<a href='$bv'>$bv</a><nga_bilibili_button src='$bv'></nga_bilibili_button>",
      );
      expect(
        NgaContentParser.parse('[flash]https://v.qq.com/x/a.html[/flash]'),
        contains('[站外视频]</a>'),
      );
    });
  });

  test('换了播放地址缓存键不变，且不带任何登录信息', () {
    BilibiliPlaySource source(String url, {int cid = 1}) => BilibiliPlaySource(
      bvid: 'BV1GJ411x7h7',
      cid: cid,
      title: '标题',
      ownerName: 'UP',
      coverUrl: '',
      quality: 64,
      url: url,
      expiresAt: DateTime(2030),
    );
    final a = buildBilibiliPlayerRequest(
      source('https://a.bilivideo.com/1.mp4?t=1'),
    );
    final b = buildBilibiliPlayerRequest(
      source('https://b.bilivideo.com/1.mp4?t=2'),
    );
    final other = buildBilibiliPlayerRequest(
      source('https://a.bilivideo.com/1.mp4?t=1', cid: 2),
    );
    expect(a.cacheKey, b.cacheKey);
    expect(a.cacheKey, isNot(other.cacheKey));
    expect(a.headers.keys, ['Accept-Encoding']);
    expect(a.allowedCredentialDomains, isEmpty);
  });
}
