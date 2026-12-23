import 'package:dio/dio.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/notification.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/error_utils.dart';

import '../../test_utils/recording_http_client_adapter.dart';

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

  group('网络层错误文案', () {
    Future<DioException> failWith(
      ResponseBody Function(RequestOptions options) respond, {
      Options? options,
    }) async {
      final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..httpClientAdapter = RecordingHttpClientAdapter(respond);
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
      try {
        await dio.get<dynamic>('thread.php?__output=8', options: options);
      } on DioException catch (err) {
        return err;
      }
      fail('请求应当失败');
    }

    test('超时给出中文提示，并保留原错误类型', () async {
      for (final (type, message) in [
        (DioExceptionType.connectionTimeout, '连接服务器超时，请检查网络后重试'),
        (DioExceptionType.sendTimeout, '服务器响应超时，请稍后重试'),
        (DioExceptionType.receiveTimeout, '服务器响应超时，请稍后重试'),
      ]) {
        final err = await failWith(
          (options) => throw DioException(
            requestOptions: options,
            type: type,
            message: 'The request took longer than 0:00:10.000000',
          ),
        );
        expect(errorMessage(err), message);
        expect(err.type, type);
      }
    });

    test('HTML 错误页给出带状态码的中文提示，并保留响应', () async {
      for (final options in [
        null,
        Options(extra: {NgaDioConfigurator.textResponseKey: true}),
      ]) {
        final err = await failWith(
          (_) => ResponseBody.fromString('<html>502 Bad Gateway</html>', 502),
          options: options,
        );
        expect(errorMessage(err), '服务器暂时不可用（502），请稍后重试');
        expect(err.type, DioExceptionType.badResponse);
        expect(err.response?.statusCode, 502);
      }

      final notFound = await failWith(
        (_) => ResponseBody.fromString('<html>Not Found</html>', 404),
      );
      expect(errorMessage(notFound), '请求失败（404），请稍后重试');
    });

    test('错误状态码携带服务端提示时仍优先显示服务端提示', () async {
      final err = await failWith(
        (_) => ResponseBody.fromBytes(
          code_utils.ngaGbk.encode('{"error":{"0":"帖子不存在"}}'),
          403,
        ),
      );
      expect(errorMessage(err), '帖子不存在');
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
    final adapter = RecordingHttpClientAdapter();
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
      dio.httpClientAdapter = RecordingHttpClientAdapter(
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
        dio.httpClientAdapter = RecordingHttpClientAdapter(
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
        dio.httpClientAdapter = RecordingHttpClientAdapter(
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
      dio.httpClientAdapter = RecordingHttpClientAdapter(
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
        dio.httpClientAdapter = RecordingHttpClientAdapter((_) {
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

    test('GBK 响应遇到无效字节对和截断尾字节时保留其余中文', () async {
      final dio = Dio();
      dio.httpClientAdapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromBytes(
          // 中、无效字节对、文、截断的双字节字符。
          [0xD6, 0xD0, 0x81, 0x30, 0xCE, 0xC4, 0x81],
          200,
        ),
      );
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
      final response = await dio.get<dynamic>(
        'https://bbs.nga.cn/read.php',
        options: Options(extra: {NgaDioConfigurator.textResponseKey: true}),
      );
      expect(response.data, '中\uFFFD文\uFFFD');
    });

    test(
      'returns decoded GBK string directly when textResponseKey is enabled',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = RecordingHttpClientAdapter(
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

    test(
      'uses Uri.origin for Referer even when custom baseUrl has non-ASCII path',
      () async {
        final adapter = RecordingHttpClientAdapter(
          (_) => ResponseBody.fromBytes(gbk.encode('{"data":{"ok":1}}'), 200),
        );
        final dio = Dio()
          ..options.baseUrl = 'http://example.test/示例/'
          ..httpClientAdapter = adapter;
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(dio);

        await dio.get<Map<String, dynamic>>('thread.php?__output=8');
        expect(
          adapter.requests.single.headers['Referer'],
          'http://example.test/',
        );
      },
    );

    test('handles top-level __MESSAGE, code-only error, [code, msg] priority, and ignores zero error codes', () async {
      Future<Response<dynamic>> runBody(String body) {
        final dio = Dio()
          ..options.baseUrl = 'https://bbs.nga.cn/'
          ..httpClientAdapter = RecordingHttpClientAdapter(
            (_) => ResponseBody.fromBytes(gbk.encode(body), 200),
          );
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(dio);
        return dio.get<dynamic>('thread.php?__output=8');
      }

      // P1-5: 顶层 __MESSAGE
      await expectLater(
        () => runBody('{"__MESSAGE":[403,"请登录后访问"]}'),
        throwsA(
          isA<NgaDioException>().having((e) => e.error, 'error', '请登录后访问'),
        ),
      );

      // P1-5: 仅含非零 code 的 error
      await expectLater(
        () => runBody('{"error":{"code":403}}'),
        throwsA(isA<NgaDioException>().having((e) => e.error, 'error', '403')),
      );

      // P1-10 & N1: [403, "请登录"] 与 ["403", "请登录"] 均优先返回可读错误文案而非数字码
      for (final body in ['{"error":[403,"请登录"]}', '{"error":["403","请登录"]}']) {
        await expectLater(
          () => runBody(body),
          throwsA(
            isA<NgaDioException>().having((e) => e.error, 'error', '请登录'),
          ),
        );
      }

      // P1-10 & N1 & N2: 成功/零值 error 及空顶层 __MESSAGE 不误判为失败
      for (final body in [
        '{"error":{"0":0},"data":{"ok":1}}',
        '{"error":[0],"data":{"ok":1}}',
        '{"error":"0","data":{"ok":1}}',
        '{"error":["0"],"data":{"ok":1}}',
        '{"error":{"0":"0"},"data":{"ok":1}}',
        '{"error":{"code":0,"msg":"OK"},"data":{"ok":1}}',
        '{"__MESSAGE":null,"data":{"ok":1}}',
        '{"__MESSAGE":[],"data":{"ok":1}}',
        '{"__MESSAGE":[0,"操作成功"],"data":{"ok":1}}',
      ]) {
        final res = await runBody(body);
        expect(res.data, {'ok': 1});
      }
    });
  });

  group('unquoted JSON keys compatibility (Issue #70)', () {
    final testUser = CacheUser('42', 'cid', 'nick', true);

    ({Dio dio, RecordingHttpClientAdapter adapter}) createTestDio(
      String payload, {
      int statusCode = 200,
      CacheUser? user,
    }) {
      final adapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromBytes(gbk.encode(payload), statusCode),
      );
      final dio = Dio()
        ..options.baseUrl = 'https://bbs.nga.cn/'
        ..httpClientAdapter = adapter;
      NgaDioConfigurator(() async => user, enableLogging: false).configure(dio);
      return (dio: dio, adapter: adapter);
    }

    test('fixUnquotedJsonKeys quotes numeric and identifier keys only outside strings', () {
      const clean = '{"data":{"5":"会议时间,10:30 讨论 {a:1}"}}';
      expect(identical(code_utils.fixUnquotedJsonKeys(clean), clean), isTrue);

      const input =
          r'{data:{0:{0:[{0:1,1:123,2:"张三",5:"时间,10:30 {a:1} \"x\" \\\"y\\\",z:9",10:2,13:"分类"}],unread:1}}}';
      const expected =
          r'{"data":{"0":{"0":[{"0":1,"1":123,"2":"张三","5":"时间,10:30 {a:1} \"x\" \\\"y\\\",z:9","10":2,"13":"分类"}],"unread":1}}}';
      expect(code_utils.fixUnquotedJsonKeys(input), expected);
    });

    test('parses noti get_all with unquoted numeric/identifier keys, control chars, and preserves title text in a single HTTP request', () async {
      const rawPayload =
          '{"data":{"0":{"0":[{0:1,1:42,2:"回复者",5:"会议时间,10:30\t讨论 {a:1}\n带引号 \\"ok\\" 与 \\\\\\"raw\\\\\\",k:9",6:10001,7:20002,8:0,9:1774012796,10:2}],unread:1}},"time":1774012796}';
      final (:dio, :adapter) = createTestDio(rawPayload, user: testUser);

      final listData = await MessageDataRepository(dio).getNotificationList();

      expect(adapter.requests, hasLength(1));
      expect(listData.unread, 1);
      expect(listData.notifications, hasLength(1));
      final item = listData.notifications.single;
      expect(item.type, NgaNotification.TYPE_REPLY_TOPIC);
      expect(item.fromUid, 42);
      expect(item.fromUsername, '回复者');
      expect(item.text, '会议时间,10:30\t讨论 {a:1}\n带引号 "ok" 与 \\"raw\\",k:9');
      expect(item.aboutId, 10001);
      expect(item.aboutId2, 20002);
      expect(item.aboutId4, 2);
    });

    test('parses standard JSON noti response whose title contains {a:1} and ,10:30 without corruption', () async {
      const rawPayload =
          '{"data":{"0":{"0":[{"0":1,"1":42,"2":"作者","5":"今天讨论 {a:1},10:30","6":10001,"9":1774012796}],"unread":1}}}';
      final (:dio, :adapter) = createTestDio(rawPayload, user: testUser);

      final listData = await MessageDataRepository(dio).getNotificationList();
      expect(adapter.requests, hasLength(1));
      expect(listData.notifications.single.text, '今天讨论 {a:1},10:30');
    });

    test('supports unquoted numeric keys on non-noti endpoints and HTML/JS wrapped responses', () async {
      final (:dio, :adapter) = createTestDio(
        "<html><head><meta http-equiv='Content-Type' content='text/html; charset=GBK'></head><body><script>"
        'window.script_muti_get_var_store={"data":{1:"233",2:"ok"}}'
        '</script></body></html>',
      );

      final res = await dio.get<Map<String, dynamic>>(
        'nuke.php?__output=8&__lib=other&__act=test',
      );
      expect(adapter.requests, hasLength(1));
      expect(res.data, {'1': '233', '2': 'ok'});
    });

    test('keeps parseFailure for unsupported syntax such as single quotes or trailing commas', () async {
      for (final payload in ["{'data':{'0':1}}", '{"data":{"0":[{0:1,}],}}']) {
        final (:dio, adapter: _) = createTestDio(payload, user: testUser);
        await expectLater(
          () => dio.get<Map<String, dynamic>>(
            'nuke.php?__output=8&__lib=noti&__act=get_all&time_limit=1',
          ),
          throwsA(predicate<Object>(NgaDioConfigurator.isParseFailure)),
        );
      }
    });

    test(
      'decodes unquoted keys in HTTP error responses as explicit serverError',
      () async {
        final (:dio, adapter: _) = createTestDio(
          '{error:{0:"你必须先登录论坛"}}',
          statusCode: 403,
        );

        await expectLater(
          () => dio.get<Map<String, dynamic>>(
            'nuke.php?__output=8&__lib=noti&__act=get_all',
          ),
          throwsA(
            isA<NgaDioException>()
                .having((e) => e.error, 'error', '你必须先登录论坛')
                .having(
                  NgaDioConfigurator.isExplicitServerError,
                  'isExplicitServerError',
                  isTrue,
                ),
          ),
        );
      },
    );
  });

  group('large response Isolate decoding (>=32KB)', () {
    test('decodes large GBK JSON payload with control chars via compute', () async {
      final largeText = '长帖正文测试数据\t含换行\n与中文' * 2200;
      final payload =
          '<html><head><meta http-equiv=\'Content-Type\' content=\'text/html; charset=GBK\'></head><body><script>'
          'window.script_muti_get_var_store={"data":{"body":"$largeText","legacy":"\\\\x1b"}}'
          '</script></body></html>';
      final bytes = gbk.encode(payload);
      expect(
        bytes.length,
        greaterThan(NgaDioConfigurator.isolateDecodeThresholdBytes),
      );

      final dio = Dio()
        ..options.baseUrl = 'https://bbs.nga.cn/'
        ..httpClientAdapter = RecordingHttpClientAdapter(
          (_) => ResponseBody.fromBytes(bytes, 200),
        );
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);

      final response = await dio.get<Map<String, dynamic>>(
        'read.php?__output=8&tid=1&page=1',
      );
      expect(response.data?['body'], largeText);
      expect(response.data?['legacy'], r'\x1b');
    });

    test('decodes large textResponseKey GBK HTML via compute', () async {
      final body = '网页正文块' * 5000;
      final bytes = gbk.encode('<html><body>$body</body></html>');
      expect(
        bytes.length,
        greaterThan(NgaDioConfigurator.isolateDecodeThresholdBytes),
      );

      final dio = Dio()
        ..options.baseUrl = 'https://bbs.nga.cn/'
        ..httpClientAdapter = RecordingHttpClientAdapter(
          (_) => ResponseBody.fromBytes(bytes, 200),
        );
      NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);

      final response = await dio.get<dynamic>(
        'read.php?tid=1&page=1',
        options: Options(extra: {NgaDioConfigurator.textResponseKey: true}),
      );
      expect(response.data, '<html><body>$body</body></html>');
    });

    test(
      'reports truncated JSON error for large truncated guest response',
      () async {
        final padding = '甲乙丙丁' * 5000;
        final bytes = gbk.encode('{"data":{"content":"$padding');
        expect(
          bytes.length,
          greaterThan(NgaDioConfigurator.isolateDecodeThresholdBytes),
        );

        final dio = Dio()
          ..options.baseUrl = 'https://bbs.nga.cn/'
          ..httpClientAdapter = RecordingHttpClientAdapter(
            (_) => ResponseBody.fromBytes(bytes, 200),
          );
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(dio);

        await expectLater(
          () =>
              dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1&page=1'),
          throwsA(
            isA<NgaDioException>()
                .having(
                  NgaDioConfigurator.isParseFailure,
                  'isParseFailure',
                  isTrue,
                )
                .having((e) => e.error, 'error', contains('请登录后重试')),
          ),
        );
      },
    );
  });
}
