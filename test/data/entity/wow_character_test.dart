import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('缓存地址与网页版一致', () {
    expect(
      WowCharacter.cacheUrl(region: 'cn', realm: '米奈希尔', name: '铠塚霙'),
      'https://img4.nga.cn/proxy/cache_cnwowarmory_new_2/7a/8f/'
      '7a8fdbc918dcd4a2c5139f82b2bf6558.js',
    );
  });

  test('解析国服数据，忽略末尾的时间戳写法和为 0 的属性', () {
    final character = WowCharacter.fromScript(
      'window.script_muti_get_var_store = [{"name":"角色","realm":"服务器",'
      '"guild":{"name":"公会"},"level":110,"race":"血精灵","class":"法师",'
      '"talent":"冰霜","achievementPoints":25120,'
      '"items":{"averageItemLevelEquipped":915},'
      '"stats":{"health":"4286100","crit":31.9,"attackPower":"0","agi":0},'
      '"professions":{"primary":[{"rank":"800","name":"裁缝"}]}},'
      "'1501489060']",
    )!;
    expect(character.name, '角色');
    expect(character.guild, '公会');
    expect(character.classId, 8);
    expect(character.talent, '冰霜');
    expect(character.itemLevel, 915);
    expect(character.stats, [
      (label: '生命', value: '4286100'),
      (label: '爆击', value: '31.9'),
    ]);
    expect(character.professions, [(label: '裁缝', value: '800')]);
    expect(character.updatedAt?.toUtc().year, 2017);
  });

  test('外服数据的种族、职业是编号', () {
    final character = WowCharacter.fromJson(const {
      'name': 'Foo',
      'race': 10,
      'class': 5,
      'talents': [
        {
          'spec': {'name': 'Holy'},
        },
        {
          'selected': true,
          'spec': {'name': 'Shadow'},
        },
      ],
    })!;
    expect((character.race, character.className), ('血精灵', '牧师'));
    expect(character.talent, 'Shadow');
  });

  test('没有角色数据时返回 null', () {
    for (final script in ['', 'x = [0]', 'x = [{"error":1}]', 'x = [{]}']) {
      expect(WowCharacter.fromScript(script), isNull, reason: script);
    }
  });
}
