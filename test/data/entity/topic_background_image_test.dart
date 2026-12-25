import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic.dart';

const _backgroundMisc = 'AQQAAAA';

Topic _topic({String? misc = _backgroundMisc, dynamic attachs}) =>
    Topic.fromJson({
      'tid': 28527210,
      'fid': 275,
      'subject': '凯尔萨斯的智慧试炼',
      'type': 8192,
      'topic_misc': misc,
      'attachs': ?attachs,
    });

void main() {
  const image = {'attachurl': 'mon_202109/16/7nQ8jdv-gobdKxT3cSia-5q.jpg'};
  const imageUrl =
      'https://img.nga.cn/attachments/mon_202109/16/7nQ8jdv-gobdKxT3cSia-5q.jpg';

  test('accepts both Map (__output=8) and List (__output=11) attachments', () {
    expect(_topic(attachs: {'0': image}).backgroundImageUrl, imageUrl);
    expect(_topic(attachs: [image]).backgroundImageUrl, imageUrl);
  });

  test('uses the first attachment that is an image', () {
    final topic = _topic(
      attachs: [
        {'attachurl': 'mon_202109/16/a.zip'},
        {'attachurl': null},
        '',
        image,
        {'attachurl': 'mon_202109/16/b.png'},
      ],
    );
    expect(topic.backgroundImageUrl, imageUrl);
  });

  test('is null without the flag or without an image attachment', () {
    expect(_topic(misc: null, attachs: [image]).backgroundImageUrl, isNull);
    expect(
      _topic(misc: 'AgDBn4s', attachs: [image]).backgroundImageUrl,
      isNull,
    );
    for (final attachs in [null, '', false, <dynamic>[], <String, dynamic>{}]) {
      expect(_topic(attachs: attachs).backgroundImageUrl, isNull);
    }
  });
}
