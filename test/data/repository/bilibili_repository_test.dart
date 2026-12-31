import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/bilibili_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart'
    show TAG_CID, TAG_UID;
import 'package:flutter_nga/utils/bilibili_video.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final ResponseBody Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) =>
    ResponseBody.fromBytes(utf8.encode(jsonEncode(body)), 200);

void main() {
  final now = DateTime(2026, 12, 30, 12);
  late Map<String, dynamic> view;
  late Map<String, dynamic> play;
  late _Adapter adapter;
  late DateTime clock;
  late BilibiliDataRepository repository;
  ResponseBody Function()? shortLink;

  int deadline(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

  setUp(() {
    clock = now;
    view = {
      'bvid': 'BV1GJ411x7h7',
      'title': '标题',
      'pic': 'http://i1.hdslb.com/a.jpg',
      'owner': {'name': 'UP 主'},
      'rights': {'pay': 0, 'ugc_pay': 0},
      'pages': [
        {'cid': 11, 'page': 1, 'part': '上', 'duration': 200},
        {'cid': 22, 'page': 2, 'part': '下', 'duration': 100},
      ],
    };
    play = {
      'quality': 64,
      'timelength': 200000,
      'durl': [
        {
          'url':
              'http://cdn.bilivideo.com/1.mp4?deadline='
              '${deadline(now.add(const Duration(hours: 2)))}',
        },
      ],
    };
    adapter = _Adapter((options) {
      if (options.uri.host == 'b23.tv') return shortLink!();
      return _json({
        'code': 0,
        'data': options.uri.path.endsWith('/view') ? view : play,
      });
    });
    final dio = Dio()..httpClientAdapter = adapter;
    NgaDioConfigurator(
      () async => CacheUser('1', 'secret', '账号', true),
      enableLogging: false,
    ).configure(dio);
    repository = BilibiliDataRepository(dio, now: () => clock);
  });

  BilibiliVideoRef ref([String suffix = '']) => BilibiliVideoRef.tryParse(
    'https://www.bilibili.com/video/BV1GJ411x7h7$suffix',
  )!;
  final unavailable = throwsA(isA<BilibiliUnavailableException>());

  test('取到分 P 的地址、标题和封面，请求不带 NGA Cookie', () async {
    play['timelength'] = 100000;
    final source = await repository.resolvePlaySource(ref('?p=2'));
    expect(source.cid, 22);
    expect(source.title, '标题 · P2 下');
    expect(source.ownerName, 'UP 主');
    expect(source.coverUrl, 'https://i1.hdslb.com/a.jpg');
    expect(source.url, startsWith('https://cdn.bilivideo.com/1.mp4'));
    expect(source.expiresAt, now.add(const Duration(hours: 2)));
    expect(adapter.requests.last.uri.queryParameters['cid'], '22');
    for (final request in adapter.requests) {
      expect(request.headers.keys, isNot(contains('Cookie')));
      expect('${request.headers}${request.uri}', isNot(contains('secret')));
      expect('${request.headers}', isNot(contains(TAG_UID)));
      expect('${request.headers}', isNot(contains(TAG_CID)));
    }
  });

  test('有效期内复用地址，并发只请求一次，临近过期或要求刷新时重取', () async {
    await Future.wait([
      repository.resolvePlaySource(ref()),
      repository.resolvePlaySource(ref()),
    ]);
    expect(adapter.requests, hasLength(2));
    await repository.resolvePlaySource(ref());
    expect(adapter.requests, hasLength(2));
    await repository.resolvePlaySource(ref(), refresh: true);
    expect(adapter.requests, hasLength(4));
    clock = now.add(const Duration(minutes: 115));
    await repository.resolvePlaySource(ref());
    expect(adapter.requests, hasLength(6));
  });

  test('失败不缓存，下次重新请求', () async {
    final durl = play.remove('durl');
    await expectLater(repository.resolvePlaySource(ref()), unavailable);
    play['durl'] = durl;
    expect((await repository.resolvePlaySource(ref())).cid, 11);
  });

  test('付费、番剧、充电专属、试看、分段和不存在的分 P 都视为不可用', () async {
    final cases = <void Function()>[
      () => view['rights'] = {'ugc_pay': 1},
      () => view['redirect_url'] = 'https://www.bilibili.com/bangumi/play/ep1',
      () => view['is_upower_exclusive'] = true,
      () => play['timelength'] = 60000,
      () => play['durl'] = [play['durl'][0], play['durl'][0]],
      () => view['pages'] = <Object>[],
    ];
    for (final change in cases) {
      final savedView = {...view};
      final savedPlay = {...play};
      change();
      await expectLater(repository.resolvePlaySource(ref()), unavailable);
      view = savedView;
      play = savedPlay;
    }
    await expectLater(repository.resolvePlaySource(ref('?p=9')), unavailable);
  });

  test('接口返回网页或错误码时视为不可用', () async {
    for (final body in ['<html></html>', '{"code":-404,"message":"啥都木有"}']) {
      final dio = Dio()
        ..httpClientAdapter = _Adapter(
          (_) => ResponseBody.fromString(body, 200),
        );
      await expectLater(
        BilibiliDataRepository(dio).resolvePlaySource(ref()),
        unavailable,
      );
    }
  });

  test('短链换成真实视频，指向其他页面时视为不可用', () async {
    final short = BilibiliVideoRef.tryParse('https://b23.tv/aB3dE9x')!;
    ResponseBody redirect(String location) => ResponseBody.fromString(
      '',
      302,
      headers: {
        'location': [location],
      },
    );
    shortLink = () => redirect('https://live.bilibili.com/6');
    await expectLater(repository.resolvePlaySource(short), unavailable);
    shortLink = () =>
        redirect('https://www.bilibili.com/video/BV1GJ411x7h7?p=2&share=1');
    expect((await repository.resolveRef(short)).pageUrl, ref('?p=2').pageUrl);
    shortLink = null;
    play['timelength'] = 100000;
    expect((await repository.resolvePlaySource(short)).cid, 22);
  });
}
