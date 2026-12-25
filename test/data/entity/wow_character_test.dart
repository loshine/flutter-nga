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

  test('解析国服数据，忽略末尾的时间戳写法', () {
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
    expect(character.spec, '冰霜');
    expect(character.classId, 8);
    expect(character.insetUrl, isNull);
    expect(character.classIconUrl, endsWith('/classicon_mage.jpg'));
    expect(character.itemLevel, 915);
    expect(character.stats, [
      (label: '生命', value: '4286100'),
      (label: '敏', value: '0'),
      (label: '攻强', value: '0'),
      (label: '爆击', value: '31.9'),
    ]);
    expect(character.professions, [(label: '裁缝', value: '800', recipes: '')]);
    expect(character.updatedAt?.toUtc().year, 2017);
  });

  test('官方人物页按地区区分，没有服务器英文名时为 null', () {
    String? flat(String region, String? thumbnail) => WowCharacter.fromJson({
      'name': '角色',
      'thumbnail': thumbnail,
    }, region: region)!.profileUrl;
    const thumbnail = 'crystalpine-stinger/34/35333410-avatar.jpg';
    final name = Uri.encodeComponent('角色');
    expect(
      flat('cn', thumbnail),
      'https://wow.blizzard.cn/worldsoul/armory/#/crystalpine-stinger/$name',
    );
    expect(
      flat('tw', thumbnail),
      'https://worldofwarcraft.blizzard.com/zh-tw/character/tw/'
      'crystalpine-stinger/$name',
    );
    expect(flat('cn', null), isNull);

    // 旧格式的服务器英文名在完整的头像地址里。
    String? grouped(String avatar) => WowCharacter.fromJson({
      'profile': {'name': '角色', 'avatar': avatar},
    })!.profileUrl;
    expect(
      grouped(
        'http://www.battlenet.com.cn/static-render/cn/turalyon/10/'
        '46553610-avatar.jpg?alt=/wow/static/images/2d/avatar/5-0.jpg',
      ),
      'https://wow.blizzard.cn/worldsoul/armory/#/turalyon/$name',
    );
    expect(grouped(''), isNull);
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
    expect(character.spec, 'Shadow');
  });

  test('外服数据的头衔、天赋、装备与专业', () {
    final character = WowCharacter.fromJson(const {
      'name': '角色',
      'titleSelected': '『头衔』%s',
      'race': 5,
      'gender': 1,
      'class': 4,
      'thumbnail': 'crystalpine-stinger/34/35333410-avatar.jpg',
      'talents': [
        {
          'selected': true,
          'spec': {'name': '敏銳'},
          'talents': [
            null,
            {
              'spell': {'name': '夜巡者', 'icon': 'ability_stealth'},
            },
          ],
          'glyphs': {
            'major': [
              {'name': '雕文', 'icon': 'glyph'},
            ],
          },
        },
        {
          'spec': {'name': '刺殺'},
        },
      ],
      'items': {
        'averageItemLevelEquipped': 935,
        'head': {'name': '头盔', 'icon': 'inv_helm', 'quality': 4},
      },
      'professions': {
        'primary': [
          {'name': '附魔', 'icon': 'x', 'rank': 800, 'recipesCount': 307},
        ],
        'secondary': [
          {'name': '釣魚', 'icon': 'trade_fishing', 'rank': 800},
        ],
      },
    }, region: 'tw')!;
    const render = 'https://render.worldofwarcraft.com';
    expect(character.titleFormat, '『头衔』%s');
    expect(
      character.insetUrl,
      '$render/tw/character/crystalpine-stinger/34/35333410-inset.jpg',
    );
    expect(character.avatarUrl, '$render/shadow/avatar/5-1.jpg');
    final talents = character.talents.single;
    expect(talents.specs, [
      (name: '敏銳', isSelected: true),
      (name: '刺殺', isSelected: false),
    ]);
    expect(talents.icons.single.name, '夜巡者');
    expect(talents.glyphs.single.name, '雕文');
    expect(character.items, [
      (name: '头盔', url: '$render/icons/56/inv_helm.jpg', quality: 4),
    ]);
    expect(character.professions, [
      (label: '附魔', value: '800', recipes: '307'),
    ]);
  });

  test('解析按 profile 分组的旧格式', () {
    WowCharacter parse(Object statAdv) => WowCharacter.fromJson({
      'profile': const {
        'name': 'Foo',
        'title': '破碎残阳的',
        'guild': '公会',
        'level': '86',
        'race': '亡灵',
        'achievements': '7350',
        'avatar': 'http://a.com/1-avatar.jpg?alt=/2d/avatar/5-0.jpg',
        'spec': '神圣',
        'realm': '服务器',
        'className': '牧师',
      },
      'item': const {
        '0': ['4', '76358', 'g0=1', 'inv_helm.jpg'],
        '1': ['78364', 's=1', 'inv_neck.jpg'],
        'length': 2,
        'avgLevel': '396',
      },
      'talent': const {
        '神圣': {
          'talent': [
            ['a.jpg', '虚空触须'],
          ],
          'glyphs': [
            ['b.jpg', '恢复雕文'],
          ],
        },
        '平衡': ['31', '2', '8'],
        '空': {'talent': null},
      },
      'statAdv': statAdv,
      'profession': const {'炼金术': '99'},
    })!;
    final character = parse(const {
      'Base': {'智力': '6137'},
      'Other': {'急速': '9.75%'},
    });
    expect(character.titleFormat, '%s 破碎残阳的');
    expect((character.realm, character.guild), ('服务器', '公会'));
    expect((character.level, character.classId), (86, 5));
    expect(character.avatarUrl, endsWith('/shadow/avatar/5-0.jpg'));
    expect(character.items.map((item) => item.quality), [4, null]);
    expect(character.items.last.url, endsWith('/icons/56/inv_neck.jpg'));
    expect(character.itemLevel, 396);
    expect(character.achievementPoints, 7350);
    expect(character.talents, hasLength(2));
    expect(character.talents.first.glyphs.single.name, '恢复雕文');
    expect(character.talents.last.points, '31/2/8');
    expect(character.stats, [
      (label: '智力', value: '6137'),
      (label: '急速', value: '9.75%'),
    ]);
    expect(character.professions.single.label, '炼金术');
    // 有的缓存抓错了位置，属性只有一个空分组。
    expect(
      parse(const {
        '': {'概况': '智力'},
      }).stats,
      isEmpty,
    );
  });

  test('没有角色数据时返回 null', () {
    for (final script in ['', 'x = [0]', 'x = [{"error":1}]', 'x = [{]}']) {
      expect(WowCharacter.fromScript(script), isNull, reason: script);
    }
  });
}
