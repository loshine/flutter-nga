import 'package:dio/dio.dart';
import 'package:sembast/sembast.dart';
import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

const TAG_CID = "ngaPassportCid";
const TAG_UID = "ngaPassportUid";
const TAG_USER_NAME = "ngaPassportUrlencodedUname";

extension CacheUserCookie on CacheUser {
  /// 以该账号登录的 `Cookie` 请求头。
  String get loginCookie => '$TAG_UID=$uid;$TAG_CID=$cid';
}

abstract class UserRepository {
  Future<CacheUser> saveLoginCookies(String cookies);

  Future<CacheUser> saveLogin(String uid, String token, String username);

  Future<CacheUser?> getDefaultUser();

  Future<List<CacheUser>> getAllLoginUser();

  Future<int> quitAllLoginUser();

  Future<UserInfo> getUserInfoByName(String? username);

  Future<UserInfo> getUserInfoByUid(String? uid);

  Future<bool> setDefault(CacheUser cacheUser);

  Future<bool> deleteCacheUser(CacheUser cacheUser);

  Future<BlockInfoData> getBlockInfo();

  Future<String> setBlockInfo(BlockInfoData blockInfo);
}

class UserDataRepository implements UserRepository {
  UserDataRepository(this.database, this._dio);

  final Database database;
  final Dio _dio;

  StoreRef<int, dynamic> get _store {
    _lateInitStore ??= intMapStoreFactory.store('users');
    return _lateInitStore!;
  }

  StoreRef<int, dynamic>? _lateInitStore;
  Future<CacheUser?>? _defaultUserFuture;

  void _invalidateDefaultUserCache() {
    _defaultUserFuture = null;
  }

  Future<T> _runUserMutation<T>(Future<T> Function() action) async {
    _invalidateDefaultUserCache();
    try {
      return await action();
    } finally {
      _invalidateDefaultUserCache();
    }
  }

  @override
  Future<CacheUser> saveLoginCookies(String cookies) async {
    String? uid;
    String? cid;
    String? username;
    for (final entry in cookies.split(';')) {
      final value = entry.trim();
      final eq = value.indexOf('=');
      if (eq <= 0) continue;
      final key = value.substring(0, eq).trim();
      final raw = value.substring(eq + 1).trim();
      if (key == TAG_UID) {
        uid = raw;
      } else if (key == TAG_CID) {
        cid = raw;
      } else if (key == TAG_USER_NAME) {
        username = code_utils.urlDecode(raw);
      }
    }
    final missing = <String>[
      if (uid == null || uid.isEmpty) TAG_UID,
      if (cid == null || cid.isEmpty) TAG_CID,
      if (username == null || username.isEmpty) TAG_USER_NAME,
    ];
    if (missing.isEmpty) {
      return saveLogin(uid!, cid!, username!);
    }
    throw FormatException('Cookies 缺少必要字段：${missing.join('、')}');
  }

  @override
  Future<CacheUser> saveLogin(String uid, String token, String username) async {
    final user = CacheUser(uid, token, username, true);
    return saveCacheUser(user);
  }

  @override
  Future<CacheUser?> getDefaultUser() {
    final cached = _defaultUserFuture;
    if (cached != null) return cached;

    late final Future<CacheUser?> future;
    future = _store
        .findFirst(
          database,
          finder: Finder(filter: Filter.equals('enabled', true)),
        )
        .then(
          (record) => record != null ? CacheUser.fromJson(record.value) : null,
        )
        .catchError((Object error, StackTrace stackTrace) {
          if (identical(_defaultUserFuture, future)) {
            _defaultUserFuture = null;
          }
          Error.throwWithStackTrace(error, stackTrace);
        });
    _defaultUserFuture = future;
    return future;
  }

  @override
  Future<List<CacheUser>> getAllLoginUser() async {
    final list = await _store.find(database);
    return list.map((m) => CacheUser.fromJson(m.value)).toList();
  }

