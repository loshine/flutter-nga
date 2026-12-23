import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

import '../../test_utils/recording_http_client_adapter.dart';

void main() {
  late UserDataRepository repository;
  late RecordingHttpClientAdapter adapter;
  late String response;

  setUp(() async {
    response = '操作成功';
    adapter = RecordingHttpClientAdapter(
      (_) => ResponseBody.fromString(
        jsonEncode({'0': response}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
    final database = await newDatabaseFactoryMemory().openDatabase('users.db');
    addTearDown(database.close);
    repository = UserDataRepository(
      database,
      Dio()..httpClientAdapter = adapter,
    );
  });

  test('屏蔽词以 Emoji 结尾时，不会和后面的屏蔽用户粘在一起', () async {
    await repository.setBlockInfo(BlockInfoData(['用户甲'], ['抽奖', '剧透😀']));

    final body = adapter.requests.single.data as String;
    final submitted = body.split('&data=').last;
    expect(code_utils.urlDecode(submitted), '1\n抽奖 剧透&#128512;\n用户甲');
  });

  test('读取时还原服务端转义过的 Emoji，屏蔽词仍能匹配标题', () async {
    response = '1\n剧透&#128512; 抽奖&amp;#55357;&amp;#56832;\n用户甲';

    final info = await repository.getBlockInfo();

    expect(info.blockWordList, ['剧透😀', '抽奖😀']);
    expect(info.blockUserList, ['用户甲']);
    final matcher = BlockMatcher(
      users: info.blockUserList,
      words: info.blockWordList,
    );
    expect(matcher.matchesText('最新剧透😀慎入'), isTrue);
  });
}
