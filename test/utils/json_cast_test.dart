import 'package:flutter_nga/utils/json_cast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('asJsonMap', () {
    test('returns Map<String, dynamic> as-is', () {
      final source = <String, dynamic>{'tid': 1};
      expect(asJsonMap(source, 'Topic.tid'), same(source));
    });

    test('converts a generic Map', () {
      final result = asJsonMap({'tid': 1}, 'Topic');
      expect(result['tid'], 1);
    });

    test('throws with field path when value is a String', () {
      expect(
        () => asJsonMap('', 'TopicListData.__T'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('TopicListData.__T'),
          ),
        ),
      );
    });

    test('asJsonMapOrNull returns null for null', () {
      expect(asJsonMapOrNull(null, 'UserInfo.reputation'), isNull);
    });

    test('asJsonIndexedMapOrNull treats empty PHP sentinels as null', () {
      expect(asJsonIndexedMapOrNull(null, 'ForumInfo.sub_forums'), isNull);
      expect(asJsonIndexedMapOrNull('', 'ForumInfo.sub_forums'), isNull);
      expect(asJsonIndexedMapOrNull('   ', 'ForumInfo.sub_forums'), isNull);
      expect(asJsonIndexedMapOrNull(false, 'ForumInfo.sub_forums'), isNull);
      expect(asJsonIndexedMapOrNull(const [], 'ForumInfo.sub_forums'), isEmpty);
      expect(asJsonIndexedMapOrNull({'0': 'a'}, 'ForumInfo.sub_forums'), {
        '0': 'a',
      });
    });

    test('asJsonIndexedMapOrNull still throws for non-empty String', () {
      expect(
        () => asJsonIndexedMapOrNull('unexpected', 'ForumInfo.sub_forums'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('ForumInfo.sub_forums'),
          ),
        ),
      );
    });
  });

  test('asJsonText 去掉首尾空白，空值返回默认值', () {
    expect(asJsonText(' a '), 'a');
    expect(asJsonText(12), '12');
    expect(asJsonText(null), '');
    expect(asJsonText(' ', '0'), '0');
  });
}
