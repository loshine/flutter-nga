import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

import '../test_utils/widget_test_helpers.dart';

void main() {
  group('TopicMiscStyle.parse', () {
    test('returns empty for null, blank, truncated, and invalid base64', () {
      expect(TopicMiscStyle.parse(null), same(TopicMiscStyle.empty));
      expect(TopicMiscStyle.parse(''), same(TopicMiscStyle.empty));
      expect(TopicMiscStyle.parse('   '), same(TopicMiscStyle.empty));
      // 仅 1~4 字节，不足一个完整 5 字节段时不越界
      expect(
        TopicMiscStyle.parse(base64.encode([1])),
        same(TopicMiscStyle.empty),
      );
      expect(
        TopicMiscStyle.parse(base64.encode([1, 0, 0, 1])),
        same(TopicMiscStyle.empty),
      );
      // 非法字符与非法 base64 长度安全降级
      expect(TopicMiscStyle.parse('!@#\$%'), same(TopicMiscStyle.empty));
      expect(TopicMiscStyle.parse('A'), same(TopicMiscStyle.empty));
    });

    test('returns empty singleton when only non-style segments exist', () {
      final onlyStid = encodeTopicMiscRecords([(type: 2, value: 42319876)]);
      expect(TopicMiscStyle.parse(onlyStid), same(TopicMiscStyle.empty));
    });

    test('parses legacy 6-byte padded single record and unpadded base64', () {
      // 既有测试样本：首字节 1，第 5 字节 1（红色），末尾多 1 字节 0
      final legacy = TopicMiscStyle.parse('AQAAAAEA');
      expect(legacy.subjectColor, TopicSubjectColor.red);
      expect(legacy.isBold, isFalse);

      final unpadded = TopicMiscStyle.parse(
        encodeTopicMiscRecords([
          (
            type: 1,
            value:
                TopicSubjectColor.orange.mask |
                TopicMiscStyle.boldMask |
                TopicMiscStyle.italicMask,
          ),
        ], pad: false),
      );
      expect(unpadded.subjectColor, TopicSubjectColor.orange);
      expect(unpadded.isBold, isTrue);
      expect(unpadded.isItalic, isTrue);
      expect(unpadded.isStrikethrough, isFalse);
    });

    test(
      'parses multi-segment TLV when stid (type=2) precedes font (type=1)',
      () {
        final raw = encodeTopicMiscRecords([
          (type: 2, value: 42319876),
          (
            type: 1,
            value:
                TopicSubjectColor.orange.mask |
                TopicMiscStyle.boldMask |
                TopicMiscStyle.strikethroughMask,
          ),
        ], pad: false);

        final parsed = TopicMiscStyle.parse(raw);
        expect(parsed.subjectColor, TopicSubjectColor.orange);
        expect(parsed.isBold, isTrue);
        expect(parsed.isItalic, isFalse);
        expect(parsed.isStrikethrough, isTrue);
      },
    );

    test(
      'skips unknown 5-byte segments and merges multiple type=1 segments',
      () {
        final raw = encodeTopicMiscRecords([
          (type: 3, value: 99),
          (type: 1, value: TopicSubjectColor.silver.mask),
          (type: 2, value: 12345),
          (type: 1, value: TopicMiscStyle.boldMask),
        ]);

        final parsed = TopicMiscStyle.parse(raw);
        expect(parsed.subjectColor, TopicSubjectColor.silver);
        expect(parsed.isBold, isTrue);
      },
    );

    test('reads the background image flag from a real topic_misc', () {
      final style = TopicMiscStyle.parse('AQQAAAA');
      expect(style.hasBackgroundImage, isTrue);
      expect(style.subjectColor, isNull);
      expect(style.isBold, isFalse);
      expect(TopicMiscStyle.parse('AgDBn4s').hasBackgroundImage, isFalse);
    });

    test('lists tags visible to every user in the web order', () {
      TopicMiscStyle styleOf(int value) => TopicMiscStyle.parse(
        encodeTopicMiscRecords([(type: 1, value: value)]),
      );

      // 取值与网页版 js_commonui.js 的 TMB 表一致
      final all = styleOf(
        131072 | 2097152 | 33554432 | 1073741824 | 65536 | 262144,
      );
      expect(all.tags(isAssemble: true).map((t) => t.label), [
        '全锁',
        '全匿',
        '全隐',
        '单帖',
        '直播',
        '倒序',
      ]);
      // 「全锁」只对合集生效
      expect(
        all.tags(isAssemble: false),
        isNot(contains(TopicMiscTag.allLocked)),
      );
      // 开放、下沉、折叠、带图只有版主可见
      expect(
        styleOf(256 | 524288 | 16777216 | 67108864).tags(isAssemble: true),
        isEmpty,
      );
    });

    test('handles URL-safe base64 characters', () {
      // 0xFB 0xFF 含 + / 字符，转 URL-safe - _ 后应能正常解析
      final std = encodeTopicMiscRecords([
        (type: 2, value: 0x00FBFFFF),
        (type: 1, value: TopicSubjectColor.blue.mask),
      ]);
      final urlSafe = std.replaceAll('+', '-').replaceAll('/', '_');
      final parsed = TopicMiscStyle.parse(urlSafe);
      expect(parsed.subjectColor, TopicSubjectColor.blue);
    });

    test('resolves distinct readable colors for light and dark themes', () {
      for (final color in TopicSubjectColor.values) {
        final light = color.resolve(Brightness.light);
        final dark = color.resolve(Brightness.dark);
        expect(light, isNot(dark));
        // 亮色模式下文字偏深、暗色模式下文字偏亮
        expect(light.computeLuminance(), lessThan(dark.computeLuminance()));
      }
    });

    test(
      'Topic and TopicHistory expose cached miscStyle and normalize fields',
      () {
        final raw = encodeTopicMiscRecords([
          (type: 2, value: 777),
          (
            type: 1,
            value: TopicSubjectColor.green.mask | TopicMiscStyle.italicMask,
          ),
        ], pad: false);

        final topic = Topic.fromJson({
          'tid': 1,
          'fid': 2,
          'subject': '测试',
          'lastposter': 12345,
          'topic_misc': raw,
        });
        final history = TopicHistory(
          tid: 1,
          fid: 2,
          subject: '测试',
          topicMisc: raw,
          type: 0,
        );

        expect(topic.lastPoster, '12345');
        expect(identical(topic.miscStyle, topic.miscStyle), isTrue);
        expect(identical(history.miscStyle, history.miscStyle), isTrue);
        expect(topic.miscStyle.isItalic, isTrue);
        expect(history.miscStyle.isItalic, isTrue);
        expect(
          topic.miscStyle.resolveSubjectColor(Brightness.dark),
          TopicSubjectColor.green.resolve(Brightness.dark),
        );
        expect(
          history.miscStyle.resolveSubjectColor(Brightness.light),
          TopicSubjectColor.green.resolve(Brightness.light),
        );
      },
    );
  });
}
