import 'package:flutter_test/flutter_test.dart';
import 'package:timeago/timeago.dart' as time_ago;

import 'package:flutter_nga/utils/custom_time_messages.dart';
import 'package:flutter_nga/utils/time_display.dart';

void main() {
  setUpAll(() {
    time_ago.setLocaleMessages('en', CustomTimeMessages());
  });

  final now = DateTime(2026, 12, 13, 22, 0);

  group('TimeDisplayConfig', () {
    test('social mode shows relative time within 2 days and omits current year beyond 2 days', () {
      const config = TimeDisplayConfig.defaults;
      expect(
        config.formatDateTime(DateTime(2026, 12, 13, 21, 40), now: now),
        '20分钟前',
      );
      expect(
        config.formatDateTime(DateTime(2026, 12, 12, 22, 0), now: now),
        '1天前',
      );
      // 超过 2 天且同年：默认不显示年
      expect(
        config.formatDateTime(DateTime(2026, 7, 26, 12, 5), now: now),
        '07-26 12:05',
      );
      // 跨年始终显示年份
      expect(
        config.formatDateTime(DateTime(2025, 7, 26, 12, 5), now: now),
        '2025-07-26 12:05',
      );
    });

    test('absolute mode always formats date/time without relative text', () {
      const config = TimeDisplayConfig(
        mode: TimeDisplayMode.absolute,
        pattern: TimeDisplayPattern.dateTimeDash,
        showCurrentYear: false,
      );
      expect(
        config.formatDateTime(DateTime(2026, 12, 13, 21, 40), now: now),
        '12-13 21:40',
      );
      expect(
        config.formatDateTime(DateTime(2025, 12, 13, 21, 40), now: now),
        '2025-12-13 21:40',
      );
    });

    test('supports all patterns and showCurrentYear toggle', () {
      final date = DateTime(2026, 3, 5, 9, 8);
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeDash,
          showCurrentYear: true,
        ).formatDateTime(date, now: now),
        '2026-03-05 09:08',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeSlash,
          showCurrentYear: false,
        ).formatDateTime(date, now: now),
        '03/05 09:08',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeSlash,
          showCurrentYear: true,
        ).formatDateTime(date, now: now),
        '2026/03/05 09:08',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeCn,
          showCurrentYear: false,
        ).formatDateTime(date, now: now),
        '3月5日 09:08',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateTimeCn,
          showCurrentYear: true,
        ).formatDateTime(date, now: now),
        '2026年3月5日 09:08',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateOnlyDash,
          showCurrentYear: false,
        ).formatDateTime(date, now: now),
        '03-05',
      );
      expect(
        const TimeDisplayConfig(
          mode: TimeDisplayMode.absolute,
          pattern: TimeDisplayPattern.dateOnlyDash,
          showCurrentYear: true,
        ).formatDateTime(date, now: now),
        '2026-03-05',
      );
    });

    test('formatReplyPostDate prefers timestamp, parses fallback text, and preserves unparseable text', () {
      final ts = DateTime(2026, 7, 26, 12, 0).millisecondsSinceEpoch ~/ 1000;
      expect(
        formatReplyPostDate(
          timestampSeconds: ts,
          fallbackText: '2020-01-01 00:00',
          now: now,
        ),
        '07-26 12:00',
      );
      expect(
        formatReplyPostDate(fallbackText: '2026-07-26 12:00', now: now),
        '07-26 12:00',
      );
      expect(formatReplyPostDate(fallbackText: '12:00', now: now), '12:00');
    });
  });
}
