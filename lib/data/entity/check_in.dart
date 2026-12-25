import 'package:flutter_nga/utils/json_cast.dart';

const _ngaUtcOffset = Duration(hours: 8);

/// [time] 在论坛（东八区）的日期，如 `2026-12-26`；签到按这个日期计算，与设备时区无关。
String ngaDayOf(DateTime time) =>
    time.toUtc().add(_ngaUtcOffset).toIso8601String().substring(0, 10);

/// 距离论坛（东八区）下一个零点的时长。
Duration untilNextNgaDay(DateTime time) {
  final local = time.toUtc().add(_ngaUtcOffset);
  return DateTime.utc(local.year, local.month, local.day + 1).difference(local);
}

/// 账号最近一次签到。
class CheckInRecord {
  const CheckInRecord({required this.day, this.continuedDays, this.totalDays});

  factory CheckInRecord.fromJson(Map<String, dynamic> map) => CheckInRecord(
    day: asJsonText(map['day']),
    continuedDays: asJsonInt(map['continuedDays']),
    totalDays: asJsonInt(map['totalDays']),
  );

  /// 签到日期，见 [ngaDayOf]。
  final String day;

  /// 连续天数与累计天数。只有签到成功时接口才返回，在别处签过时为空。
  final int? continuedDays;
  final int? totalDays;

  /// 设备时间偏慢时 [day] 会晚于设备上的今天，同样算作已签到。
  bool covers(DateTime now) => day.compareTo(ngaDayOf(now)) >= 0;

  Map<String, dynamic> toJson() => {
    'day': day,
    'continuedDays': continuedDays,
    'totalDays': totalDays,
  };
}

/// 签到结果；[alreadyCheckedIn] 表示当天已经在别处签过。
typedef CheckInResult = ({CheckInRecord record, bool alreadyCheckedIn});
