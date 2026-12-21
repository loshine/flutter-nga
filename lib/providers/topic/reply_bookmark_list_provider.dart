import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import 'package:flutter_nga/data/entity/reply_bookmark.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/reading_progress_provider.dart';

class ReplyBookmarkListState {
  const ReplyBookmarkListState({
    this.page = 1,
    this.enablePullUp = false,
    this.bookmarks = const [],
  });

  final int page;
  final bool enablePullUp;
  final List<ReplyBookmark> bookmarks;

  bool get isEmpty => bookmarks.isEmpty;

  ReplyBookmarkListState copyWith({
    int? page,
    bool? enablePullUp,
    List<ReplyBookmark>? bookmarks,
  }) {
    return ReplyBookmarkListState(
      page: page ?? this.page,
      enablePullUp: enablePullUp ?? this.enablePullUp,
      bookmarks: bookmarks ?? this.bookmarks,
    );
  }

  factory ReplyBookmarkListState.initial() => const ReplyBookmarkListState();
}

typedef _PendingBookmarkDeletion = ({ReplyBookmark bookmark, int index});

class ReplyBookmarkListNotifier extends Notifier<ReplyBookmarkListState> {
  static const _limit = 20;
  final _pending = <int, _PendingBookmarkDeletion>{};
  int _inFlightMutations = 0;
  KeepAliveLink? _mutationKeepAlive;

  bool get hasPendingDeletion => _pending.isNotEmpty;

  @override
  ReplyBookmarkListState build() => ReplyBookmarkListState.initial();

  void _syncKeepAlive() {
    if (_pending.isNotEmpty || _inFlightMutations > 0) {
      if (_mutationKeepAlive == null && ref.mounted) {
        _mutationKeepAlive = ref.keepAlive();
      }
    } else {
      _mutationKeepAlive?.close();
      _mutationKeepAlive = null;
    }
  }

  int get _offset => state.page * _limit;

  Future<ReplyBookmarkListState> refresh() async {
    await commitAllDeletions();
    if (!ref.mounted) return ReplyBookmarkListState.initial();
    final bookmarks = await ref
        .read(readingProgressRepositoryProvider)
        .getReplyBookmarks(_limit, 0);
    if (!ref.mounted) return ReplyBookmarkListState.initial();
    state = ReplyBookmarkListState(
      page: 1,
      enablePullUp: bookmarks.length == _limit,
      bookmarks: bookmarks,
    );
    return state;
  }

  Future<ReplyBookmarkListState> loadMore() async {
    final incoming = await ref
        .read(readingProgressRepositoryProvider)
        .getReplyBookmarks(_limit, _offset);
    if (!ref.mounted) return ReplyBookmarkListState.initial();
    if (incoming.isEmpty) {
      state = state.copyWith(page: state.page + 1, enablePullUp: false);
      return state;
    }
    final seenPids = <int>{
      ..._pending.keys,
      for (final item in state.bookmarks) item.pid,
    };
    final appended = [
      for (final item in incoming)
        if (seenPids.add(item.pid)) item,
    ];
    state = ReplyBookmarkListState(
      page: state.page + 1,
      enablePullUp: incoming.length == _limit,
      bookmarks: [...state.bookmarks, ...appended],
    );
    return state;
  }

  void removeLocally(ReplyBookmark bookmark) {
    final index = state.bookmarks.indexWhere((it) => it.pid == bookmark.pid);
    if (index < 0) return;
    _pending[bookmark.pid] = (bookmark: bookmark, index: index);
    _syncKeepAlive();
    final next = [...state.bookmarks]..removeAt(index);
    state = state.copyWith(bookmarks: next);
    ref
        .read(bookmarkedReplyIdsProvider.notifier)
        .markUnbookmarked(bookmark.pid);
  }

  void undoDeletion(int pid) {
    final pending = _pending.remove(pid);
    _syncKeepAlive();
    if (pending == null) return;
    _restore(pending);
    ref.read(bookmarkedReplyIdsProvider.notifier).markBookmarked(pid);
  }

  Future<void> commitDeletion(int pid) => _deletePending(pid, reloadIds: true);

  Future<bool> _deletePending(int pid, {required bool reloadIds}) async {
    final pending = _pending.remove(pid);
    if (pending == null) return false;
    _inFlightMutations++;
    _syncKeepAlive();
    try {
      await ref
          .read(readingProgressRepositoryProvider)
          .deleteReplyBookmark(pid);
      if (reloadIds && ref.mounted) {
        ref.read(bookmarkedReplyIdsProvider.notifier).reload();
      }
      return true;
    } catch (_) {
      if (ref.mounted) {
        _restore(pending);
        ref.read(bookmarkedReplyIdsProvider.notifier).markBookmarked(pid);
      }
      rethrow;
    } finally {
      _inFlightMutations--;
      _syncKeepAlive();
    }
  }

  Future<Object?> commitAllDeletions() async {
    if (_pending.isEmpty) return null;
    Object? firstError;
    var deletedAny = false;
    _inFlightMutations++;
    _syncKeepAlive();
    try {
      for (final pid in [..._pending.keys]) {
        try {
          if (await _deletePending(pid, reloadIds: false)) {
            deletedAny = true;
          }
        } catch (err) {
          firstError ??= err;
        }
      }
      if (deletedAny && ref.mounted) {
        ref.read(bookmarkedReplyIdsProvider.notifier).reload();
      }
      return firstError;
    } finally {
      _inFlightMutations--;
      _syncKeepAlive();
    }
  }

  void _restore(_PendingBookmarkDeletion pending) {
    if (state.bookmarks.any((it) => it.pid == pending.bookmark.pid)) return;
    final next = [...state.bookmarks];
    final index = pending.index.clamp(0, next.length);
    next.insert(index, pending.bookmark);
    state = state.copyWith(bookmarks: next);
  }

  Future<int> clean() async {
    _pending.clear();
    _inFlightMutations++;
    _syncKeepAlive();
    try {
      final count = await ref
          .read(readingProgressRepositoryProvider)
          .deleteAllReplyBookmarks();
      if (ref.mounted) {
        state = ReplyBookmarkListState.initial();
        ref.read(bookmarkedReplyIdsProvider.notifier).reload();
      }
      return count;
    } finally {
      _inFlightMutations--;
      _syncKeepAlive();
    }
  }
}

final replyBookmarkListProvider =
    NotifierProvider.autoDispose<
      ReplyBookmarkListNotifier,
      ReplyBookmarkListState
    >(ReplyBookmarkListNotifier.new);
