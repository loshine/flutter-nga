import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> ship(int id) => {'id': id, 'title': '舰娘$id'};

  List<List<List<String>>> names(JnArmory armory) => [
    for (final row in armory.fleetRows)
      [
        for (final fleet in row) [for (final ship in fleet) ship.name],
      ],
  ];

  test('缓存地址按服务器和玩家编号计算', () {
    expect(
      JnArmory.cacheUrl(realm: '2', uid: '10086'),
      'https://img4.nga.cn/proxy/cache_jn/6a/4c/'
      '6a4c7d6bcd4bf1ba10125ec5a757a632.js',
    );
  });

  test('解析提督、秘书舰与舰队', () {
    final armory = JnArmory.fromJson({
      'rolename': '提督',
      'explore': 1234,
      'pvp': '56',
      'secretary': {'id': '1'},
      'fleets': {
        '3': [ship(4)],
        '1': [ship(1), ship(2)],
        '2': [ship(3)],
        '4': [],
      },
    })!;
    expect(
      (armory.name, armory.expeditions, armory.exercises),
      ('提督', '1234', '56'),
    );
    // 图片取自 NGA 上实际存在的缓存文件。
    expect(
      armory.secretaryUrl,
      'https://img4.nga.cn/proxy/cache_jn_res/99/66/'
      '9966451be61a30305cef8ac0eafa70b7.png',
    );
    expect(
      armory.fleetRows.first.first.first.iconUrl,
      'https://img4.nga.cn/proxy/cache_jn_res/5b/bf/'
      '5bbfbe116e9723ae737ae89ba9bd394a.png',
    );
    // 编号为偶数的舰队后面换行，空舰队不占位置。
    expect(names(armory), [
      [
        ['舰娘1', '舰娘2'],
        ['舰娘3'],
      ],
      [
        ['舰娘4'],
      ],
    ]);
  });

  test('舰队是数组时从 0 开始编号', () {
    final armory = JnArmory.fromJson({
      'rolename': '提督',
      'fleets': [
        [ship(1)],
        [ship(2)],
        [ship(3)],
      ],
    })!;
    expect(names(armory), [
      [
        ['舰娘1'],
      ],
      [
        ['舰娘2'],
        ['舰娘3'],
      ],
    ]);
  });

  test('缺少字段时不报错，编号无效时没有图片', () {
    final armory = JnArmory.fromJson(const {
      'rolename': '提督',
      'secretary': [],
      'fleets': [
        [
          {'id': '../x', 'title': null},
          '无效',
        ],
      ],
    })!;
    expect((armory.expeditions, armory.exercises), ('0', '0'));
    expect(armory.secretaryUrl, isNull);
    expect(armory.fleetRows.single.single.single.iconUrl, isNull);
  });

  test('没有数据时返回 null', () {
    expect(JnArmory.fromScript("x = [null,'1493389415']"), isNull);
    expect(JnArmory.fromJson(const {}), isNull);
  });
}
