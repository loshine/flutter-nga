import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/topic_reply_provider.dart';

class _FakeTopicRepository implements TopicRepository {
  final requests = <String>[];

  TopicDetailData _record(String request) {
    requests.add(request);
    return TopicDetailData.fromJson({'__R': {}, '__U': {}, '__T': {}});
  }

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) async =>
      _record('pid=$pid');

  @override
  Future<TopicDetailData> getTopicMainPost(int tid) async =>
      _record('tid=$tid');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('按 pid 加载回复，按 tid 加载主楼', () async {
    final repository = _FakeTopicRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    for (final provider in [topicReplyProvider(1), topicMainPostProvider(1)]) {
      container.listen(provider, (_, _) {});
      await container.read(provider.notifier).load();
      expect(container.read(provider).hasLoaded, isTrue);
      expect(container.read(provider).error, isNull);
    }
    expect(repository.requests, ['pid=1', 'tid=1']);
  });
}
