import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic.dart';

void main() {
  test('合集列表接受子版条目中的空关联帖 ID', () {
    final data = TopicListData.fromJson({
      '__T': {
        '0': {'tid': 1, 'subject': '合集主题'},
      },
      '__ROWS': 4036,
      '__T__ROWS': 32,
      '__T__ROWS_PAGE': 35,
      '__R__ROWS_PAGE': 20,
      '__F': {
        'fid': 784,
        'set_topic_tid': 27472427,
        'topped_topic': '',
        'sub_forums': {
          't27472427': {
            '0': 27472427,
            '1': '图书馆(资料交流区)',
            '2': '',
            '3': '',
            '4': 8208,
          },
        },
        '__SELECTED_FORUM': '',
      },
    }, 1);

    expect(data.topicList.values.single.subject, '合集主题');
    final child = data.forum.subForums!.single;
    expect(child.fid, 27472427);
    expect(child.type, 1);
    expect(child.tid, isNull);
  });

  test('用子版条目的标志位初始化父版主题可见性', () {
    final forum = ForumInfo.fromJson({
      'fid': 784,
      '__SELECTED_FORUM': '27472444,27472466',
      'sub_forums': {
        't27472427': {'0': 27472427, '1': '图书馆', '3': 27472427, '4': 542},
        't27472444': {'0': 27472444, '1': '殿堂之路', '3': '27472444', '4': 538},
        't27472466': {'0': 27472466, '1': '记忆回廊', '3': 27472466},
      },
    });

    final children = forum.subForums!;
    expect(children.map((child) => child.selected), [true, false, true]);
    expect(children.map((child) => child.tid), [27472427, 27472444, 27472466]);
  });

  test('无子版块时 sub_forums 为空字符串或 false 不抛 FormatException', () {
    for (final emptyValue in ['', ' ', false, null, const []]) {
      final data = TopicListData.fromJson({
        '__T': {
          '0': {'tid': 1, 'subject': '晴风村测试帖'},
        },
        '__ROWS': 1,
        '__T__ROWS': 1,
        '__T__ROWS_PAGE': 35,
        '__R__ROWS_PAGE': 20,
        '__F': {'fid': -7955747, 'sub_forums': emptyValue},
      }, 1);

      expect(data.topicList.values.single.subject, '晴风村测试帖');
      expect(data.forum.fid, -7955747);
      expect(data.forum.subForums, isEmpty);
    }
  });
}
