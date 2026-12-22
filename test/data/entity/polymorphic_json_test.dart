import 'package:dio/dio.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/conversation.dart';
import 'package:flutter_nga/data/entity/message.dart';
import 'package:flutter_nga/data/entity/toggle_like_reaction.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/forum_repository.dart';
import 'package:flutter_nga/data/repository/message_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/user/user_info_provider.dart';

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
          expect(reply.postDateTimestamp, 1700000000);
          expect(reply.authorIdInt, 33);
          expect(reply.subject, '55');
          expect(reply.content, '');
          expect(reply.displayContent, '55');

          final topicWithReply = Topic.fromJson({
            'tid': '11',
            'fid': '-7',
            'subject': '原帖标题',
            '__P': {
              'tid': '11',
              'pid': '22',
              'authorid': '33',
              'type': 0,
              'postdate': '1700000123',
              'subject': '回复小标题',
              'content': '回复正文内容',
            },
          });
          expect(topicWithReply.reply, isNotNull);
          expect(topicWithReply.reply!.pid, 22);
          expect(topicWithReply.reply!.postDateTimestamp, 1700000123);
          expect(topicWithReply.reply!.displayContent, '回复小标题<br/>回复正文内容');

          // __P 为空列表、空字符串或缺失时应安全回退为 null
          expect(Topic.fromJson({'tid': 1, '__P': []}).reply, isNull);
          expect(Topic.fromJson({'tid': 1, '__P': ''}).reply, isNull);
          expect(Topic.fromJson({'tid': 1}).reply, isNull);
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

    test(
      'BlockInfoData & write endpoints reject malformed / false responses',
      () async {
        // P1-3 & M1: 缺少 "0"、非空异常对象或未知非空字符串必须抛错，阻止清空并覆盖服务端屏蔽名单
        expect(
          () => BlockInfoData.fromJson({
            'error': {'code': 403},
          }),
          throwsFormatException,
        );
        expect(
          () => BlockInfoData.fromJson({
            '0': {'unexpected': true},
          }),
          throwsFormatException,
        );
        expect(
          () => BlockInfoData.fromJson({'0': true}),
          throwsFormatException,
        );
        expect(
          () => BlockInfoData.fromJson({'0': 'unexpected text'}),
          throwsFormatException,
        );

        // P1-4 & M4: ToggleLikeReaction 拒绝缺失、false 与纯空白文案
        expect(() => ToggleLikeReaction.fromJson({}), throwsFormatException);
        expect(
          () => ToggleLikeReaction.fromJson({'0': false}),
          throwsFormatException,
        );
        expect(
          () => ToggleLikeReaction.fromJson({'0': '   '}),
          throwsFormatException,
        );

        // P1-4 & M4: 收藏、取消收藏、上传鉴权、屏蔽名单、私信与子版块写操作拒绝 false / 缺失字段
        final db = await databaseFactoryMemory.openDatabase(
          'write_guard_test.db',
        );
        addTearDown(db.close);
        final falseDio = _createDio(
          (_) => ResponseBody.fromBytes(
            gbk.encode('{"data":{"0":false,"auth":false}}'),
            200,
          ),
        );
        final topicRepo = TopicDataRepository(db, falseDio);
        final userRepo = UserDataRepository(db, falseDio);
        final messageRepo = MessageDataRepository(falseDio);
        final forumRepo = ForumDataRepository(db, falseDio, () async => null);

        await expectLater(
          () => topicRepo.addFavouriteTopic(1, 11),
          throwsFormatException,
        );
        await expectLater(
          () => topicRepo.deleteFavouriteTopic(1, 11, pid: null),
          throwsFormatException,
        );
        await expectLater(
          () => topicRepo.getAuthCode(7, 1, 'reply'),
          throwsFormatException,
        );
        await expectLater(
          () => userRepo.setBlockInfo(BlockInfoData(const ['u1'], const [])),
          throwsFormatException,
        );
        await expectLater(
          () => messageRepo.removeMessageBlock(7),
          throwsFormatException,
        );
        await expectLater(
          () => forumRepo.addChildForumSubscription(1, 7),
          throwsFormatException,
        );
        await expectLater(
          () => forumRepo.deleteChildForumSubscription(1, 7),
          throwsFormatException,
        );

        // auth 缺失或空白、写操作返回空白文案均抛 FormatException；getForumByName 兼容空数组
        final blankDio = _createDio((options) {
          if (options.path.contains('forum.php')) {
            return ResponseBody.fromBytes(gbk.encode('{"data":[]}'), 200);
          }
          return ResponseBody.fromBytes(
            gbk.encode('{"data":{"0":"   "}}'),
            200,
          );
        });
        final blankTopicRepo = TopicDataRepository(db, blankDio);
        final blankUserRepo = UserDataRepository(db, blankDio);
        final blankForumRepo = ForumDataRepository(
          db,
          blankDio,
          () async => null,
        );
        await expectLater(
          () => blankTopicRepo.getAuthCode(7, 1, 'reply'),
          throwsFormatException,
        );
        await expectLater(
          () => blankTopicRepo.addFavouriteTopic(1, 11),
          throwsFormatException,
        );
        await expectLater(
          () =>
              blankUserRepo.setBlockInfo(BlockInfoData(const ['u1'], const [])),
          throwsFormatException,
        );
        expect(await blankForumRepo.getForumByName('不存在的版块'), isEmpty);

        // M3: getBlockInfo / setBlockInfo 不手写原始含中文路径的 baseUrl Referer
        final customAdapter = RecordingHttpClientAdapter(
          (_) => ResponseBody.fromBytes(gbk.encode('{"data":{"0":""}}'), 200),
        );
        final customDio = Dio()
          ..options.baseUrl = 'http://example.test/示例/'
          ..httpClientAdapter = customAdapter;
        NgaDioConfigurator(
          () async => null,
          enableLogging: false,
        ).configure(customDio);
        final customUserRepo = UserDataRepository(db, customDio);
        await customUserRepo.getBlockInfo();
        expect(
          customAdapter.requests.single.headers['Referer'],
          'http://example.test/',
        );
      },
    );

    test('ForumInfo tolerates scalar sub_forums; TopicListData allows empty rows and TopicHistory handles null type', () {
      // P1-1: sub_forums 为 0 / "0" 等标量时不抛错
      for (final raw in [0, '0', '', false, null]) {
        final forum = ForumInfo.fromJson({'fid': 7, 'sub_forums': raw});
        expect(forum.subForums, isEmpty);
      }

      // P1-5 & M5: 缺少全部特征键抛错，但允许非版块空列表（如 __ROWS: 0）
      expect(
        () => TopicListData.fromJson({'unexpected': 1}, 1),
        throwsFormatException,
      );
      expect(TopicListData.fromJson({'__ROWS': 0}, 1).topicList, isEmpty);
      expect(TopicListData.fromJson({'__ROWS': 0}, 1).maxPage, 1);

      // 主题列表分页应使用 __T__ROWS_PAGE (35) 而非 __R__ROWS_PAGE (20)，且对 0 安全回退
      final pagedList = TopicListData.fromJson({
        '__ROWS': 180,
        '__T__ROWS_PAGE': 35,
        '__R__ROWS_PAGE': 20,
      }, 1);
      expect(pagedList.maxPage, 6);
      final singlePageList = TopicListData.fromJson({
        '__ROWS': 25,
        '__T__ROWS_PAGE': 35,
        '__R__ROWS_PAGE': 20,
      }, 1);
      expect(singlePageList.maxPage, 1);
      final zeroPageSizeList = TopicListData.fromJson({
        '__ROWS': 70,
        '__T__ROWS_PAGE': 0,
        '__R__ROWS_PAGE': 0,
      }, 1);
      expect(zeroPageSizeList.topicRows, 35);
      expect(zeroPageSizeList.rRows, 20);
      expect(zeroPageSizeList.maxPage, 2);

      // P1-7 & M2: 跳过缺少 tid 的条目、补全 __F.fid，且缺 type 生成的 TopicHistory 掩码不抛空指针
      final list = TopicListData.fromJson({
        '__F': {'fid': 784},
        '__T': [
          {'subject': '无tid条目'},
          {'tid': 42, 'subject': '正常条目'},
        ],
      }, 1);
      expect(list.topicList.length, 1);
      final topic = list.topicList.values.single;
      expect(topic.tid, 42);
      expect(topic.fid, 784);
      final history = topic.createHistory();
      expect(history.type, isNull);
      expect(history.locked(), isFalse);
      expect(history.hasAttachment(), isFalse);
      expect(history.isAssemble(), isFalse);
    });

    test('TopicDetailData skips malformed comment/attach items, preserves List __U uids without collision, and guards zero replyPageRows', () {
      final detail = TopicDetailData.fromJson({
        '__U': [
          {'uid': 1, 'username': '真实用户1'},
          {'username': '缺uid占位'},
          {'uid': 42, 'username': '真实用户42'},
        ],
        '__T': {'tid': 100, 'subject': '测试'},
        '__R': [
          {
            'pid': 99,
            'authorid': 42,
            'content': '正常正文',
            'comment': [
              {'pid': 100, 'content': '正常评论'},
              false,
            ],
            'attachs': [
              null,
              {'attachurl': 'a.jpg'},
            ],
          },
        ],
        '__ROWS': 1,
        '__R__ROWS_PAGE': '0',
      });

      // P1-6 & N3: List __U 保留元素自身 UID，跳过缺 uid 项不覆盖真实 UID "1"
      expect(detail.userList['1']?.username, '真实用户1');
      expect(detail.userList['42']?.uid, 42);
      expect(detail.userList['42']?.username, '真实用户42');
      expect(detail.userList.length, 2);
      // P1-2: 跳过异常 comment / attachs 条目但保留正常条目与正文
      final reply = detail.replyList['0']!;
      expect(reply.content, '正常正文');
      expect(reply.commentList.length, 1);
      expect(reply.commentList.single.content, '正常评论');
      expect(reply.attachmentList.length, 1);
      // P1-12: __R__ROWS_PAGE 为 0 时安全回退，maxPage 不抛 Infinity toInt
      expect(detail.replyPageRows, 20);
      expect(detail.maxPage, 1);
    });

    test('UserInfoNotifier tolerates null money/fame/registerDate and non-numeric adminForums key', () async {
      // P0-1: 实体层返回 null 数值时，UserInfoNotifier 不抛空指针
      final db = await databaseFactoryMemory.openDatabase('user_info_null.db');
      addTearDown(db.close);
      final dio = _createDio(
        (_) => ResponseBody.fromBytes(
          gbk.encode(
            '{"data":{"0":{"uid":"10086","username":"tester","regdate":"","fame":"","money":"","reputation":[],"adminForums":{"bad":"skip","7":"议事厅"},"userForum":{"0":"bad","1":"个人版"}}}}',
          ),
          200,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          userRepositoryProvider.overrideWithValue(UserDataRepository(db, dio)),
        ],
      );
      addTearDown(container.dispose);

      const query = (uid: '10086', username: null);
      final sub = container.listen(userInfoProvider(query), (_, _) {});
      addTearDown(sub.close);

      final state = await container
          .read(userInfoProvider(query).notifier)
          .load();
      expect(state.uid, 10086);
      expect(state.basicInfoMap?['财富'], 'N/A');
      expect(state.basicInfoMap?['注册日期'], 'N/A');
      expect(state.reputationMap?['威望'], '0.0');
      expect(state.moderatorForums, {7: '议事厅'});
      expect(state.personalForum, isEmpty);
    });
  });
}
