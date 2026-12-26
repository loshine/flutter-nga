import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/utils/error_utils.dart';

/// 收藏或移动的目标。
sealed class FavouriteTarget {
  const FavouriteTarget();
}

class ExistingFolderTarget extends FavouriteTarget {
  const ExistingFolderTarget(this.folder);

  final FavouriteFolder folder;
}

class NewFolderTarget extends FavouriteTarget {
  const NewFolderTarget({this.name});

  /// 为 null 时由服务端自动命名。
  final String? name;
}

/// 收藏结果。`folder` 是实际收藏到的收藏夹，已新建但没能查到时为 null；
/// `renameFailed` 表示已收藏到新建的收藏夹，但没能改成指定的名称。
typedef FavouriteSaveResult = ({FavouriteFolder? folder, bool renameFailed});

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

  /// 把帖子（或 [pid] 对应的单条回复）收藏到 [target]；
  /// 传入 [sourceId] 时再从该收藏夹移除，即移动。
  Future<FavouriteSaveResult> saveTopic(
    int tid, {
    int? pid,
    required FavouriteTarget target,
    int? sourceId,
  }) async {
    final session = ref.read(accountSessionVersionProvider);
    final repository = ref.read(topicRepositoryProvider);
    final FavouriteSaveResult result;
    switch (target) {
      case NewFolderTarget(:final name):
        result = await _addToNewFolder(tid, pid, name);
      case ExistingFolderTarget(:final folder):
        await repository.addFavouriteTopic(tid, folder.id, pid: pid);
        result = (folder: folder, renameFailed: false);
    }
    if (sourceId == null) return result;

    // 服务端没有移动接口。先加后删，中途失败时帖子只会同时在两个夹里，不会丢失。
    try {
      _ensureSession(session);
      await repository.deleteFavouriteTopic(tid, sourceId, pid: pid);
    } catch (err) {
      throw '已加入目标收藏夹，但未能从原收藏夹移除：${errorMessage(err)}';
    }
    return result;
  }

  Future<FavouriteSaveResult> _addToNewFolder(
    int tid,
    int? pid,
    String? name,
  ) async {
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
    var renameFailed = name != null;
    try {
      _ensureSession(session);
      final after = await repository.getFavouriteFolders();
      created = after.firstWhereOrNull(
        (folder) => before.every((old) => old.id != folder.id),
      );
      if (created != null) {
        created = await _restoreDefault(created, before, session);
        if (name != null) {
          _ensureSession(session);
          await repository.renameFavouriteFolder(created, name);
          created = created.copyWith(name: name);
          renameFailed = false;
        }
      }
    } catch (err) {
      debugPrint('新建收藏夹后同步失败: $err');
    }
    await reload();
    return (folder: created, renameFailed: renameFailed);
  }

  /// 服务端有时会把新建的收藏夹设为默认，需要改回原来的默认夹。
  ///
  /// 返回 [created] 的最新状态：改名会整体覆盖默认状态，用旧值会再次把它设为默认。
  /// 失败时原样返回，不影响后续改名。
  Future<FavouriteFolder> _restoreDefault(
    FavouriteFolder created,
    List<FavouriteFolder> before,
    int session,
  ) async {
    final oldDefault = before.firstWhereOrNull((folder) => folder.isDefault);
    if (!created.isDefault || oldDefault == null) return created;
    _ensureSession(session);
    try {
      await ref
          .read(topicRepositoryProvider)
          .setDefaultFavouriteFolder(oldDefault);
      return created.copyWith(isDefault: false);
    } catch (err) {
      debugPrint('恢复默认收藏夹失败: $err');
      return created;
    }
  }

  Future<void> renameFolder(int folderId, String name) => _manageFolder(
    folderId,
    (folder) =>
        ref.read(topicRepositoryProvider).renameFavouriteFolder(folder, name),
  );

  Future<void> setDefaultFolder(int folderId) => _manageFolder(
    folderId,
    (folder) =>
        ref.read(topicRepositoryProvider).setDefaultFavouriteFolder(folder),
  );

  Future<void> setFolderPublic(int folderId, {required bool isPublic}) =>
      _manageFolder(
        folderId,
        (folder) => ref
            .read(topicRepositoryProvider)
            .setFavouriteFolderPublic(folder, isPublic: isPublic),
      );

  /// 删除收藏夹，夹内收藏一并删除且无法恢复。
  Future<void> deleteFolder(int folderId) => _manageFolder(
    folderId,
    (folder) =>
        ref.read(topicRepositoryProvider).deleteFavouriteFolder(folder.id),
  );

  /// 修改接口会整体覆盖默认和公开状态，写入前先取最新值，避免冲掉网页端的改动。
  Future<void> _manageFolder(
    int folderId,
    Future<void> Function(FavouriteFolder folder) write,
  ) async {
    final folder = (await refresh()).firstWhereOrNull((f) => f.id == folderId);
    if (folder == null) throw '收藏夹已不存在';
    await write(folder);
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

/// 收藏或移动成功后的提示。
String favouriteSavedMessage(
  FavouriteSaveResult result, {
  required bool moved,
}) {
  final (:folder, :renameFailed) = result;
  final action = moved ? '移动' : '收藏';
  // 命名失败时不显示服务端的自动名称，避免看起来像是收藏错了地方。
  if (renameFailed) return '已$action到新收藏夹，但命名失败';
  return '已$action到${folder == null ? '新收藏夹' : '「${folder.name}」'}';
}
