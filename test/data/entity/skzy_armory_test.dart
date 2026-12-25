import 'package:dio/dio.dart';
import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test_utils/recording_http_client_adapter.dart';

void main() {
  Map<String, dynamic> hero(int id, int level) => {
    'hero_id': id,
    'level': level,
    'hero_avatar': 'https://a.com/$id.png',
  };

  test('解析玩家，修正者按等级、编号从大到小取前 8 个', () {
    final armory = SkzyArmory.fromData({
      '0': {
        'skzy_uid': 10086,
        'nick_name': '昵称',
        'current_level': 100,
        'game_day_count': 1120,
        'total_achievement': 472,
        'current_achievement': 436,
        'user_avatar': 'https://a.com/user.png',
        'current_hero_info_list': {
          '0': hero(1, 50),
          '1': hero(2, 80),
          '2': hero(3, 80),
          for (var i = 10; i < 17; i++) '$i': hero(i, 1),
        },
      },
    })!;
    expect((armory.name, armory.uid, armory.level), ('昵称', '10086', '100'));
    expect((armory.days, armory.achievements), ('1120', '436'));
    expect(armory.avatarUrl, 'https://a.com/user.png');
    expect(armory.heroCount, 10);
    expect(armory.heroAvatars, [
      for (final id in [3, 2, 1, 16, 15, 14, 13, 12]) 'https://a.com/$id.png',
    ]);
  });

  test('缺少字段、图片地址无效时不报错', () {
    final armory = SkzyArmory.fromData(const [
      {
        'nick_name': '昵称',
        'user_avatar': 'javascript:1',
        'current_hero_info_list': [
          {'hero_avatar': null},
          '无效',
        ],
      },
    ])!;
    expect((armory.level, armory.days, armory.achievements), ('', '0', '0'));
    expect(armory.avatarUrl, isNull);
    expect(armory.heroAvatars, [null]);
  });

  test('没有绑定账号时返回 null', () {
    expect(SkzyArmory.fromData(const {'0': <String, dynamic>{}}), isNull);
    expect(SkzyArmory.fromData(const {'0': []}), isNull);
    expect(SkzyArmory.fromData(null), isNull);
  });

  test('参数用 POST 提交', () async {
    final adapter = RecordingHttpClientAdapter();
    final repository = ResourceDataRepository(
      Dio(BaseOptions(baseUrl: 'https://a.com/'))..httpClientAdapter = adapter,
    );
    await repository.getSkzyArmory(userId: 7, key: '4ffd0634');
    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.contentType, Headers.formUrlEncodedContentType);
    expect(request.data, {'uid': 7, 'key': '4ffd0634', 'game_id': 128});
    expect(request.uri.queryParameters, {
      '__lib': 'auth_ys4fun',
      '__act': 'get_game_info',
      '__output': '8',
    });
  });
}
