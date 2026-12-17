import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/repository/forum_repository.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/forum/forum_tag_list_provider.dart';
import 'package:flutter_nga/providers/search/search_options_provider.dart';

class _FakeTopicRepository implements TopicRepository {
  final Map<int, Completer<List<TopicTag>>> tagCompleters = {};
  bool subForumInitiallySelected = false;

  @override
  Future<TopicListData> getTopicList({
    int? fid,
    int? page,
    bool recommend = false,
    int? type,
    int? authorid,
  }) async {
    final label = '${type == 1 ? '合集' : '版块'}:$fid:${recommend ? '精华' : '最新'}';
    return TopicListData(
      forum: ForumInfo(
        fid: fid,
        subForums: [
          ChildForum(
            100,
            '测试子版',
            42,
            parentId: fid,
            selected: subForumInitiallySelected,
          ),
        ],
      ),
      rows: 1,
      currentRows: 1,
      topicRows: 1,
      rRows: 1,
      topicList: {
        '0': Topic(tid: label.hashCode.abs() + 1, fid: fid, subject: label),
      },
    );
  }

  @override
  Future<List<TopicTag>> getTopicTagList(int fid) {
    final completer = tagCompleters.remove(fid);
    if (completer != null) return completer.future;
    return Future.value([(id: fid, content: '标签-$fid')]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeForumRepository implements ForumRepository {
  final List<({int fid, int? parentId, bool add})> calls = [];

  @override
  Future<String?> addChildForumSubscription(int fid, int? parentId) async {
    calls.add((fid: fid, parentId: parentId, add: true));
    return 'ok';
  }

  @override
  Future<String?> deleteChildForumSubscription(int fid, int? parentId) async {
    calls.add((fid: fid, parentId: parentId, add: false));
    return 'ok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'forumDetailProvider 按 fid、type 与 recommend 隔离，且离页后 autoDispose',
    () async {
      final repo = _FakeTopicRepository();
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      const normalKey = (fid: 7, type: 0, recommend: false);
      const recommendKey = (fid: 7, type: 0, recommend: true);
      const collectionKey = (fid: 7, type: 1, recommend: false);
      final normalSub = container.listen(
        forumDetailProvider(normalKey),
        (_, _) {},
      );
      final recommendSub = container.listen(
        forumDetailProvider(recommendKey),
        (_, _) {},
      );
      final collectionSub = container.listen(
        forumDetailProvider(collectionKey),
        (_, _) {},
      );

      await container.read(forumDetailProvider(normalKey).notifier).refresh();
      await container
          .read(forumDetailProvider(recommendKey).notifier)
          .refresh();
      await container
          .read(forumDetailProvider(collectionKey).notifier)
          .refresh();

      expect(
        container.read(forumDetailProvider(normalKey)).list.single.subject,
        '版块:7:最新',
      );
      expect(
        container.read(forumDetailProvider(recommendKey)).list.single.subject,
        '版块:7:精华',
      );
      expect(
        container.read(forumDetailProvider(collectionKey)).list.single.subject,
        '合集:7:最新',
      );

      normalSub.close();
      recommendSub.close();
      collectionSub.close();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(forumDetailProvider(normalKey)).list, isEmpty);
      expect(container.read(forumDetailProvider(recommendKey)).list, isEmpty);
      expect(container.read(forumDetailProvider(collectionKey)).list, isEmpty);
    },
  );

  test('forumTagListProvider 按 fid 隔离并在释放后安全忽略迟到响应', () async {
    final repo = _FakeTopicRepository();
    final pendingA = Completer<List<TopicTag>>();
    repo.tagCompleters[10] = pendingA;

    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final subA = container.listen(forumTagListProvider(10), (_, _) {});
    final subB = container.listen(forumTagListProvider(20), (_, _) {});

    final futureA = container.read(forumTagListProvider(10).notifier).load();
    await container.read(forumTagListProvider(20).notifier).load();

    expect(container.read(forumTagListProvider(20)).single.content, '标签-20');
    expect(container.read(forumTagListProvider(10)), isEmpty);

    // 释放版块 10 的监听后再完成请求，不抛异常也不影响版块 20
    subA.close();
    await Future<void>.delayed(Duration.zero);
    pendingA.complete([(id: 10, content: '迟到标签-10')]);
    await futureA;

    expect(container.read(forumTagListProvider(20)).single.content, '标签-20');
    subB.close();
  });

  test('子版订阅以 ForumDetailState.info.subForums 为单一数据源，切换与刷新均保持同步', () async {
    final topicRepo = _FakeTopicRepository();
    final forumRepo = _FakeForumRepository();
    final container = ProviderContainer(
      overrides: [
        topicRepositoryProvider.overrideWithValue(topicRepo),
        forumRepositoryProvider.overrideWithValue(forumRepo),
      ],
    );
    addTearDown(container.dispose);

    const key = (fid: 7, type: 0, recommend: false);
    final sub = container.listen(forumDetailProvider(key), (_, _) {});
    addTearDown(sub.close);

    final notifier = container.read(forumDetailProvider(key).notifier);
    await notifier.refresh();
    final initialChild = container
        .read(forumDetailProvider(key))
        .info!
        .subForums!
        .single;
    expect(initialChild.selected, isFalse);

    await notifier.setChildForumSubscribed(initialChild, true);
    expect(
      container.read(forumDetailProvider(key)).info!.subForums!.single.selected,
      isTrue,
    );
    expect(forumRepo.calls, [(fid: 42, parentId: 7, add: true)]);

    // 模拟外部状态变更后刷新版块，子版开关同步以服务端最新状态为准
    topicRepo.subForumInitiallySelected = false;
    await notifier.refresh();
    expect(
      container.read(forumDetailProvider(key)).info!.subForums!.single.selected,
      isFalse,
    );
  });

  test('searchOptionsProvider 按 fid 隔离且离页后 autoDispose 重置', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final subAll = container.listen(searchOptionsProvider(null), (_, _) {});
    final subForum = container.listen(searchOptionsProvider(7), (_, _) {});

    container.read(searchOptionsProvider(7).notifier).checkContent(true);
    container
        .read(searchOptionsProvider(7).notifier)
        .checkFirstRadio(FIRST_RADIO_USER);
    expect(container.read(searchOptionsProvider(7)).content, isTrue);
    expect(
      container.read(searchOptionsProvider(7)).firstRadio,
      FIRST_RADIO_USER,
    );
    expect(container.read(searchOptionsProvider(null)).content, isFalse);

    subAll.close();
    subForum.close();
    await container.pump();

    expect(container.read(searchOptionsProvider(null).exists), isFalse);
    expect(container.read(searchOptionsProvider(7).exists), isFalse);
    expect(container.read(searchOptionsProvider(7)).content, isFalse);
    expect(
      container.read(searchOptionsProvider(7)).topicRadio,
      TOPIC_RADIO_CURRENT_FORUM,
    );
  });

  test(
    'favouriteForumProvider 与 favouriteForumBusyProvider 离页后 autoDispose',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      const ForumIdentity identity = (id: 7, type: 0);
      final favSub = container.listen(
        favouriteForumProvider(identity),
        (_, _) {},
      );
      final busySub = container.listen(
        favouriteForumBusyProvider(identity),
        (_, _) {},
      );

      expect(container.read(favouriteForumProvider(identity)), isFalse);
      expect(container.read(favouriteForumBusyProvider(identity)), isFalse);

      favSub.close();
      busySub.close();
      await container.pump();

      expect(container.read(favouriteForumProvider(identity).exists), isFalse);
      expect(
        container.read(favouriteForumBusyProvider(identity).exists),
        isFalse,
      );
    },
  );
}
