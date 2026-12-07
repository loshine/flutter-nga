import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter([this.responder]);

  final List<RequestOptions> requests = [];
  final ResponseBody Function(RequestOptions options)? responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return responder?.call(options) ??
        ResponseBody.fromString('{"data":{}}', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('isNgaHost', () {
    test('matches NGA domains and their subdomains', () {
      for (final host in [
        'nga.178.com',
        'img.nga.178.com',
        'img4.nga.178.com',
        'bbs.nga.cn',
        'img8.nga.cn',
        'ngabbs.com',
        'bbs.ngabbs.com',
        'ngabbs.cn',
        'img.ngacn.cc',
        'bbs.ngacn.cc',
        'IMG.NGA.178.COM',
      ]) {
        expect(isNgaHost(host), isTrue, reason: host);
      }
    });

    test('rejects other hosts, including look-alikes', () {
      for (final host in [
        '',
        'example.com',
        'i.imgur.com',
        '178.com',
        'evilnga.cn',
        'nga.cn.evil.com',
        'fakengabbs.com',
        'img.nga.178.com.example.org',
      ]) {
        expect(isNgaHost(host), isFalse, reason: host);
      }
    });
  });

  group('shouldAttachLoginCookie', () {
    RequestOptions options(String path, {String baseUrl = ''}) =>
        RequestOptions(path: path, baseUrl: baseUrl);

    test('allows relative API paths resolved against the NGA baseUrl', () {
      expect(
        NgaDioConfigurator.shouldAttachLoginCookie(
          options('nuke.php?__output=8', baseUrl: 'https://bbs.nga.cn/'),
        ),
        isTrue,
      );
    });

    test('allows a user-defined custom baseUrl host', () {
      expect(
        NgaDioConfigurator.shouldAttachLoginCookie(
          options('thread.php', baseUrl: 'https://mirror.example.org/'),
        ),
        isTrue,
      );
    });

    test('allows absolute NGA urls and rejects third-party urls', () {
      expect(
        NgaDioConfigurator.shouldAttachLoginCookie(
          options(
            'https://img8.nga.cn/attach.php',
            baseUrl: 'https://bbs.nga.cn/',
          ),
        ),
        isTrue,
      );
      expect(
        NgaDioConfigurator.shouldAttachLoginCookie(
          options('https://i.imgur.com/x.png', baseUrl: 'https://bbs.nga.cn/'),
        ),
        isFalse,
      );
    });
  });

  test('interceptor injects cookie, referer, and x-user-agent only for NGA requests', () async {
    final dio = Dio();
    final adapter = _RecordingAdapter();
    dio.httpClientAdapter = adapter;
    dio.options.headers['User-Agent'] = 'Nga_Official/90306';
    NgaDioConfigurator(() async => CacheUser('42', 'cid', 'nick', true))
        .configure(dio);
    dio.options.baseUrl = 'https://bbs.nga.cn/';

    await dio.get('nuke.php?__output=8');
    await dio.get('https://i.example.com/a.json');

    expect(adapter.requests[0].headers['Cookie'], contains('42'));
    expect(adapter.requests[0].headers['Referer'], 'https://bbs.nga.cn/');
    expect(adapter.requests[0].headers['X-User-Agent'], 'Nga_Official/90306');
    expect(adapter.requests[1].headers.containsKey('Cookie'), isFalse);
    expect(adapter.requests[1].headers.containsKey('Referer'), isFalse);
    expect(adapter.requests[1].headers.containsKey('X-User-Agent'), isFalse);
  });

  group('PrettyDioLogger', () {
    bool hasLogger(Dio dio) =>
        dio.interceptors.any((interceptor) => interceptor is PrettyDioLogger);

    test('is not added when logging is disabled (release builds)', () {
      final dio = Dio();
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
      expect(hasLogger(dio), isFalse);
    });

    test('is added when logging is enabled', () {
      final dio = Dio();
      NgaDioConfigurator(() async => null, enableLogging: true).configure(dio);
      expect(hasLogger(dio), isTrue);
    });

    test('defaults to kDebugMode', () {
      final dio = Dio();
      NgaDioConfigurator(() async => null).configure(dio);
      expect(hasLogger(dio), kDebugMode);
    });
  });

  group('malformed / truncated JSON handling', () {
    test('rejects truncated JSON for guest with login hint instead of leaking String', () async {
      final dio = Dio();
      dio.httpClientAdapter = _RecordingAdapter(
        (_) => ResponseBody.fromString(
          '{"data":{"__R":{"0":{"lou":0,"postdate":"2026',
          200,
        ),
      );
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
      dio.options.baseUrl = 'https://bbs.nga.cn/';

      await expectLater(
        () => dio.get<Map<String, dynamic>>(
          'read.php?__output=8&tid=8494523&page=1',
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            contains('请登录后重试'),
          ),
        ),
      );
    });

    test(
      'rejects malformed JSON for logged-in user with parse error',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _RecordingAdapter(
          (_) => ResponseBody.fromString('{"data":{"broken', 200),
        );
        NgaDioConfigurator(
          () async => CacheUser('42', 'cid', 'nick', true),
          enableLogging: false,
        ).configure(dio);
        dio.options.baseUrl = 'https://bbs.nga.cn/';

        await expectLater(
          () =>
              dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1&page=1'),
          throwsA(
            isA<DioException>().having(
              (e) => e.error,
              'error',
              contains('解析失败'),
            ),
          ),
        );
      },
    );

    test(
      'keeps HTML string response for non-JSON endpoints like post.php',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _RecordingAdapter(
          (_) => ResponseBody.fromBytes(
            gbk.encode('<html><body>发帖成功</body></html>'),
            200,
          ),
        );
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(dio);
        dio.options.baseUrl = 'https://bbs.nga.cn/';

        final response = await dio.post<String>('post.php');
        expect(response.data, contains('发帖成功'));
      },
    );

    test('preserves valid escaped backslash-x and escapes raw control chars in JSON strings', () async {
      final dio = Dio();
      // 合法 `\\x`（字面量 \x）与字符串内未转义的 Tab / 换行 + 历史非法 `\x`
      const payload =
          '{"data":{"path":"C:\\\\xampp\\\\bin","raw":"line1\tline2\nend","legacy":"\\x1b"}}';
      dio.httpClientAdapter = _RecordingAdapter(
        (_) => ResponseBody.fromBytes(gbk.encode(payload), 200),
      );
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
      dio.options.baseUrl = 'https://bbs.nga.cn/';

      final response = await dio.get<Map<String, dynamic>>(
        'read.php?__output=8&tid=1&page=1',
      );
      expect(response.data?['path'], r'C:\xampp\bin');
      expect(response.data?['raw'], 'line1\tline2\nend');
      expect(response.data?['legacy'], r'\x1b');
    });

    test(
      'marks parse failure and explicit server error flags distinctly',
      () async {
        final dio = Dio();
        var step = 0;
        dio.httpClientAdapter = _RecordingAdapter((_) {
          step++;
          if (step == 1) {
            return ResponseBody.fromString('{"data":{"broken', 200);
          }
          return ResponseBody.fromBytes(
            gbk.encode('{"error":{"0":"找不到主题"}}'),
            200,
          );
        });
        NgaDioConfigurator(
          () async => CacheUser('42', 'cid', 'nick', true),
          enableLogging: false,
        ).configure(dio);
        dio.options.baseUrl = 'https://bbs.nga.cn/';

        await expectLater(
          () => dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1'),
          throwsA(
            predicate<Object>(
              (e) =>
                  NgaDioConfigurator.isParseFailure(e) &&
                  !NgaDioConfigurator.isExplicitServerError(e),
            ),
          ),
        );

        await expectLater(
          () => dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1'),
          throwsA(
            predicate<Object>(
              (e) =>
                  !NgaDioConfigurator.isParseFailure(e) &&
                  NgaDioConfigurator.isExplicitServerError(e),
            ),
          ),
        );
      },
    );

    test(
      'returns decoded GBK string directly when textResponseKey is enabled',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _RecordingAdapter(
          (_) => ResponseBody.fromBytes(
            gbk.encode('<html><body>{"not":"parsed"} 网页正文</body></html>'),
            200,
          ),
        );
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(dio);
        dio.options.baseUrl = 'https://bbs.nga.cn/';

        final response = await dio.get<dynamic>(
          'read.php?tid=1&page=1',
          options: Options(extra: {NgaDioConfigurator.textResponseKey: true}),
        );
        expect(response.data, isA<String>());
        expect(response.data, contains('网页正文'));
      },
    );
  });
}
