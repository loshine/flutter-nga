import 'package:flutter_nga/data/entity/lor_deck.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<String>? decode(String code) =>
      LorDeck.decode(code)
          ?.map((card) => '${card.cost} ${card.id} ${card.name} ${card.count}')
          .toList();

  // 期望结果由网页版的 `LoRDeck.encode` 解出。
  test('按费用从低到高列出每种牌', () {
    const code =
        'CECQCAYCCMAQCAQQAEBAEBIDAMAQEBAIAYAQCAYHBMKCCMQBAEAQCKQCAEAQCKIBAIBAS';
    const cards = [
      '2 01FR003 阿瓦罗萨哨兵 3',
      '2 01FR011 冰谷弓箭手 3',
      '2 03FR002 巨魔诵调 3',
      '3 01FR033 秘言之石 3',
      '3 01FR050 和蔼的旅店老板 3',
      '4 01FR007 贫嘴布耶戈 3',
      '4 01FR020 雪崩 3',
      '4 02IO005 震荡神掌 3',
      '5 01FR041 阿瓦罗萨炉卫 1',
      '5 02IO009 禅修冥想 1',
      '6 01FR042 刺骨寒风 2',
      '6 01IO016 和风贤者 3',
      '7 03FR004 活力咆哮 3',
      '8 03FR008 冰崩 3',
      '10 03IO019 一意孤行 3',
    ];
    expect(decode(code), unorderedEquals(cards));
    expect(LorDeck.decode(code)!.map((card) => card.cost), [
      2,
      2,
      2,
      3,
      3,
      4,
      4,
      4,
      5,
      5,
      6,
      6,
      7,
      8,
      10,
    ]);
    expect(decode(' ${code.toLowerCase()}== '), decode(code));
  });

  test('同一种牌可以超过 3 张', () {
    expect(decode('CMAAAAIBAMETMBABAQNQ'), [
      '0 01PZ027 能量守恒射线 4',
      '4 03MT054 蕾欧娜 1',
    ]);
  });

  test('代码有误或有不认识的牌时返回 null', () {
    for (final code in ['', '代码', 'AAAA', 'CEBAGAID', '7777777777777777']) {
      expect(LorDeck.decode(code), isNull, reason: code);
    }
  });
}
