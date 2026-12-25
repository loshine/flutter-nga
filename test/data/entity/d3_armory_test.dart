import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('缓存地址与网页版一致，# 和 - 写法相同', () {
    for (final battleTag in ['木头人-5176', '木头人#5176']) {
      expect(
        D3Armory.cacheUrl(
          region: 'cn',
          battleTag: battleTag,
          heroId: '20828687',
        ),
        _heroUrl,
      );
    }
    expect(
      D3Armory.cacheUrl(region: 'tw', battleTag: 'Yuee-3131'),
      'https://img4.nga.cn/proxy/cache_twwowarmory_new_2/3c/31/'
      '3c311ac099eb7e9c191df7061eef3efb.js',
    );
  });

  test('人物页只有国际服的角色编号能打开', () {
    String? url(String region, String hero) =>
        D3Armory.profileUrl(region: region, battleTag: 'Foo#57', hero: hero);
    expect(
      url('tw', '109'),
      'https://kr.diablo3.blizzard.com/zh-tw/profile/Foo-57/hero/109',
    );
    expect(url('cn', '109'), isNull);
    expect(url('tw', '角色名'), isNull);
  });

  test('解析人物，跳过没有选择的技能', () {
    final armory = D3Armory.fromHeroScript(
      'window.script_muti_get_var_store = [{"id":109,"name":"角色",'
      '"class":"demon-hunter","gender":1,"level":70,"paragonLevel":813,'
      '"hardcore":false,"seasonal":true,"skills":{"active":['
      '{"skill":{"name":"技能","icon":"a"},"rune":{"name":"符文"}},'
      '{"skill":{"name":"无符文","icon":"b"}},{}],'
      '"passive":[{"skill":{"name":"被动","icon":"c"}},[]]},'
      '"items":{"head":{"name":"头盔","icon":"h","displayColor":"green"}}},'
      "'1469404831']",
    )!;
    final character = armory.character!;
    expect(character.hero.summary, 'lv70/813 猎魔人');
    expect(character.hero.isSeasonal, isTrue);
    expect(
      character.hero.portraitUrl,
      endsWith('/nga_classic/d3/demonhunter_female.jpg'),
    );
    expect(character.activeSkills.map((s) => s.name), ['技能 / 符文', '无符文']);
    expect(character.passiveSkills.map((s) => s.name), ['被动']);
    expect(character.items.single.slot, 'head');
    expect(character.items.single.color, 'green');
    expect(armory.updatedAt?.toUtc().year, 2016);
  });

  test('没有角色数据时返回 null', () {
    for (final script in ['', "x = [null,'1520224071','']", 'x = [{"a":1}]']) {
      expect(D3Armory.fromHeroScript(script), isNull, reason: script);
      expect(D3Armory.fromProfileScript(script), isNull, reason: script);
    }
  });

  test('账号数据按角色名分组，可能缺少职业', () {
    final armory = D3Armory.fromProfileScript(
      'x = [{"甲":[{"id":1,"name":"甲","class":"monk","level":70,'
      '"paragonLevel":5},{"id":2,"name":"甲","level":1}],'
      '"乙":[{"id":3,"name":"乙","class":"necromancer","level":70}]},'
      "'1535667106']",
    )!;
    expect(armory.character, isNull);
    expect(armory.heroes.map((h) => (h.id, h.summary)), [
      (1, 'lv70/5 武僧'),
      (2, 'lv1/0'),
      (3, 'lv70/0 死灵法师'),
    ]);
    expect(armory.heroes.last.portraitUrl, isNull);
  });
}

const _heroUrl =
    'https://img4.nga.cn/proxy/cache_cnwowarmory_new_2/78/eb/78ebb24065cac1f145a12b59aec51f26.js';
