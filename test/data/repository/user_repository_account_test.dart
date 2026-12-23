import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/repository/user_repository.dart';

void main() {
  late Database database;
  late UserDataRepository repository;

  setUp(() async {
    database = await newDatabaseFactoryMemory().openDatabase('users.db');
    addTearDown(database.close);
    repository = UserDataRepository(database, Dio());
  });

  Future<List<String>> enabledNames() async => [
    for (final user in await repository.getAllLoginUser())
      if (user.enabled) user.nickname,
  ];

  test('登录新账号后，新账号成为唯一的默认账号', () async {
    await repository.saveLogin('1', 'cid-a', 'A');
    await repository.saveLogin('2', 'cid-b', 'B');

    expect((await repository.getDefaultUser())?.nickname, 'B');
    expect(await enabledNames(), ['B']);
  });

  test('三个账号之间切换，一次就切到所选账号', () async {
    await repository.saveLogin('1', 'cid-a', 'A');
    await repository.saveLogin('2', 'cid-b', 'B');
    final c = await repository.saveLogin('3', 'cid-c', 'C');
    final a = (await repository.getAllLoginUser()).firstWhere(
      (user) => user.uid == '1',
    );

    expect(await repository.setDefault(a), isTrue);
    expect((await repository.getDefaultUser())?.nickname, 'A');
    expect(await enabledNames(), ['A']);

    expect(await repository.setDefault(c), isTrue);
    expect((await repository.getDefaultUser())?.nickname, 'C');
    expect(await enabledNames(), ['C']);
  });

  test('重新登录已有账号会更新凭据并设为默认，不产生重复账号', () async {
    await repository.saveLogin('1', 'cid-a', 'A');
    await repository.saveLogin('2', 'cid-b', 'B');
    await repository.saveLogin('1', 'cid-a2', 'A');

    final current = await repository.getDefaultUser();
    expect((current?.uid, current?.cid), ('1', 'cid-a2'));
    final users = await repository.getAllLoginUser();
    expect(users.map((user) => user.nickname), ['A', 'B']);
    expect(await enabledNames(), ['A']);
  });

  group('旧版本留下多个默认标记', () {
    setUp(() async {
      final store = intMapStoreFactory.store('users');
      for (final (uid, name) in [('1', 'A'), ('2', 'B'), ('3', 'C')]) {
        await store.add(database, {
          'uid': uid,
          'cid': 'cid-$uid',
          'nickname': name,
          'enabled': true,
        });
      }
    });

    test('选择任意账号后只保留该账号的标记', () async {
      final users = await repository.getAllLoginUser();

      await repository.setDefault(users[2]);
      expect((await repository.getDefaultUser())?.nickname, 'C');
      expect(await enabledNames(), ['C']);
    });

    test('选择当前正在使用的账号，也会清除其他账号的标记', () async {
      final current = (await repository.getDefaultUser())!;

      await repository.setDefault(current);
      expect((await repository.getDefaultUser())?.nickname, current.nickname);
      expect(await enabledNames(), [current.nickname]);
    });
  });
}
