import 'package:dio/dio.dart';
import 'package:sembast/sembast.dart';
import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

const TAG_CID = "ngaPassportCid";
const TAG_UID = "ngaPassportUid";
const TAG_USER_NAME = "ngaPassportUrlencodedUname";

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
  bool _hasCachedDefaultUser = false;
  CacheUser? _cachedDefaultUser;
  Future<CacheUser?>? _pendingDefaultUserLoad;
  int _cacheGeneration = 0;

  void _invalidateDefaultUserCache() {
    _cacheGeneration++;
    _hasCachedDefaultUser = false;
    _cachedDefaultUser = null;
    _pendingDefaultUserLoad = null;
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
    if (_hasCachedDefaultUser) {
      return Future<CacheUser?>.value(_cachedDefaultUser);
    }
    final pending = _pendingDefaultUserLoad;
    if (pending != null) return pending;

    final generation = _cacheGeneration;
    final future = _store
        .findFirst(
          database,
          finder: Finder(filter: Filter.equals('enabled', true)),
        )
        .then((record) {
          final user = record != null ? CacheUser.fromJson(record.value) : null;
          if (_cacheGeneration == generation) {
            _cachedDefaultUser = user;
            _hasCachedDefaultUser = true;
            _pendingDefaultUserLoad = null;
          }
          return user;
        })
        .catchError((Object error, StackTrace stackTrace) {
          if (_cacheGeneration == generation) {
            _pendingDefaultUserLoad = null;
          }
          Error.throwWithStackTrace(error, stackTrace);
        });
    _pendingDefaultUserLoad = future;
    return future;
  }

  @override
  Future<List<CacheUser>> getAllLoginUser() async {
    final list = await _store.find(database);
    return list.map((m) => CacheUser.fromJson(m.value)).toList();
  }

  @override
  Future<int> quitAllLoginUser() async {
    _invalidateDefaultUserCache();
    try {
      return await _store.delete(database);
    } finally {
      _invalidateDefaultUserCache();
    }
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
    final preUser = await getDefaultUser();
    if (preUser != null) {
      if (preUser.uid == cacheUser.uid) {
        return false;
      }
      await saveCacheUser(
        CacheUser(preUser.uid, preUser.cid, preUser.nickname, false),
      );
    }
    await saveCacheUser(
      CacheUser(cacheUser.uid, cacheUser.cid, cacheUser.nickname, true),
    );
    return true;
  }

  Future<CacheUser> saveCacheUser(CacheUser user) async {
    _invalidateDefaultUserCache();
    try {
      final finder = Finder(filter: Filter.equals('uid', user.uid));
      List<RecordSnapshot<int, dynamic>> list = await _store.find(
        database,
        finder: finder,
      );
      // 有以前登陆过的就把以前登陆过的删除
      if (list.isNotEmpty) {
        await _store.delete(database, finder: finder);
      }
      await _store.add(database, user.toJson());
      return user;
    } finally {
      _invalidateDefaultUserCache();
    }
  }

  @override
  Future<bool> deleteCacheUser(CacheUser cacheUser) async {
    _invalidateDefaultUserCache();
    final int count;
    try {
      count = await _store.delete(
        database,
        finder: Finder(filter: Filter.equals('uid', cacheUser.uid)),
      );
    } finally {
      _invalidateDefaultUserCache();
    }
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
          "__lib=ucp&__act=set_block_word&__output=3&data=${code_utils.urlEncode(blockInfo.toData())}";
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
