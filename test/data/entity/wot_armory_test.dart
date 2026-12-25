import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_test/flutter_test.dart';

const _player = {
  'username': 'Fogost',
  'clanname': '军团',
  'levelname': '中校',
  'totalrating': '159',
  'htrating': '164',
};

const _tank = {
  'vid': 5137,
  'vname': '虎王',
  'vlevel': 8,
  'vtype': 'heavyTank',
  'country': 'germany',
  'seasonbattles': 9,
  'battles': 63,
  'wins': 31,
  'effrate': '117',
  'damageDeal': 75973,
  'damageAssist': 17151,
  'potential_damage_received': 126000,
  'mastermark': 3,
};

void main() {
  test('缓存地址与网页版一致', () {
    // 取自 NGA 上实际存在的缓存文件。
    expect(WotArmory.cacheUrl(realm: 'n', name: '被骗点卡的孩子'), _northUrl);
    expect(WotArmory.cacheUrl(realm: 's', name: 'Fogost'), _southUrl);
  });

  test('链接到官网的昵称搜索', () {
    expect(
      WotArmory.profileUrl('坦 克'),
      'https://wotgame.cn/zh-cn/community/accounts/#wot&at_search='
      '%E5%9D%A6%20%E5%85%8B',
    );
  });

  test('解析玩家与坦克', () {
    final armory = WotArmory.fromJson(const {
      'player': _player,
      'ratinglist': [_tank],
    })!;
    expect((armory.name, armory.clan, armory.rank), ('Fogost', '军团', '中校'));
    expect(armory.ratings, hasLength(6));
    expect(armory.ratings.first, (
      label: '综合效率',
      description: '',
      value: '159',
    ));
    expect(armory.ratings[1], (label: 'HT', description: '重型坦克', value: '164'));
    expect(armory.backgroundUrl, endsWith('/ngabbs/wot/c2.jpg'));

    final tank = armory.tanks.single;
    expect((tank.rating, tank.seasonBattles), ('117', '9'));
    expect(tank.iconUrl, endsWith('/ngabbs/wot/germany-PzVIB_Tiger_II.png'));
    expect(tank.masterUrl, endsWith('/ngabbs/wot/master3.png'));
    // 与网页版的提示文字一致，整数不带小数点。
    expect(
      tank.summary,
      '虎王 heavyTank 8级 当前版本场次9 效率117 胜率49.2 场均1205.9 '
      '场均助攻272.2 场均吸收2000',
    );
  });

  test('没有战斗、徽章和图标的坦克', () {
    final tank = WotTank.fromJson(const {'vid': 52321, 'mastermark': 0});
    expect((tank.iconUrl, tank.masterUrl), (null, null));
    expect(tank.summary, contains('胜率0 场均0 '));
  });

  test('没有坦克时没有背景，国名也支持中文', () {
    expect(
      WotArmory.fromJson(const {'player': _player})!.backgroundUrl,
      isNull,
    );
    expect(
      WotArmory.fromJson(const {
        'player': _player,
        'ratinglist': {
          '0': {'country': '日本'},
        },
      })!.backgroundUrl,
      endsWith('/c7.jpg'),
    );
  });

  test('没有数据时返回 null', () {
    expect(WotArmory.fromScript("x = [null,'1493389415']"), isNull);
    expect(WotArmory.fromJson(const {}), isNull);
    // 查不到的玩家在缓存里各项都是空字符串。
    expect(
      WotArmory.fromScript(
        'x = [{"player":{"username":"","totalrating":""}},\'1464578242\']',
      ),
      isNull,
    );
  });
}

const _northUrl =
    'https://img4.nga.cn/proxy/cache_wot/73/38/7338f5f0ba33f238689467384d6b0e6c.js';
const _southUrl =
    'https://img4.nga.cn/proxy/cache_wot/79/e1/79e10431b2aafc3dc4b1abecec1f26da.js';
