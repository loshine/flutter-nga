import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';

class FavouriteFolderListState {
  const FavouriteFolderListState({this.folders, this.error});

  /// 默认收藏夹排在最前，其余保持服务端顺序（最新建的在前）。
  /// 尚未成功加载过时为 null，已加载但没有收藏夹时为空列表。
  final List<FavouriteFolder>? folders;

  /// [folders] 为 null 时最近一次加载的错误。
  final Object? error;
}

/// 当前账号的帖子收藏夹列表，切换账号后自动清空。
class FavouriteFolderListNotifier extends Notifier<FavouriteFolderListState> {
  Future<List<FavouriteFolder>>? _inFlight;

  @override
  FavouriteFolderListState build() {
    ref.watch(accountSessionVersionProvider);
    _inFlight = null;
    return const FavouriteFolderListState();
  }

  /// 从服务端重新加载，返回顺序同 [FavouriteFolderListState.folders]；
  /// 已有请求进行中时共用同一个请求。
  ///
  /// 失败时保留已加载的收藏夹并抛出错误。
  Future<List<FavouriteFolder>> refresh() {
    final pending = _inFlight;
    if (pending != null) return pending;
    late final Future<List<FavouriteFolder>> request;
    request = _load().whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    });
    return _inFlight = request;
  }

  Future<List<FavouriteFolder>> _load() async {
    final session = ref.read(accountSessionVersionProvider);
    bool isCurrent() =>
        ref.mounted && ref.read(accountSessionVersionProvider) == session;

    if (state.error != null) state = const FavouriteFolderListState();
    try {
      final fetched = await ref
          .read(topicRepositoryProvider)
          .getFavouriteFolders();
      final folders = [
        ...fetched.where((folder) => folder.isDefault),
        ...fetched.where((folder) => !folder.isDefault),
      ];
      // 旧账号的收藏夹不能返回给调用方，否则会用新账号的登录状态写入。
      if (!isCurrent()) throw '账号已切换，请重试';
      state = FavouriteFolderListState(folders: folders);
      return folders;
    } catch (err) {
      if (isCurrent() && state.folders == null) {
        state = FavouriteFolderListState(error: err);
      }
      rethrow;
    }
  }
}

final favouriteFolderListProvider =
    NotifierProvider<FavouriteFolderListNotifier, FavouriteFolderListState>(
      FavouriteFolderListNotifier.new,
    );
