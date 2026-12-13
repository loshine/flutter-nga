import 'package:intl/intl.dart';
import 'package:timeago/timeago.dart' as time_ago;

/// 帖子列表与详情页的时间展示模式。
enum TimeDisplayMode {
  /// 社交时间：2 天内显示相对时间（如「5分钟前」「1天前」），超过 2 天显示具体日期/时间。
  social(storageValue: 'social', label: '社交时间'),

  /// 全部显示：始终按选定格式直接显示具体日期/时间。
  absolute(storageValue: 'absolute', label: '全部显示');

  const TimeDisplayMode({required this.storageValue, required this.label});

  final String storageValue;
  final String label;

  static TimeDisplayMode fromStorage(String? raw) {
    if (raw == absolute.storageValue) return absolute;
    return social;
  }
}

/// 绝对日期/时间的显示格式。
enum TimeDisplayPattern {
  dateTimeDash(
    storageValue: 'dash_datetime',
    label: '横杠 + 时分',
    patternWithYear: 'yyyy-MM-dd HH:mm',
    patternWithoutYear: 'MM-dd HH:mm',
  ),
  dateTimeSlash(
    storageValue: 'slash_datetime',
    label: '斜杠 + 时分',
    patternWithYear: 'yyyy/MM/dd HH:mm',
    patternWithoutYear: 'MM/dd HH:mm',
  ),
  dateTimeCn(
    storageValue: 'cn_datetime',
    label: '中文 + 时分',
    patternWithYear: 'yyyy年M月d日 HH:mm',
    patternWithoutYear: 'M月d日 HH:mm',
  ),
  dateOnlyDash(
    storageValue: 'dash_date',
    label: '仅日期',
    patternWithYear: 'yyyy-MM-dd',
    patternWithoutYear: 'MM-dd',
  );

  const TimeDisplayPattern({
    required this.storageValue,
    required this.label,
    required this.patternWithYear,
    required this.patternWithoutYear,
  });

  final String storageValue;
  final String label;
  final String patternWithYear;
  final String patternWithoutYear;

  static TimeDisplayPattern fromStorage(String? raw) {
    for (final value in values) {
      if (value.storageValue == raw) return value;
    }
    return dateTimeDash;
  }

  /// 按是否包含年份格式化 [date]。
  String format(DateTime date, {required bool includeYear}) {
    final pattern = includeYear ? patternWithYear : patternWithoutYear;
    return DateFormat(pattern).format(date);
  }
}

/// 帖子列表与帖子详情共用的时间展示配置。
class TimeDisplayConfig {
  const TimeDisplayConfig({
    this.mode = TimeDisplayMode.social,
    this.pattern = TimeDisplayPattern.dateTimeDash,
    this.showCurrentYear = false,
  });

  static const defaults = TimeDisplayConfig();

  final TimeDisplayMode mode;
  final TimeDisplayPattern pattern;

  /// 当年是否也显示年份。关闭时当年省略年份，跨年始终显示完整年份。
  final bool showCurrentYear;

  TimeDisplayConfig copyWith({
    TimeDisplayMode? mode,
    TimeDisplayPattern? pattern,
    bool? showCurrentYear,
  }) {
    return TimeDisplayConfig(
      mode: mode ?? this.mode,
      pattern: pattern ?? this.pattern,
      showCurrentYear: showCurrentYear ?? this.showCurrentYear,
    );
  }

  /// 按当前配置格式化 [date]。
  String formatDateTime(DateTime date, {DateTime? now}) {
    final current = now ?? DateTime.now();
    if (mode == TimeDisplayMode.social) {
      final diff = current.difference(date);
      if (!diff.isNegative && diff.inDays <= 2) {
        return time_ago.format(date, clock: current);
      }
      if (diff.isNegative && diff.abs().inMinutes < 5) {
        return time_ago.format(current, clock: current);
      }
    }
    final includeYear = showCurrentYear || date.year != current.year;
    return pattern.format(date, includeYear: includeYear);
  }

  /// 生成用于设置页展示的格式样例（基于 [sample] 与当前 [showCurrentYear] 设置）。
  String exampleForPattern(TimeDisplayPattern target, {DateTime? sample}) {
    final date = sample ?? DateTime.now();
    return target.format(date, includeYear: showCurrentYear);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimeDisplayConfig &&
          other.mode == mode &&
          other.pattern == pattern &&
          other.showCurrentYear == showCurrentYear;

  @override
  int get hashCode => Object.hash(mode, pattern, showCurrentYear);
}

final _ngaDateTimeWithSecondsRegex = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?$',
);
final _ngaDateOnlyRegex = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$');

/// 解析 NGA 接口常见的日期时间文本（如 `2026-12-13 22:03`）。
DateTime? parseNgaPostDateString(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty) return null;
  final dtMatch = _ngaDateTimeWithSecondsRegex.firstMatch(text);
  if (dtMatch != null) {
    return DateTime(
      int.parse(dtMatch.group(1)!),
      int.parse(dtMatch.group(2)!),
      int.parse(dtMatch.group(3)!),
      int.parse(dtMatch.group(4)!),
      int.parse(dtMatch.group(5)!),
      int.tryParse(dtMatch.group(6) ?? '') ?? 0,
    );
  }
  final dMatch = _ngaDateOnlyRegex.firstMatch(text);
  if (dMatch != null) {
    return DateTime(
      int.parse(dMatch.group(1)!),
      int.parse(dMatch.group(2)!),
      int.parse(dMatch.group(3)!),
    );
  }
  return DateTime.tryParse(text);
}

/// 统一格式化楼层/评论时间：优先使用秒级时间戳，缺失时回退解析文本，仍无法解析则原样返回。
String formatReplyPostDate({
  int? timestampSeconds,
  String? fallbackText,
  TimeDisplayConfig config = TimeDisplayConfig.defaults,
  DateTime? now,
}) {
  DateTime? date;
  if (timestampSeconds != null && timestampSeconds > 0) {
    date = DateTime.fromMillisecondsSinceEpoch(timestampSeconds * 1000);
  } else {
    date = parseNgaPostDateString(fallbackText);
  }
  if (date == null) return fallbackText?.trim() ?? '';
  return config.formatDateTime(date, now: now);
}
