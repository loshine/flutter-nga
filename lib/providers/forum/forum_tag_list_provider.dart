import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class ForumTagListNotifier extends Notifier<List<TopicTag>> {
  ForumTagListNotifier(this.fid);

  final int fid;

  @override
  List<TopicTag> build() => const [];

  Future<List<TopicTag>> load() async {
    final tags = await ref.read(topicRepositoryProvider).getTopicTagList(fid);
    if (ref.mounted) state = tags;
    return tags;
  }
}

final forumTagListProvider = NotifierProvider.autoDispose
    .family<ForumTagListNotifier, List<TopicTag>, int>(
      ForumTagListNotifier.new,
    );
