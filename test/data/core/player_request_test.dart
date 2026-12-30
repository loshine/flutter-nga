import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/player_request.dart';

void main() {
  group('normalizePlayerUrl', () {
    test('normalizes legacy NGA image host and strips fragment', () {
      expect(
        normalizePlayerUrl(
          'http://img.nga.178.com/attachments/mon_202612/18/bgm.mp3?v=1#top',
        ),
        'https://img.nga.cn/attachments/mon_202612/18/bgm.mp3?v=1',
      );
      expect(
        normalizePlayerUrl('https://cdn.example.com/a.aac#part'),
        'https://cdn.example.com/a.aac',
      );
    });
  });

  group('buildPlayerRequest', () {
    test('attaches NGA credentials and isolates cacheKey per account', () {
      final userA = buildPlayerRequest(
        rawUrl: 'https://img.nga.cn/attachments/mon_202612/18/voice.mp3',
        baseUrl: 'https://bbs.nga.cn',
        userAgent: 'NGA_Test_UA',
        userUid: '10001',
        loginCookie: 'ngaPassportUid=10001; ngaPassportCid=abc',
      );
      final userB = buildPlayerRequest(
        rawUrl: 'https://img.nga.cn/attachments/mon_202612/18/voice.mp3',
        baseUrl: 'https://bbs.nga.cn',
        userAgent: 'NGA_Test_UA',
        userUid: '10002',
        loginCookie: 'ngaPassportUid=10002; ngaPassportCid=xyz',
      );
      final anonymous = buildPlayerRequest(
        rawUrl: 'https://img.nga.cn/attachments/mon_202612/18/voice.mp3',
        baseUrl: 'https://bbs.nga.cn',
        userAgent: 'NGA_Test_UA',
      );

      expect(userA.headers['Cookie'], contains('ngaPassportUid=10001'));
      expect(userA.headers['Referer'], 'https://bbs.nga.cn/');
      expect(userA.headers['X-User-Agent'], 'NGA_Test_UA');
      expect(userA.headers['Accept-Encoding'], 'identity');
      expect(userA.extension, 'mp3');
      expect(userA.mimeType, 'audio/mpeg');
      expect(userA.title, 'voice.mp3');
      expect(userA.subtitle, 'FNGA');
      expect(userA.allowedCredentialDomains, contains('nga.cn'));
      expect(userA.allowedCredentialExactHosts, isEmpty);
      expect(userA.toChannelMap(sessionId: 1)['title'], 'voice.mp3');
      expect(userA.toChannelMap(sessionId: 1)['subtitle'], 'FNGA');
      expect(
        userA.toChannelMap(sessionId: 1)['allowedCredentialDomains'],
        userA.allowedCredentialDomains,
      );
      expect(
        userA.toChannelMap(sessionId: 1)['allowedCredentialExactHosts'],
        isEmpty,
      );

      expect(userA.cacheKey, isNot(userB.cacheKey));
      expect(userA.cacheKey, isNot(anonymous.cacheKey));
      expect(userA.cacheKey, isNot(contains('ngaPassport')));
    });

    test('never leaks Cookie/Referer/X-User-Agent to external domains', () {
      final reqA = buildPlayerRequest(
        rawUrl: 'https://cdn.example.com/audio/song.m4a?filename=demo.m4a',
        baseUrl: 'https://bbs.nga.cn',
        userAgent: 'NGA_Test_UA',
        userUid: '10001',
        loginCookie: 'ngaPassportUid=10001; ngaPassportCid=secret',
      );
      final reqB = buildPlayerRequest(
        rawUrl: 'https://cdn.example.com/audio/song.m4a?filename=demo.m4a',
        baseUrl: 'https://bbs.nga.cn',
        userAgent: 'NGA_Test_UA',
        userUid: '20002',
        loginCookie: 'ngaPassportUid=20002; ngaPassportCid=other',
      );

      expect(reqA.headers.containsKey('Cookie'), isFalse);
      expect(reqA.headers.containsKey('Referer'), isFalse);
      expect(reqA.headers.containsKey('X-User-Agent'), isFalse);
      expect(reqA.headers['Accept-Encoding'], 'identity');
      expect(reqA.allowedCredentialDomains, isEmpty);
      expect(reqA.allowedCredentialExactHosts, isEmpty);
      expect(reqA.extension, 'm4a');
      expect(reqA.mimeType, 'audio/mp4');
      // 站外匿名资源跨账号共享同一缓存键
      expect(reqA.cacheKey, reqB.cacheKey);
    });

    test('produces identical cacheKey for legacy and normalized NGA URLs', () {
      final legacy = buildPlayerRequest(
        rawUrl: 'http://img.nga.178.com/attachments/mon_202612/18/a.aac',
        userUid: '42',
        loginCookie: 'uid=42',
      );
      final modern = buildPlayerRequest(
        rawUrl: 'https://img.nga.cn/attachments/mon_202612/18/a.aac#frag',
        userUid: '42',
        loginCookie: 'uid=42',
      );
      expect(legacy.cacheKey, modern.cacheKey);
    });

    test('keeps custom baseUrl in exact-host allowlist without wildcarding subdomains', () {
      final req = buildPlayerRequest(
        rawUrl: 'https://forum.example.com/attachments/a.mp3',
        baseUrl: 'https://forum.example.com',
        userUid: '42',
        loginCookie: 'uid=42',
      );
      expect(req.headers['Cookie'], 'uid=42');
      expect(
        req.allowedCredentialDomains,
        isNot(contains('forum.example.com')),
      );
      expect(req.allowedCredentialExactHosts, ['forum.example.com']);
      expect(req.toChannelMap(sessionId: 1)['allowedCredentialExactHosts'], [
        'forum.example.com',
      ]);
    });

    test(
      'isolates cacheKey by cookie hash when userUid is missing or empty',
      () {
        const url = 'https://img.nga.cn/attachments/mon_202612/18/video.mp4';
        final cookieA1 = buildPlayerRequest(
          rawUrl: url,
          baseUrl: 'https://bbs.nga.cn',
          userUid: null,
          loginCookie: 'ngaPassportCid=secret_alpha',
        );
        final cookieA2 = buildPlayerRequest(
          rawUrl: url,
          baseUrl: 'https://bbs.nga.cn',
          userUid: '   ',
          loginCookie: '  ngaPassportCid=secret_alpha  ',
        );
        final cookieB = buildPlayerRequest(
          rawUrl: url,
          baseUrl: 'https://bbs.nga.cn',
          userUid: '',
          loginCookie: 'ngaPassportCid=secret_beta',
        );
        final withUid = buildPlayerRequest(
          rawUrl: url,
          baseUrl: 'https://bbs.nga.cn',
          userUid: '10001',
          loginCookie: 'ngaPassportCid=secret_alpha',
        );
        final anonymous = buildPlayerRequest(
          rawUrl: url,
          baseUrl: 'https://bbs.nga.cn',
        );

        expect(cookieA1.cacheKey, cookieA2.cacheKey);
        expect(cookieA1.cacheKey, isNot(cookieB.cacheKey));
        expect(cookieA1.cacheKey, isNot(withUid.cacheKey));
        expect(cookieA1.cacheKey, isNot(anonymous.cacheKey));
        expect(cookieA1.cacheKey, isNot(contains('secret_alpha')));
      },
    );
  });
}
