import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TopicParent.parse', () {
    test('returns null for null or empty string', () {
      expect(TopicParent.parse(null), isNull);
      expect(TopicParent.parse(''), isNull);
    });

    test('uses string value as name', () {
      expect(TopicParent.parse('版面名')?.name, '版面名');
    });

    test('reads name from map key 2', () {
      expect(TopicParent.parse({'2': '父版'})?.name, '父版');
    });
  });

  group('Topic.unescapedSubject', () {
    test('pre-decodes HTML entities in Topic.fromJson', () {
      final topic = Topic.fromJson({
        'tid': 1,
        'subject': 'A &amp; B &lt;C&gt;',
      });

      expect(topic.subject, 'A &amp; B &lt;C&gt;');
      expect(topic.unescapedSubject, 'A & B <C>');
    });

    test('falls back to unescaping for const Topic instances', () {
      const topic = Topic(tid: 2, subject: 'Hello &quot;NGA&quot;');

      expect(topic.unescapedSubject, 'Hello "NGA"');
    });

    test('returns identical string when no HTML entity is present', () {
      const raw = '纯文本标题';
      final topic = Topic.fromJson({'tid': 3, 'subject': raw});

      expect(identical(topic.unescapedSubject, raw), isTrue);
    });
  });
}
