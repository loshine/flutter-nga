import 'package:dio/dio.dart';
import 'package:sembast/sembast.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/json_cast.dart';

abstract class CheckInRepository {
  /// 账号最近一次签到，没有记录时返回 null。
  Future<CheckInRecord?> getRecord(String uid);

  /// 为 [user] 签到并保存记录；当天已签过不算失败。
  Future<CheckInResult> checkIn(CacheUser user, {required DateTime now});
}

class CheckInDataRepository implements CheckInRepository {
  CheckInDataRepository(this._database, this._dio);

  static final _store = stringMapStoreFactory.store('check_in');
  static final _dayPattern = RegExp(r'\d{4}-\d{2}-\d{2}');

  final Database _database;
  final Dio _dio;

  @override
  Future<CheckInRecord?> getRecord(String uid) async {
    final value = await _store.record(uid).get(_database);
    return value == null ? null : CheckInRecord.fromJson(value);
  }

  @override
  Future<CheckInResult> checkIn(CacheUser user, {required DateTime now}) async {
    final result = await _request(user, now);
    await _store.record(user.uid).put(_database, result.record.toJson());
    return result;
  }

  Future<CheckInResult> _request(CacheUser user, DateTime now) async {
    try {
      final response = await _dio.post<dynamic>(
        'nuke.php?__lib=check_in&__act=check_in&__output=8',
        options: Options(
          headers: {
            // 指定账号，请求途中切换账号时结果仍属于 [user]。
            'Cookie': '$TAG_UID=${user.uid};$TAG_CID=${user.cid}',
            // 拦截器会把它复制到 X-User-Agent；该请求头是浏览器标识时服务端返回
            // CLIENT ERROR，所以不能跟随 User-Agent 设置。
            'User-Agent': UserAgentPresets.android.userAgent,
          },
        ),
      );
      // {"0": "签到成功 (…)", "1": {"continued": 1, "sum": 1111, "last_time": …}}
      final data = asJsonMap(response.data, 'CheckInDataRepository.checkIn');
      final info = asJsonMapOrNull(data['1'], 'CheckInDataRepository.checkIn');
      if (info == null && !asJsonText(data['0']).contains('成功')) {
        throw const FormatException('签到响应格式异常');
      }
      final seconds = asJsonInt(info?['last_time']);
      return (
        record: CheckInRecord(
          day: ngaDayOf(
            seconds == null
                ? now
                : DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
          ),
          continuedDays: asJsonInt(info?['continued']),
          totalDays: asJsonInt(info?['sum']),
        ),
        alreadyCheckedIn: false,
      );
    } on NgaDioException catch (err) {
      final message = err.error.toString();
      if (err.kind != NgaDioErrorKind.serverError ||
          !message.contains('已经签到')) {
        rethrow;
      }
      // 你今天已经签到了(以当前服务器时区 2026-12-26 02:01:23 +0800 计算)
      final day = _dayPattern.stringMatch(message) ?? ngaDayOf(now);
      return (record: CheckInRecord(day: day), alreadyCheckedIn: true);
    }
  }
}
