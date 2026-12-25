import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _hero(
  String name,
  Map<String, dynamic> sections, {
  String id = '0x02E0000000000042',
}) => {'selectId': id, 'selectName': name, 'statsSectionMap': sections};

void main() {
  test('缓存地址与网页版一致', () {
    // 取自 NGA 上实际存在的缓存文件。
    expect(
      OwArmory.cacheUrl(region: 'cn', battleTag: '迪亚菠萝#5493'),
      'https://img4.nga.cn/proxy/cache_overwatch/70/5d/'
      '705d4aa3b7c134361fbc836bbc977d5d.js',
    );
    // 主机平台不区分地区。
    expect({
      for (final region in ['cn', 'us', 'xb', 'ps'])
        OwArmory.cacheUrl(region: region, battleTag: 'Foo'),
    }, hasLength(4));
  });

  test('玩家链接与网页版一致', () {
    const site = 'http://ow.766.com/search?name=';
    expect(
      OwArmory.profileUrl(region: 'cn', battleTag: 'Foo Bar#57'),
      '${site}Foo%20Bar-57&areaLink=pc/cn/',
    );
    expect(
      OwArmory.profileUrl(region: 'ps', battleTag: 'Foo'),
      '${site}Foo&areaLink=psn/',
    );
  });

  test('解析合计与时间最长的三个英雄', () {
    final armory = OwArmory.fromJson({
      'level': 62,
      'levelIcon': 'https://a.com/level.png',
      'statsSectionMap': {
        '所有英雄': _hero('所有英雄', const {
          '游戏': {
            '对战次数': '1,250',
            '胜场': '630',
            '游戏总时间': '52 小时',
            '最佳表現时间': '05:12:00',
          },
        }),
        '猎空': _hero('猎空', const {
          '游戏': {'游戏总时间': '59 分钟'},
        }),
        '麦克雷': _hero('麦克雷', const {
          '游戏': {
            '对战次数': '1,000',
            '胜率': '51%',
            '游戏总时间': '21 小时',
            '火力全开时间': '7,560',
          },
          '平均': {'平均伤害量': '4,658.31', '平均最后一击数': '10.42'},
          '对战奖励': {'金牌': '1,155'},
          '英雄特定': {'神射手消灭数': '374', '近战攻击单场最高最后一击数': '1'},
        }),
        '死神': _hero('死神', const {
          '游戏': {'游戏总时间': '7.5 秒'},
        }),
        '天使': _hero('天使', const {
          '游戏': {'游戏总时间': '2 小时'},
        }),
      },
    })!;
    expect(
      (armory.level, armory.levelIconUrl),
      (62, 'https://a.com/level.png'),
    );
    expect(armory.total.games, 1250);
    expect(armory.total.playTime, '52小时');
    expect((armory.total.winRate, armory.total.onFireRate), (50, 10));

    expect(armory.heroes.map((hero) => hero.name), ['麦克雷', '天使', '猎空']);
    final hero = armory.heroes.first;
    expect(hero.iconUrl, endsWith('/heroes/small/0x02E0000000000042.png'));
    expect((hero.record.winRate, hero.record.onFireRate), (51, 10));
    expect(hero.average, '4,658');
    expect(hero.finalBlows, '10.42');
    expect(hero.goldMedals, closeTo(1.155, 1e-9));
    expect(hero.abilities, [(label: '神射手消灭', value: '374')]);
  });

  test('天使的场均为治疗量', () {
    final hero = OwHero.fromJson(
      _hero('天使', const {
        '平均': {'平均伤害量': '100', '平均治疗量': '8,012.5'},
      }, id: '0x02E0000000000004'),
    );
    expect(hero.average, '8,012');
  });

  test('缺少分组或时间无效时按 0 处理', () {
    final hero = OwHero.fromJson(
      _hero('猎空', const {
        '游戏': {'游戏总时间': '--'},
        '英雄特定': [],
      }, id: '../x'),
    );
    expect(hero.iconUrl, isNull);
    expect((hero.record.playTime, hero.record.seconds), ('', 0));
    expect((hero.average, hero.finalBlows, hero.goldMedals), ('0', '0', 0));
    expect(hero.abilities, isEmpty);

    final armory = OwArmory.fromJson(const {
      'level': 1,
      'statsSectionMap': [],
    })!;
    expect(armory.heroes, isEmpty);
    expect((armory.total.games, armory.total.winRate), (0, 0));
  });

  test('没有数据时返回 null', () {
    expect(OwArmory.fromScript("x = [null,'1507364279']"), isNull);
    expect(OwArmory.fromJson(const {}), isNull);
    final armory = OwArmory.fromScript('x = [{"level":"7"},\'1470050582\']')!;
    expect(armory.level, 7);
    expect(armory.updatedAt?.toUtc().year, 2016);
  });
}
