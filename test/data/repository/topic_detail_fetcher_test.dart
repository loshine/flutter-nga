import 'package:dio/dio.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/data/repository/topic_detail_fetcher.dart';

import '../../test_utils/recording_http_client_adapter.dart';

String _validOutput8Json({String subject = '测试标题', int pid = 1001}) =>
    '{"data":{"__U":{"1":{"uid":1,"username":"tester"}},"__R":{"0":{"pid":$pid,"lou":0,"authorid":1,"content":"hello","score":1,"postdate":"2026-01-01 00:00","postdatetimestamp":1700000000}},"__T":{"tid":42,"fid":7,"authorid":1,"author":"tester","subject":"$subject","replies":1},"__ROWS":2,"__R__ROWS":1,"__R__ROWS_PAGE":20}}';

String _validOutput11Json({String subject = '标准JSON标题'}) =>
    '{"data":{"__U":{"1":{"uid":1,"username":"tester"}},"__R":[{"pid":2001,"lou":0,"authorid":1,"content":"from out11","score":9,"postdate":"2026-01-01 00:00","postdatetimestamp":1700000000,"attachs":[{"attachurl":"mon_202601/01/a.png","name":"a.png","type":"img","size":12}],"comment":[{"pid":2002,"authorid":1,"content":"sub comment","score":1}]}],"__T":{"tid":42,"fid":7,"authorid":1,"author":"tester","subject":"$subject","replies":1,"post_misc_var":[]},"__ROWS":2,"__R__ROWS":1,"__R__ROWS_PAGE":20}}';

String _validLegacyJsJson({String subject = 'LegacyJS标题'}) =>
    'window.script_muti_get_var_store=${_validOutput8Json(subject: subject, pid: 3001)}';

const _validWebHtml = r'''
<html>
<head><title>网页兜底标题 NGA玩家社区</title>
<script>
var __CURRENT_FID=7,__CURRENT_TID=42,__CURRENT_PAGE=1,__CURRENT_PAGE_POSTS=20;
var __PAGE = {0:'/read.php?tid=42',1:1,2:1,3:20};
</script></head>
<body>
<script>
commonui.userInfo.setAll({"1":{"uid":1,"username":"tester"}});
commonui.postArg.setDefault(7,0,42,1,0,"","",",","",null,0,1,1700000000,20);
</script>
<table><tr id='post1strow0'><td id='postcontainer0'>
<span id='postdate0' title='reply time'>2026-01-01 00:00</span>
<h3 id='postsubject0'>网页兜底标题</h3>
<span id='postcontent0'>from web html<br/>line2</span>
</td></tr></table>
<script>
commonui.postArg.proc( 0, $('postcontainer0'),$('postsubject0'),$('postcontent0'),null,null,null,null, null,null,4001,0, null,'1',1700000000,'0,7,0','12', '','','','',null,0 );
</script>
</body></html>
''';

Dio _createDio(
  RecordingHttpClientAdapter adapter, {
  CacheUser? user,
  String ua = 'Nga_Official/90306',
}) {
  final dio = Dio();
  dio.options.baseUrl = 'https://bbs.nga.cn/';
  dio.options.headers['User-Agent'] = ua;
  dio.httpClientAdapter = adapter;
  NgaDioConfigurator(() async => user, enableLogging: false).configure(dio);
  return dio;
}

