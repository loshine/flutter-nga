import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/conversation.dart';
import 'package:flutter_nga/data/entity/message.dart';
import 'package:flutter_nga/data/entity/toggle_like_reaction.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';

import '../../test_utils/recording_http_client_adapter.dart';

Dio _createDio(ResponseBody Function(RequestOptions options) responder) {
  final dio = Dio()
    ..options.baseUrl = 'https://bbs.nga.cn/'
    ..httpClientAdapter = RecordingHttpClientAdapter(responder);
  NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
  return dio;
}

void main() {
  group('NgaDioConfigurator server error polymorphism', () {
    test(
      'extracts __MESSAGE when serialized as a List under __output=11',
      () async {
        final dio = _createDio(
          (_) => ResponseBody.fromBytes(
            gbk.encode('{"data":{"__MESSAGE":[403,"需要登录"]}}'),
            200,
          ),
        );

        await expectLater(
          () => dio.get<Map<String, dynamic>>('read.php?__output=11&tid=1'),
          throwsA(
            isA<NgaDioException>()
                .having((e) => e.kind, 'kind', NgaDioErrorKind.serverError)
                .having((e) => e.error, 'error', '需要登录'),
          ),
        );
      },
    );

    test('extracts error message from non-zero key or List', () async {
      var step = 0;
      final dio = _createDio((_) {
        step++;
        if (step == 1) {
          return ResponseBody.fromBytes(
            gbk.encode('{"error":{"code":403,"msg":"无权访问"}}'),
            200,
          );
        }
        return ResponseBody.fromBytes(gbk.encode('{"error":["频率过快"]}'), 200);
      });

      await expectLater(
        () => dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1'),
        throwsA(
          isA<NgaDioException>()
              .having((e) => e.kind, 'kind', NgaDioErrorKind.serverError)
              .having((e) => e.error, 'error', '无权访问'),
        ),
      );

      await expectLater(
        () => dio.get<Map<String, dynamic>>('read.php?__output=8&tid=1'),
        throwsA(
          isA<NgaDioException>()
              .having((e) => e.kind, 'kind', NgaDioErrorKind.serverError)
              .having((e) => e.error, 'error', '频率过快'),
        ),
      );
    });
  });

  group('UserInfo polymorphic fields', () {
    test('handles Map/List avatars, numeric usernames, string ints, and empty Lists', () {
      final mapAvatarUser = UserInfo.fromJson({
        'uid': '10086',
        'username': 123456,
        'gid': '39',
        'groupid': '39',
        'memberid': '39',
        'group': 999,
        'regdate': '1700000000',
        'avatar': {
          'l': 2,
          '0': 'https://img.nga.cn/a.png',
          '1': 'https://img.nga.cn/b.png',
        },
        'sign': 42,
        'posts': '88',
        'fame': '-10',
        'money': '',
        'adminForums': [],
        'userForum': [],
        'reputation': [],
      });

      expect(mapAvatarUser.uid, 10086);
      expect(mapAvatarUser.username, '123456');
      expect(mapAvatarUser.group, '999');
      expect(mapAvatarUser.avatar, 'https://img.nga.cn/a.png');
      expect(mapAvatarUser.sign, '42');
      expect(mapAvatarUser.posts, 88);
      expect(mapAvatarUser.fame, -10);
      expect(mapAvatarUser.money, isNull);
      expect(mapAvatarUser.adminForums, isNull);
      expect(mapAvatarUser.userForum, isNull);
      expect(mapAvatarUser.reputation, isEmpty);

      final listAvatarUser = UserInfo.fromJson({
        'uid': 200,
        'avatar': ['https://img.nga.cn/list.png'],
        'reputation': {
          '61': ['声望名', '462', '说明'],
          'non_numeric': {'0': 'ignored'},
        },
      });
      expect(listAvatarUser.avatar, 'https://img.nga.cn/list.png');
      expect(listAvatarUser.reputation, hasLength(2));
      expect(listAvatarUser.reputation!.first.id, 61);
      expect(listAvatarUser.reputation!.first.value, 462);
    });
  });

  group('ToggleLikeReaction & BlockInfoData polymorphic fields', () {
    test('ToggleLikeReaction accepts String/null countChange and non-String message', () {
      final r1 = ToggleLikeReaction.fromJson({'0': '操作成功', '1': '-1'});
      expect(r1.message, '操作成功');
      expect(r1.countChange, -1);

      final r2 = ToggleLikeReaction.fromJson({'0': 200, '1': null});
      expect(r2.message, '200');
      expect(r2.countChange, 0);
    });

    test('BlockInfoData handles null, int, and bool empty payloads', () {
      for (final raw in [null, 0, false, '']) {
        final info = BlockInfoData.fromJson({'0': raw});
        expect(info.blockUserList, isEmpty);
        expect(info.blockWordList, isEmpty);
      }
    });
  });

  group(
    'TopicListData / ForumInfo / TopicParent / TopicReply polymorphic fields',
    () {
      test(
        'handles empty List __T / __F, string counts, and int topped_topic',
        () {
          final emptyList = TopicListData.fromJson({
            '__T': [],
            '__F': [],
            '__ROWS': '',
            '__T__ROWS': '0',
            '__T__ROWS_PAGE': '35',
            '__R__ROWS_PAGE': '20',
          }, 1);
          expect(emptyList.topicList, isEmpty);
          expect(emptyList.rows, isNull);
          expect(emptyList.maxPage, 1);

          final forumWithIntTopped = ForumInfo.fromJson({
            'fid': '784',
            'topped_topic': 123456,
            'sub_forums': {
              't100': {'0': '100', '1': 404, '2': 500, '3': '200', '4': '4'},
            },
          });
          expect(forumWithIntTopped.fid, 784);
          expect(forumWithIntTopped.topForumId, 123456);
          expect(forumWithIntTopped.subForums!.single.fid, 100);
          expect(forumWithIntTopped.subForums!.single.name, '404');
          expect(forumWithIntTopped.subForums!.single.desc, '500');
          expect(forumWithIntTopped.subForums!.single.selected, isTrue);

          final forumWithStrTopped = ForumInfo.fromJson({
            'fid': 784,
            'topped_topic': '654321',
          });
          expect(forumWithStrTopped.topForumId, 654321);

          expect(TopicParent.fromJson({'2': 1024}).name, '1024');

          final reply = TopicReply.fromJson({
            'tid': '11',
            'pid': '22',
            'authorid': 33,
            'type': '4',
            'postdate': 1700000000,
            'subject': 55,
            'content': null,
          });
          expect(reply.tid, 11);
          expect(reply.pid, 22);
          expect(reply.type, 4);
          expect(reply.subject, '55');
          expect(reply.content, '');
        },
      );
    },
  );

  group('Message & Conversation polymorphic fields', () {
    test('MessageListData handles empty List userInfo/allmsgs and bool/zero nextPage', () {
      final empty = MessageListData.fromJson({
        'userInfo': [],
        'allmsgs': [],
        'nextPage': 0,
        'currentPage': '1',
      });
      expect(empty.userList, isEmpty);
      expect(empty.messageList, isEmpty);
      expect(empty.hasNext, isFalse);

      final boolNext = MessageListData.fromJson({
        'userInfo': [],
        'allmsgs': [],
        'nextPage': true,
      });
      expect(boolNext.hasNext, isTrue);

      final falseNext = MessageListData.fromJson({
        'userInfo': [],
        'allmsgs': [],
        'nextPage': false,
      });
      expect(falseNext.hasNext, isFalse);
    });

    test('ConversationListData ignores extra scalar metadata and handles bool nextPage', () {
      final data = ConversationListData.fromJson({
        'nextPage': true,
        'currentPage': '1',
        'rowsPerPage': '20',
        'length': 1,
        '0': {'mid': '10', 'from': '1', 'subject': 123, 'bit': '1'},
      });
      expect(data.hasNext, isTrue);
      expect(data.conversationList, hasLength(1));
      expect(data.conversationList.single.mid, 10);
      expect(data.conversationList.single.subject, '123');
    });
  });

  group('Repository polymorphic unpacking', () {
    test('MessageDataRepository handles List/String/null data[0]', () async {
      final dio = _createDio((options) {
        final uri = options.uri.toString();
        if (uri.contains('__act=if')) {
          return ResponseBody.fromBytes(
            gbk.encode('{"data":{"0":[1,1700000000,2,3,4]}}'),
            200,
          );
        }
        return ResponseBody.fromBytes(gbk.encode('{"data":{"0":"暂无数据"}}'), 200);
      });
      final repo = MessageDataRepository(dio);

      final notiInfo = await repo.getNotificationInfo();
      expect(notiInfo.hasUnreadMessage, isTrue);
      expect(notiInfo.unreadReplyCount, 2);
      expect(notiInfo.unreadMessageCount, 3);
      expect(notiInfo.unreadSystemNotificationCount, 4);

      final convs = await repo.getConversationList(1);
      expect(convs.conversationList, isEmpty);

      final msgs = await repo.getMessageList(1, 1);
      expect(msgs.messageList, isEmpty);
    });

    test('TopicDataRepository.getTopicTagList handles empty List and List/int tag values', () async {
      final db = await databaseFactoryMemory.openDatabase('tag_test.db');
      addTearDown(db.close);

      var step = 0;
      final dio = _createDio((_) {
        step++;
        if (step == 1) {
          return ResponseBody.fromBytes(gbk.encode('{"data":{"0":[]}}'), 200);
        }
        return ResponseBody.fromBytes(
          gbk.encode(
            '{"data":{"0":{"1":[1024],"2":{"0":"讨论"},"meta":"skip"}}}',
          ),
          200,
        );
      });
      final repo = TopicDataRepository(db, dio);

      expect(await repo.getTopicTagList(7), isEmpty);
      final tags = await repo.getTopicTagList(7);
      expect(tags, const [(id: 1, content: '1024'), (id: 2, content: '讨论')]);
    });
  });
}
