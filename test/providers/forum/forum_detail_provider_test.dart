import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';

class _FakeTopicRepository extends Fake implements TopicRepository {
  _FakeTopicRepository(this._pages);

  final Map<int, TopicListData> _pages;

  @override
  Future<TopicListData> getTopicList({
    int? fid,
    int? authorid,
    int? page,
    bool recommend = false,
    int? type = 0,
  }) async {
    return _pages[page ?? 1]!;
  }
}

void main() {
  test('翻页加载更多时若后续页缺少 topped_topic 仍保留首页版头 ID', () async {
    final repo = _FakeTopicRepository({
      1: const TopicListData(
        forum: ForumInfo(fid: 7, topForumId: 23905315, subForums: []),
        rows: 70,
        topicList: {'0': Topic(tid: 1, fid: 7, subject: '第一页主题')},
        currentRows: 35,
        topicRows: 35,
        rRows: 20,
      ),
      2: const TopicListData(
        forum: ForumInfo(fid: 7, topForumId: null, subForums: []),
        rows: 70,
        topicList: {'0': Topic(tid: 2, fid: 7, subject: '第二页主题')},
        currentRows: 35,
        topicRows: 35,
        rRows: 20,
      ),
    });

    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    const key = (fid: 7, type: 0, recommend: false);
    final notifier = container.read(forumDetailProvider(key).notifier);

    await notifier.refresh();
    expect(container.read(forumDetailProvider(key)).info?.topForumId, 23905315);

    await notifier.loadMore();
    expect(container.read(forumDetailProvider(key)).info?.topForumId, 23905315);
    expect(container.read(forumDetailProvider(key)).list.length, 2);
  });
}
