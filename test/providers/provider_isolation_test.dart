import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/forum/child_forum_subscription_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/forum/forum_tag_list_provider.dart';

class _FakeTopicRepository implements TopicRepository {
  final Map<int, Completer<List<TopicTag>>> tagCompleters = {};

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
      forum: const ForumInfo(),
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

void main() {
  test('forumDetailProvider 按 fid 与 type 隔离普通版块与合集，且离页后 autoDispose', () async {
    final repo = _FakeTopicRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    const normalKey = (fid: 7, type: 0);
    const collectionKey = (fid: 7, type: 1);
    final normalSub = container.listen(
      forumDetailProvider(normalKey),
      (_, _) {},
    );
    final collectionSub = container.listen(
      forumDetailProvider(collectionKey),
      (_, _) {},
    );

    await container
        .read(forumDetailProvider(normalKey).notifier)
        .refresh(false);
    await container
        .read(forumDetailProvider(collectionKey).notifier)
        .refresh(false);

    expect(
      container.read(forumDetailProvider(normalKey)).list.single.subject,
      '版块:7:最新',
    );
    expect(
      container.read(forumDetailProvider(collectionKey)).list.single.subject,
      '合集:7:最新',
    );

    normalSub.close();
    collectionSub.close();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(forumDetailProvider(normalKey)).list, isEmpty);
    expect(container.read(forumDetailProvider(collectionKey)).list, isEmpty);
  });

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

  test('childForumSubscriptionProvider 离页释放后以最新 initialSelected 重建', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    const firstKey = ChildForumSubscriptionKey(42, initialSelected: true);
    final sub1 = container.listen(
      childForumSubscriptionProvider(firstKey),
      (_, _) {},
    );
    expect(container.read(childForumSubscriptionProvider(firstKey)), isTrue);

    sub1.close();
    await Future<void>.delayed(Duration.zero);

    const refreshedKey = ChildForumSubscriptionKey(42, initialSelected: false);
    final sub2 = container.listen(
      childForumSubscriptionProvider(refreshedKey),
      (_, _) {},
    );
    addTearDown(sub2.close);
    expect(
      container.read(childForumSubscriptionProvider(refreshedKey)),
      isFalse,
    );
  });
}
