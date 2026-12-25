import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/check_in_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

import '../../test_utils/recording_http_client_adapter.dart';

// 以下返回内容来自实际请求。
const _success =
    '{"data":{"0":"签到成功 (任务进度更新)","1":{"uid":1,"continued":3,"sum":120,'
    '"last_continued":1,"last_time":1798221681,"now_day":20813}},"time":1798221681}';
const _already =
    '{"error":{"0":"你今天已经签到了(以当前服务器时区 2026-12-26 02:01:23 +0800 计算)"},'
    '"time":1798221683}';

void main() {
  late Database database;
  late RecordingHttpClientAdapter adapter;
  late CheckInDataRepository repository;
  late String body;

  final user = CacheUser('1', 'cid-a', 'A', true);
  // 东八区 2026-12-26 02:01，UTC 仍是 25 日。
  final now = DateTime.utc(2026, 12, 25, 18, 1);

  setUp(() async {
    database = await newDatabaseFactoryMemory().openDatabase('check_in.db');
    addTearDown(database.close);
    adapter = RecordingHttpClientAdapter(
      (_) => ResponseBody.fromBytes(code_utils.ngaGbk.encode(body), 200),
    );
    final dio = Dio(
      BaseOptions(
        baseUrl: 'https://bbs.nga.cn/',
        headers: {'User-Agent': 'Mozilla/5.0'},
      ),
    )..httpClientAdapter = adapter;
    NgaDioConfigurator(
      () async => CacheUser('2', 'cid-b', 'B', true),
      enableLogging: false,
    ).configure(dio);
    repository = CheckInDataRepository(database, dio);
  });

  test('签到成功时保存日期与天数', () async {
    body = _success;
    final result = await repository.checkIn(user, now: now);

    expect(result.alreadyCheckedIn, isFalse);
    final record = await repository.getRecord('1');
    expect(record?.day, '2026-12-26');
    expect(record?.continuedDays, 3);
    expect(record?.totalDays, 120);
    expect(await repository.getRecord('2'), isNull);
  });

  test('请求使用指定账号和客户端标识，不受全局设置影响', () async {
    body = _success;
    await repository.checkIn(user, now: now);

    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.uri.queryParameters, {
      '__lib': 'check_in',
      '__act': 'check_in',
      '__output': '8',
    });
    expect(request.headers['Cookie'], 'ngaPassportUid=1;ngaPassportCid=cid-a');
    expect(request.headers['User-Agent'], startsWith('Nga_Official/'));
    expect(request.headers['X-User-Agent'], request.headers['User-Agent']);
  });

  test('当天已在别处签过时算作已签到，日期以服务端为准', () async {
    body = _already;
    final result = await repository.checkIn(
      user,
      now: now.add(const Duration(days: 1)),
    );

    expect(result.alreadyCheckedIn, isTrue);
    final record = await repository.getRecord('1');
    expect(record?.day, '2026-12-26');
    expect(record?.continuedDays, isNull);
  });

  for (final message in ['你必须先登录论坛', 'CLIENT ERROR']) {
    test('服务端返回「$message」时抛出错误且不保存', () async {
      body = '{"error":{"0":"$message"},"time":1798221627}';
      await expectLater(
        repository.checkIn(user, now: now),
        throwsA(
          isA<NgaDioException>().having((e) => e.error, 'error', message),
        ),
      );
      expect(await repository.getRecord('1'), isNull);
    });
  }

  test('返回内容无法识别时抛出错误且不保存', () async {
    body = '{"data":{"0":"未知"}}';
    await expectLater(
      repository.checkIn(user, now: now),
      throwsFormatException,
    );
    expect(await repository.getRecord('1'), isNull);
  });

  test('日期按东八区计算，跨月与零点前后正确', () {
    expect(ngaDayOf(DateTime.utc(2026, 12, 31, 15, 59)), '2026-12-31');
    expect(ngaDayOf(DateTime.utc(2026, 12, 31, 16)), '2027-01-01');
    expect(
      untilNextNgaDay(DateTime.utc(2026, 12, 31, 15, 59)),
      const Duration(minutes: 1),
    );
    expect(
      untilNextNgaDay(DateTime.utc(2026, 12, 31, 16)),
      const Duration(days: 1),
    );
  });
}
