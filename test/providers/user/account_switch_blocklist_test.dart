import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/user/account_list_provider.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

import '../../test_utils/recording_http_client_adapter.dart';

/// 除服务端外全部使用真实实现（账号库、请求拦截器、名单 Provider），
/// 服务端按请求 Cookie 里的账号返回名单，验证账号变化到名单更新的完整流程。
void main() {
  late UserDataRepository repository;
  late RecordingHttpClientAdapter adapter;
  late ProviderContainer container;
  late Map<String, String> serverLists;

  setUp(() async {
    serverLists = {'1': '1\nwordA\nuserA', '2': '1\nwordB\nuserB'};
    adapter = RecordingHttpClientAdapter((options) {
      final uid = RegExp('$TAG_UID=([^;]*)')
          .firstMatch('${options.headers['Cookie']}')
          ?.group(1);
      final isWrite = '${options.data}'.contains('set_block_word');
      return ResponseBody.fromString(
        jsonEncode({
          'data': {'0': isWrite ? 'ok' : serverLists[uid]},
        }),
        200,
      );
    });
    final database = await newDatabaseFactoryMemory().openDatabase('users.db');
    addTearDown(database.close);
    final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
      ..httpClientAdapter = adapter;
    repository = UserDataRepository(database, dio);
    NgaDioConfigurator(
      repository.getDefaultUser,
      enableLogging: false,
    ).configure(dio);
    container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    await repository.saveLogin('2', 'cid-b', 'B');
    await repository.saveLogin('1', 'cid-a', 'A');
    await container.read(blocklistSettingsProvider.notifier).load();
    expect(container.read(blocklistSettingsProvider).blockUserList, ['userA']);
    adapter.requests.clear();
  });

  AccountListNotifier accounts() =>
      container.read(accountListProvider.notifier);

  BlocklistSettingsState blocklist() =>
      container.read(blocklistSettingsProvider);

  Future<CacheUser> account(String uid) async =>
      (await repository.getAllLoginUser()).firstWhere(
        (user) => user.uid == uid,
      );

  /// 账号变化后的拉取不被等待，留出时间让它完成。
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await pumpEventQueue();
    }
  }

  void expectSingleReadAs(String uid, String cid) {
    final request = adapter.requests.single;
    expect(request.data, contains('__act=get_block_word'));
    expect(request.data, endsWith('&uid=$uid'));
    expect(request.headers['Cookie'], '$TAG_UID=$uid;$TAG_CID=$cid');
  }

  test('切换默认账号后，立即以新账号身份拉取并应用新名单', () async {
    final switching = accounts().setDefault(await account('2'));
    expect(await switching, isTrue);
    expect(blocklist().blockUserList, isEmpty, reason: '不能继续使用旧账号名单');
    await settle();

    expectSingleReadAs('2', 'cid-b');
    expect(blocklist().synced, isTrue);
    expect(blocklist().blockUserList, ['userB']);
    expect(blocklist().blockWordList, ['wordB']);
  });

  test('切换后新增屏蔽用户，以新账号身份提交且不带入旧名单', () async {
    await accounts().setDefault(await account('2'));
    await container.read(blocklistSettingsProvider.notifier).addUser('new');

    final request = adapter.requests.last;
    expect(request.headers['Cookie'], '$TAG_UID=2;$TAG_CID=cid-b');
    final submitted = '${request.data}'.split('&data=').last;
    expect(code_utils.urlDecode(submitted), '1\nwordB\nuserB new');
  });

  test('删除当前账号后，改用剩余账号的名单', () async {
    await accounts().delete(await account('1'));
    await settle();

    expectSingleReadAs('2', 'cid-b');
    expect(blocklist().blockUserList, ['userB']);
  });

  test('登录新账号后，拉取新账号的名单', () async {
    serverLists['3'] = '1\n\nuserC';
    await repository.saveLogin('3', 'cid-c', 'C');
    accounts().notifyAccountChanged();
    await settle();

    expectSingleReadAs('3', 'cid-c');
    expect(blocklist().blockUserList, ['userC']);
    expect(blocklist().blockWordList, isEmpty);
  });

  test('退出所有账号后清空名单，不再请求', () async {
    await accounts().quitAll();
    await settle();

    expect(adapter.requests, isEmpty);
    expect(blocklist().blockUserList, isEmpty);
    expect(blocklist().blockWordList, isEmpty);
  });
}