  @override
  Future<int> quitAllLoginUser() {
    return _runUserMutation(() => _store.delete(database));
  }

  @override
  Future<UserInfo> getUserInfoByName(String? username) async {
    try {
      final encodedUsername = code_utils.urlEncode(username!);
      Response<Map<String, dynamic>> response = await _dio.get(
        "nuke.php?__lib=ucp&__act=get&__output=8&username=$encodedUsername",
      );
      // {"0": { userinfo }};
      final userInfoMap = asJsonMap(
        response.data?["0"],
        'UserDataRepository.getUserInfoByName',
      );
      return UserInfo.fromJson(userInfoMap);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<UserInfo> getUserInfoByUid(String? uid) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "nuke.php?__lib=ucp&__act=get&__output=8&uid=$uid",
      );
      // {"0": { userinfo }};
      final userInfoMap = asJsonMap(
        response.data?["0"],
        'UserDataRepository.getUserInfoByUid',
      );
      return UserInfo.fromJson(userInfoMap);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<bool> setDefault(CacheUser cacheUser) async {
    final previous = await getDefaultUser();
    // 选中的就是当前账号时也要保存，以清除旧版本留下的多余默认标记。
    await saveCacheUser(
      CacheUser(cacheUser.uid, cacheUser.cid, cacheUser.nickname, true),
    );
    return previous?.uid != cacheUser.uid;
  }

  /// 新增账号或更新同 uid 的已有记录；保存默认账号时取消其他账号的默认标记，
  /// 保证默认账号唯一。
  Future<CacheUser> saveCacheUser(CacheUser user) {
    return _runUserMutation(
      () => database.transaction((transaction) async {
        if (user.enabled) {
          await _store.update(transaction, {'enabled': false});
        }
        final key = await _store.findKey(
          transaction,
          finder: Finder(filter: Filter.equals('uid', user.uid)),
        );
        if (key == null) {
          await _store.add(transaction, user.toJson());
        } else {
          await _store.record(key).put(transaction, user.toJson());
        }
        return user;
      }),
    );
  }

  @override
  Future<bool> deleteCacheUser(CacheUser cacheUser) async {
    final count = await _runUserMutation(
      () => _store.delete(
        database,
        finder: Finder(filter: Filter.equals('uid', cacheUser.uid)),
      ),
    );
    final defaultUser = await getDefaultUser();
    final totalCount = await _store.count(database);
    if (defaultUser == null && totalCount > 0) {
      final record = await _store.findFirst(database);
      if (record != null) {
        final firstUser = CacheUser.fromJson(record.value);
        await saveCacheUser(
          CacheUser(firstUser.uid, firstUser.cid, firstUser.nickname, true),
        );
      }
    }
    return count > 0;
  }

  @override
  Future<BlockInfoData> getBlockInfo() async {
    try {
      final cacheUser = await getDefaultUser();
      final postData =
          "__lib=ucp&__act=get_block_word"
          "&__output=8"
          "&uid=${cacheUser?.uid}";
      final options = Options()
        ..contentType = Headers.formUrlEncodedContentType;
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php",
        data: postData,
        options: options,
      );
      return BlockInfoData.fromJson(response.data!);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<String> setBlockInfo(BlockInfoData blockInfo) async {
    try {
      final postData =
          "__lib=ucp&__act=set_block_word&__output=3&data=${code_utils.gbkFormEncode(blockInfo.toData())}";
      final options = Options()
        ..contentType = Headers.formUrlEncodedContentType;
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php",
        data: postData,
        options: options,
      );
      final data = response.data;
      final raw = data?["0"];
      if (data == null ||
          !data.containsKey("0") ||
          raw == null ||
          raw == false ||
          raw is Map ||
          raw is List ||
          raw.toString().trim().isEmpty) {
        throw FormatException('更新屏蔽名单响应格式异常: ${raw.runtimeType}');
      }
      return raw.toString();
    } catch (err) {
      rethrow;
    }
  }
}
