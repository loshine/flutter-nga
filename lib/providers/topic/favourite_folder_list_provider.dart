import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/utils/error_utils.dart';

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

  /// 同 [refresh]，但不抛出错误：首次加载失败由 [FavouriteFolderListState.error]
  /// 展示，已有收藏夹时继续使用。
  Future<void> reload() async {
    try {
      await refresh();
    } catch (err) {
      debugPrint('加载收藏夹失败: $err');
    }
  }

  Future<List<FavouriteFolder>> _load() async {
    final session = ref.read(accountSessionVersionProvider);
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
      _ensureSession(session);
      state = FavouriteFolderListState(folders: folders);
      return folders;
    } catch (err) {
      if (_isCurrent(session) && state.folders == null) {
        state = FavouriteFolderListState(error: err);
      }
      rethrow;
    }
  }

  /// 把帖子（或 [pid] 对应的单条回复）收藏到 [target]，为 null 时新建收藏夹；
  /// 传入 [sourceId] 时再从该收藏夹移除，即移动。
  ///
  /// 返回实际收藏到的收藏夹；已新建但没能查到时返回 null。
  Future<FavouriteFolder?> saveTopic(
    int tid, {
    int? pid,
    required FavouriteFolder? target,
    int? sourceId,
  }) async {
    final session = ref.read(accountSessionVersionProvider);
    final repository = ref.read(topicRepositoryProvider);
    final FavouriteFolder? folder;
    if (target == null) {
      folder = await _addToNewFolder(tid, pid);
    } else {
      await repository.addFavouriteTopic(tid, target.id, pid: pid);
      folder = target;
    }
    if (sourceId == null) return folder;

    // 服务端没有移动接口。先加后删，中途失败时帖子只会同时在两个夹里，不会丢失。
    try {
      _ensureSession(session);
      await repository.deleteFavouriteTopic(tid, sourceId, pid: pid);
    } catch (err) {
      throw '已加入目标收藏夹，但未能从原收藏夹移除：${errorMessage(err)}';
    }
    return folder;
  }

  Future<FavouriteFolder?> _addToNewFolder(int tid, int? pid) async {
    final session = ref.read(accountSessionVersionProvider);
    final repository = ref.read(topicRepositoryProvider);
    final before = await refresh();
    await repository.addFavouriteTopic(
      tid,
      FavouriteFolder.createNewId,
      pid: pid,
    );

    // 帖子已收藏成功，后续步骤失败不能报成收藏失败。
    FavouriteFolder? created;
    try {
      _ensureSession(session);
      final after = await repository.getFavouriteFolders();
      created = after.firstWhereOrNull(
        (folder) => before.every((old) => old.id != folder.id),
      );
      // 服务端有时会把新建的收藏夹设为默认，需要改回原来的默认夹。
      final oldDefault = before.firstWhereOrNull((folder) => folder.isDefault);
      if (created != null && created.isDefault && oldDefault != null) {
        _ensureSession(session);
        await repository.setDefaultFavouriteFolder(oldDefault);
      }
    } catch (err) {
      debugPrint('新建收藏夹后同步失败: $err');
    }
    await reload();
    return created;
  }

  Future<void> renameFolder(int folderId, String name) => _manageFolder(
    folderId,
    (repository, folder) => repository.renameFavouriteFolder(folder, name),
  );

  Future<void> setDefaultFolder(int folderId) => _manageFolder(
    folderId,
    (repository, folder) => repository.setDefaultFavouriteFolder(folder),
  );

  Future<void> setFolderPublic(int folderId, {required bool isPublic}) =>
      _manageFolder(
        folderId,
        (repository, folder) =>
            repository.setFavouriteFolderPublic(folder, isPublic: isPublic),
      );

  /// 删除收藏夹，夹内收藏一并删除且无法恢复。
  Future<void> deleteFolder(int folderId) => _manageFolder(
    folderId,
    (repository, folder) => repository.deleteFavouriteFolder(folder.id),
  );

  /// 修改接口会整体覆盖默认和公开状态，写入前先取最新值，避免冲掉网页端的改动。
  Future<void> _manageFolder(
    int folderId,
    Future<void> Function(TopicRepository repository, FavouriteFolder folder)
    write,
  ) async {
    final folder = (await refresh()).firstWhereOrNull((f) => f.id == folderId);
    if (folder == null) throw '收藏夹已不存在';
    await write(ref.read(topicRepositoryProvider), folder);
    await reload();
  }

  bool _isCurrent(int session) =>
      ref.mounted && ref.read(accountSessionVersionProvider) == session;

  void _ensureSession(int session) {
    if (!_isCurrent(session)) throw '账号已切换，请重试';
  }
}

final favouriteFolderListProvider =
    NotifierProvider<FavouriteFolderListNotifier, FavouriteFolderListState>(
      FavouriteFolderListNotifier.new,
    );

/// 收藏或移动成功后的提示；[folder] 为 null 表示已新建但不知道名称。
String favouriteSavedMessage(FavouriteFolder? folder, {required bool moved}) =>
    '已${moved ? '移动' : '收藏'}到${folder == null ? '新收藏夹' : '「${folder.name}」'}';
