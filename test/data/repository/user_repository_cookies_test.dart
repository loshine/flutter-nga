import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';

void main() {
  late Database db;
  late UserDataRepository repo;

  setUp(() async {
    db = await databaseFactoryMemory.openDatabase(
      'user_repo_cookies_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    repo = UserDataRepository(db, Dio());
  });

  tearDown(() async {
    await db.close();
  });

  test('saveLoginCookies 解析完整凭据并保存默认用户', () async {
    final user = await repo.saveLoginCookies(
      'ngaPassportUid=12345; ngaPassportCid=secret_token_abc; ngaPassportUrlencodedUname=%B2%E2%CA%D4',
    );
    expect(user.uid, '12345');
    expect(user.cid, 'secret_token_abc');
    expect(user.nickname, '测试');
    expect(user.enabled, isTrue);
  });

  test('saveLoginCookies 缺少字段时仅提示缺失字段名且不泄露原始凭据', () async {
    const secretCid = 'super_secret_cid_value_99999';
    await expectLater(
      repo.saveLoginCookies('ngaPassportUid=12345; ngaPassportCid=$secretCid'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('ngaPassportUrlencodedUname'),
            isNot(contains(secretCid)),
            isNot(contains('12345')),
          ),
        ),
      ),
    );
  });

  test('getDefaultUser 命中内存缓存并在账号变更后自动失效', () async {
    expect(await repo.getDefaultUser(), isNull);

    // 未登录状态下也会缓存 null 结果；通过 saveLogin 写入后应失效并返回新用户。
    final first = await repo.saveLogin('1001', 'cid_1', '用户一');
    expect((await repo.getDefaultUser())?.uid, '1001');

    // 直接修改底层 store 不经过仓库写方法时，仍命中内存缓存（证明未重复查库）。
    final store = intMapStoreFactory.store('users');
    await store.delete(db);
    expect((await repo.getDefaultUser())?.uid, '1001');

    // 恢复两条账号记录并测试 setDefault / deleteCacheUser / quitAllLoginUser 失效。
    final restoredFirst = await repo.saveLogin('1001', 'cid_1', '用户一');
    final second = await repo.saveCacheUser(
      CacheUser('1002', 'cid_2', '用户二', false),
    );
    expect((await repo.getDefaultUser())?.uid, first.uid);

    await repo.setDefault(second);
    expect((await repo.getDefaultUser())?.uid, '1002');

    await repo.deleteCacheUser(second);
    expect((await repo.getDefaultUser())?.uid, restoredFirst.uid);

    await repo.quitAllLoginUser();
    expect(await repo.getDefaultUser(), isNull);
  });
}
