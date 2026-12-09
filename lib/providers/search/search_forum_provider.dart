import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/forum.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

class SearchForumNotifier extends Notifier<List<Forum>> {
  SearchForumNotifier(this.keyword);

  final String keyword;

  @override
  List<Forum> build() => const [];

  Future<List<Forum>> search() async {
    final results = await ref
        .read(forumRepositoryProvider)
        .getForumByName(keyword);
    if (ref.mounted) state = results;
    return results;
  }
}

final searchForumProvider = NotifierProvider.autoDispose
    .family<SearchForumNotifier, List<Forum>, String>(SearchForumNotifier.new);