void main() {
  group('TopicDetailFetcher', () {
    test('retries with Windows Phone UA and resets connection on truncated __output=8, then caches strategy', () async {
      var resets = 0;
      final adapter = RecordingHttpClientAdapter((options) {
        if (options.headers['User-Agent'] ==
            UserAgentPresets.windowsPhone.userAgent) {
          return ResponseBody.fromBytes(gbk.encode(_validOutput8Json()), 200);
        }
        return ResponseBody.fromString(
          '{"data":{"__R":{"0":{"content":"cut',
          200,
        );
      });
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) => resets++);

      final first = await fetcher.fetchTopicDetail(tid: 42, page: 1);
      expect(first.topic.subject, '测试标题');
      expect(resets, 1);
      expect(adapter.requests.length, 2);
      expect(adapter.requests[1].headers['Connection'], 'close');
      expect(
        adapter.requests[1].headers['User-Agent'],
        UserAgentPresets.windowsPhone.userAgent,
      );
      expect(
        adapter.requests[1].headers['X-User-Agent'],
        UserAgentPresets.windowsPhone.userAgent,
      );
      expect(
        fetcher.cachedStrategyFor('tid:42'),
        TopicFetchStrategy.compactJsonWindowsPhoneUa,
      );

      // 第二次翻页命中缓存，直接走 WP UA，只需 1 次请求
      final second = await fetcher.fetchTopicDetail(tid: 42, page: 2);
      expect(second.topic.subject, '测试标题');
      expect(adapter.requests.length, 3);
      expect(
        adapter.requests[2].headers['User-Agent'],
        UserAgentPresets.windowsPhone.userAgent,
      );
    });

    test('falls back to __output=11 (List __R / attachs / comment) when __output=8 fails', () async {
      var resets = 0;
      final adapter = RecordingHttpClientAdapter((options) {
        if (options.uri.toString().contains('__output=11')) {
          return ResponseBody.fromBytes(gbk.encode(_validOutput11Json()), 200);
        }
        return ResponseBody.fromString('{"data":{"broken', 200);
      });
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) => resets++);

      final data = await fetcher.fetchTopicDetail(tid: 42, page: 1);
      expect(data.topic.subject, '标准JSON标题');
      expect(data.replyList['0']?.pid, 2001);
      expect(data.replyList['0']?.attachmentList.length, 1);
      expect(data.replyList['0']?.commentList.length, 1);
      expect(resets, 2);
      expect(
        fetcher.cachedStrategyFor('tid:42'),
        TopicFetchStrategy.verboseJson,
      );
    });

    test(
      'falls back to lite=js when __output=8 and __output=11 both fail',
      () async {
        final adapter = RecordingHttpClientAdapter((options) {
          if (options.uri.toString().contains('lite=js')) {
            return ResponseBody.fromBytes(
              gbk.encode(_validLegacyJsJson()),
              200,
            );
          }
          return ResponseBody.fromString('{"data":{"broken', 200);
        });
        final dio = _createDio(
          adapter,
          user: CacheUser('1', 'cid', 'tester', true),
        );
        final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

        final data = await fetcher.fetchTopicDetail(tid: 42, page: 1);
        expect(data.topic.subject, 'LegacyJS标题');
        expect(data.replyList['0']?.pid, 3001);
        expect(
          fetcher.cachedStrategyFor('tid:42'),
          TopicFetchStrategy.legacyJs,
        );
      },
    );

    test(
      'falls back to web HTML parsing when all JSON endpoints fail',
      () async {
        final adapter = RecordingHttpClientAdapter((options) {
          final uri = options.uri.toString();
          if (uri.contains('__output=') || uri.contains('lite=js')) {
            return ResponseBody.fromString('{"data":{"truncated', 200);
          }
          return ResponseBody.fromBytes(gbk.encode(_validWebHtml), 200);
        });
        final dio = _createDio(
          adapter,
          user: CacheUser('1', 'cid', 'tester', true),
        );
        final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

        final data = await fetcher.fetchTopicDetail(tid: 42, page: 1);
        expect(data.topic.subject, '网页兜底标题');
        expect(data.replyList['0']?.pid, 4001);
        expect(data.replyList['0']?.content, 'from web html<br/>line2');
        expect(
          adapter.requests.last.headers['User-Agent'],
          UserAgentPresets.desktop.userAgent,
        );
        expect(fetcher.cachedStrategyFor('tid:42'), TopicFetchStrategy.webHtml);
      },
    );

    test('does not retry on explicit NGA server error JSON', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) =>
            ResponseBody.fromBytes(gbk.encode('{"error":{"0":"找不到主题"}}'), 200),
      );
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

      await expectLater(
        () => fetcher.fetchTopicDetail(tid: 999999, page: 1),
        throwsA(isA<DioException>().having((e) => e.error, 'error', '找不到主题')),
      );
      expect(adapter.requests.length, 1);
    });

    test(
      'surfaces explicit web HTML error instead of generic parse error',
      () async {
        final adapter = RecordingHttpClientAdapter((options) {
          final uri = options.uri.toString();
          if (uri.contains('__output=') || uri.contains('lite=js')) {
            return ResponseBody.fromString('{"data":{"truncated', 200);
          }
          return ResponseBody.fromBytes(
            gbk.encode(
              '<html><body><!--msgcodestart-->2048<!--msgcodeend--><!--msginfostart-->找不到主题<!--msginfoend--></body></html>',
            ),
            200,
          );
        });
        final dio = _createDio(
          adapter,
          user: CacheUser('1', 'cid', 'tester', true),
        );
        final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

        await expectLater(
          () => fetcher.fetchTopicDetail(tid: 999999, page: 1),
          throwsA(isA<DioException>().having((e) => e.error, 'error', '找不到主题')),
        );
      },
    );

    test('preserves custom user-agent when custom mode is enabled', () async {
      const customUa = 'MyCustomUA/1.0';
      final adapter = RecordingHttpClientAdapter((options) {
        if (options.uri.toString().contains('__output=11')) {
          return ResponseBody.fromBytes(gbk.encode(_validOutput11Json()), 200);
        }
        return ResponseBody.fromString('{"data":{"truncated', 200);
      });
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
        ua: customUa,
      );
      final fetcher = TopicDetailFetcher(
        dio,
        isCustomUserAgent: () => true,
        resetConnection: (_) {},
      );

      final data = await fetcher.fetchTopicDetail(tid: 42, page: 1);
      expect(data.topic.subject, '标准JSON标题');
      expect(adapter.requests.length, 2);
      for (final req in adapter.requests) {
        expect(req.headers['User-Agent'], customUa);
      }
    });

    test('preserves guest login hint error when all fallbacks fail', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromString('{"data":{"truncated', 200),
      );
      final dio = _createDio(adapter, user: null);
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

      await expectLater(
        () => fetcher.fetchTopicDetail(tid: 42, page: 1),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            contains('请登录后重试'),
          ),
        ),
      );
    });

    test('supports full fallback chain for fetchTopicReplies(pid)', () async {
      final adapter = RecordingHttpClientAdapter((options) {
        final uri = options.uri.toString();
        if (uri.contains('__output=') || uri.contains('lite=js')) {
          return ResponseBody.fromString('', 403);
        }
        return ResponseBody.fromBytes(gbk.encode(_validWebHtml), 200);
      });
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

      final data = await fetcher.fetchTopicReplies(pid: 4001);
      expect(data.replyList['0']?.pid, 4001);
      expect(fetcher.cachedStrategyFor('pid:4001'), TopicFetchStrategy.webHtml);
    });

    test('requests only the main post for quick view', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromBytes(
          gbk.encode(_validOutput8Json(subject: '主题', pid: 0)),
          200,
        ),
      );
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final data = await TopicDetailFetcher(dio).fetchTopicMainPost(tid: 5001);
      expect(data.replyList, hasLength(1));
      expect(
        adapter.requests.single.uri.toString(),
        endsWith('read.php?__output=8&tid=5001&pid=0&opt=2'),
      );
    });

    test('falls back on non-Map data ([], false, empty string) without replacing shared Dio adapter', () async {
      for (final badPayload in [
        '{"data":[]}',
        '{"data":false}',
        '{"data":""}',
      ]) {
        final adapter = RecordingHttpClientAdapter((options) {
          if (options.uri.toString().contains('__output=11')) {
            return ResponseBody.fromBytes(
              gbk.encode(_validOutput11Json()),
              200,
            );
          }
          return ResponseBody.fromBytes(gbk.encode(badPayload), 200);
        });
        final dio = _createDio(
          adapter,
          user: CacheUser('1', 'cid', 'tester', true),
        );
        final fetcher = TopicDetailFetcher(dio);

        final data = await fetcher.fetchTopicDetail(tid: 42, page: 1);
        expect(data.topic.subject, '标准JSON标题');
        // P1-8: 默认不关闭/替换全局共享 Dio.httpClientAdapter
        expect(dio.httpClientAdapter, same(adapter));
        // P2-2: 重试请求同时设置 persistentConnection: false 与 Connection: close
        expect(adapter.requests[1].persistentConnection, isFalse);
        expect(adapter.requests[1].headers['Connection'], 'close');
      }
    });

    test('passes authorid to HTML fallback and isolates strategy cache per authorid', () async {
      const authorHtml = r'''
<html>
<head><title>搜索指定用户的发帖 NGA玩家社区</title>
<script>
var __CURRENT_FID=7,__CURRENT_TID=42,__CURRENT_PAGE=1,__CURRENT_PAGE_POSTS=1;
var __PAGE = {0:'/read.php?tid=42&authorid=99',1:1,2:1,3:20};
</script></head>
<body>
<script>
commonui.userInfo.setAll({"99":{"uid":99,"username":"作者99"}});
commonui.postArg.setDefault(7,0,42,1,0,"","",",","",null,0,5000,1700000000,1);
</script>
<table><tr id='post1strow10'><td id='postcontainer10'>
<span id='postdate10'>2026-01-01 00:00</span><h3 id='postsubject10'></h3>
<span id='postcontent10'>作者发言</span>
</td></tr></table>
<script>
commonui.postArg.proc( 10, $('postcontainer10'),$('postsubject10'),$('postcontent10'),null,null,null,null, null,null,5001,0, null,'99',1700000000,'0,0,0','10', '','','','',null,0 );
</script>
</body></html>
''';
      final adapter = RecordingHttpClientAdapter((options) {
        final uri = options.uri.toString();
        if (uri.contains('authorid=99')) {
          if (uri.contains('__output=') || uri.contains('lite=js')) {
            return ResponseBody.fromString('{"data":{"truncated', 200);
          }
          return ResponseBody.fromBytes(gbk.encode(authorHtml), 200);
        }
        return ResponseBody.fromBytes(gbk.encode(_validOutput8Json()), 200);
      });
      final dio = _createDio(
        adapter,
        user: CacheUser('1', 'cid', 'tester', true),
      );
      final fetcher = TopicDetailFetcher(dio, resetConnection: (_) {});

      final filtered = await fetcher.fetchTopicDetail(
        tid: 42,
        page: 1,
        authorid: 99,
      );
      expect(filtered.maxPage, 1);
      expect(filtered.rows, 1);
      expect(
        fetcher.cachedStrategyFor('tid:42:author:99'),
        TopicFetchStrategy.webHtml,
      );
      expect(fetcher.cachedStrategyFor('tid:42'), isNull);

      // 普通全帖不受作者筛选策略缓存影响，仍直接走默认 __output=8
      final countBefore = adapter.requests.length;
      final full = await fetcher.fetchTopicDetail(tid: 42, page: 1);
      expect(full.topic.subject, '测试标题');
      expect(adapter.requests.length, countBefore + 1);
      expect(adapter.requests.last.uri.toString(), contains('__output=8'));
    });
  });
}
