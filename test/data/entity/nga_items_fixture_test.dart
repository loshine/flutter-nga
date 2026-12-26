import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/post_item.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/data/parser/topic_web_html_parser.dart';
import 'package:flutter_nga/utils/avatar_look.dart';

/// 样本的抓取时间，buff 有结束时间，不能用系统时间。
final _capturedAt = DateTime.fromMillisecondsSinceEpoch(1798308525 * 1000);

dynamic _load(String name) =>
    jsonDecode(File('test/fixtures/nga_items/$name.json').readAsStringSync());

String _items(List<PostItem> items) =>
    items.map((item) => '${item.id}×${item.count}').join(' ');

String? _file(String? url) => url?.split('/').last;

AvatarLook _look(User user, {DateTime? now}) =>
    resolveAvatarLook(user.avatar, user.buffs, now: now ?? _capturedAt);

void main() {
  for (final format in ['output8', 'output11']) {
    group('真实样本 $format', () {
      TopicDetailData topic(String name) => TopicDetailData.fromJson(
        Map<String, dynamic>.from(_load('$name.$format')['data'] as Map),
      );
      List<Reply> hotReplies(String name, String floor) {
        final data = _load('$name.$format')['data'] as Map;
        final replies = data['__R'];
        final raw = replies is List
            ? replies[int.parse(floor)]
            : replies[floor];
        final hot = (raw as Map)['hotreply'];
        return [
          for (final item in hot is Map ? hot.values : hot as List)
            Reply.fromJson(Map<String, dynamic>.from(item as Map)),
        ];
      }

      test('变头像在到期后恢复', () {
        final users = topic('read_avatar_morph').userList;
        final user = users['1001']!;
        expect(_file(_look(user).url), 'a_paimon.png');
        expect(_look(user).frame, isNull);

        final end = user.buffs.single.end;
        DateTime at(int seconds) =>
            DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        expect(_file(_look(user, now: at(end)).url), 'a_paimon.png');
        expect(_look(user, now: at(end + 1)).url, user.avatar);

        expect(users['1002']!.buffs, isEmpty);
        expect(_look(users['1002']!).url, users['1002']!.avatar);
      });

      test('用户信息接口的 buffs 不分组', () {
        final data = _load('ucp_avatar_morph.$format')['data'];
        final info = UserInfo.fromJson(
          (data is List ? data.first : (data as Map)['0']) as Map,
        );
        expect(info.buffs.single.type, UserBuff.typeMorph);
        final look = resolveAvatarLook(
          info.avatar,
          info.buffs,
          now: _capturedAt,
        );
        expect(_file(look.url), 'a_paimon.png');
      });

      test('头像框按 VIP 与最新一条判断', () {
        final users = topic('read_avatar_frames').userList;
        final frames = {
          for (final MapEntry(:key, :value) in users.entries)
            key: _file(_look(value).frame?.url),
        };
        expect(frames, {
          '1004': '120_25.png',
          '1005': '120_26.png',
          '1006': '120_25.png',
          '1007': '120_7.png',
          '1008': '120_10.png',
          '1009': null,
          '1010': null,
        });
      });

      test('其他 buff 的各种格式', () {
        final users = topic('read_buff_shapes').userList;
        expect(_look(users['1011']!).url, isNull);
        for (final MapEntry(:key, :value) in users.entries) {
          expect(value.buffs, isNotEmpty, reason: key);
          expect(_look(value).frame, isNull, reason: key);
          if (key != '1011') {
            expect(_look(value).url, value.avatar, reason: key);
          }
        }
        // 匿名用户的 103 只有一层，字段顺序也不同。
        final anonymous = users['-1']!.buffs.single;
        expect(anonymous.type, 103);
        expect(anonymous.end, greaterThan(1798308525));
        // 五条 129 取 id 最大的一条，其值不是 VIP。
        final privileges = users['1015']!.buffs;
        expect(privileges, hasLength(5));
        expect(
          privileges.latest(UserBuff.typePrivilege, _capturedAt)!.value,
          isNot(UserBuff.vipValue),
        );
        // 过期的 125 仍会返回。
        final expired = users['1016']!.buffs;
        expect(expired.map((buff) => buff.type), contains(125));
        expect(expired.latest(125, _capturedAt), isNull);
      });

      test('楼层道具按数量排序', () {
        final replies = topic('read_post_items').replyList;
        expect(_items(replies['0']!.items), '13×7 14×4 10×4 20×1 17×1 15×1');
        expect(_items(replies['1']!.items), '10×1');
        expect(replies['2']!.items, isEmpty);
        expect(
          _items(topic('read_post_items_effect').replyList['0']!.items),
          '13×2 25×1',
        );
        expect(
          _items(topic('read_post_items_overflow').replyList['0']!.items),
          '13×48 15×45 10×24 17×22 12×16 14×13 11×1',
        );
      });

      test('热评带道具，贴条和占位楼层没有', () {
        expect(hotReplies('read_post_items', '0').map((r) => _items(r.items)), [
          '10×1',
          '14×2 13×1',
          '',
          '10×1',
        ]);
        final replies = topic('read_post_items_comments').replyList;
        expect(_items(replies['0']!.items), '14×1');
        expect(_items(replies['2']!.items), '13×4 17×3');
        final comments = [for (final r in replies.values) ...r.commentList];
        expect(comments, isNotEmpty);
        expect(comments.every((c) => c.items.isEmpty), isTrue);

        final placeholders = topic('read_comment_placeholder').replyList;
        expect(placeholders.values.every((r) => r.items.isEmpty), isTrue);
      });
    });
  }

  group('网页 HTML', () {
    final calls = (_load('html_post_args') as List).cast<Map>();

    test('道具参数的顺序不影响结果', () {
      final sixKinds = calls.first['items'] as String;
      expect(
        _items(PostItem.listFromWebArg(sixKinds)),
        '13×7 14×4 10×4 20×1 17×1 15×1',
      );
      expect(PostItem.listFromWebArg('0'), isEmpty);
      expect(PostItem.listFromWebArg(''), isEmpty);
    });

    for (final call in calls) {
      final source = call['call'] as String;
      final floor = RegExp(r'proc\(\s*(\d+),').firstMatch(source)?.group(1);
      if (floor == null) continue;
      test('楼层参数：${call['case']}', () {
        final data = TopicWebHtmlParser.parse('''
<html><body><script>
var __CURRENT_FID=1,__CURRENT_TID=900001;
commonui.userInfo.setAll({"1020":{"uid":1020,"username":"样本用户"}});
</script>
<table><tr><td id='postcontainer$floor'>
<h3 id='postsubject$floor'>标题</h3>
<span id='postcontent$floor'>正文</span>
</td></tr></table>
<script>$source</script></body></html>''', requestedPage: 1);
        final expected = call['items'] as String?;
        expect(
          _items(data.replyList.values.single.items),
          expected == null ? '' : _items(PostItem.listFromWebArg(expected)),
        );
      });
    }
  });

  test('格式异常的数据直接跳过', () {
    for (final raw in [null, '', false, 0, [], {}]) {
      expect(UserBuff.listFromJson(raw), isEmpty);
      expect(PostItem.listFromJson(raw), isEmpty);
    }
    expect(
      UserBuff.listFromJson({
        '131': {'0': 'x', '1': null},
        '120': 1,
        '129': {},
      }),
      isEmpty,
    );
    expect(PostItem.listFromJson({'a': 1, '14': 'x', '13': 0}), isEmpty);
  });
}
