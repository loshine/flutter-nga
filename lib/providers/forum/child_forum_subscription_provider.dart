import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/utils/app_toast.dart';

/// Family key for child-forum subscription state.
///
/// Equality is by [tid] only so list items stay isolated, while
/// [initialSelected] is used solely when the notifier is first created.
class ChildForumSubscriptionKey {
  const ChildForumSubscriptionKey(this.tid, {this.initialSelected = false});

  final int tid;
  final bool initialSelected;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChildForumSubscriptionKey && other.tid == tid;

  @override
  int get hashCode => tid.hashCode;
}

class ChildForumSubscriptionNotifier extends Notifier<bool> {
  ChildForumSubscriptionNotifier(this.key);

  final ChildForumSubscriptionKey key;

  @override
  bool build() => key.initialSelected;

  void setSubscribed(bool subscribed) {
    state = subscribed;
  }

  void addSubscription(int? parentId) {
    ref
        .read(forumRepositoryProvider)
        .addChildForumSubscription(key.tid, parentId)
        .then((_) {
          AppToast.success("已在父版显示主题");
          if (ref.mounted) state = true;
        })
        .catchError((e) {
          AppToast.error(e);
        });
  }

  void deleteSubscription(int? parentId) {
    ref
        .read(forumRepositoryProvider)
        .deleteChildForumSubscription(key.tid, parentId)
        .then((_) {
          AppToast.success("已在父版隐藏主题");
          if (ref.mounted) state = false;
        })
        .catchError((e) {
          AppToast.error(e);
        });
  }
}

final childForumSubscriptionProvider = NotifierProvider.autoDispose
    .family<ChildForumSubscriptionNotifier, bool, ChildForumSubscriptionKey>(
      ChildForumSubscriptionNotifier.new,
    );
