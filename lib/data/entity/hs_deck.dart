import 'dart:collection';

/// 炉石卡组里的一种牌，对应 `[hsdeck]` 里的一行：
/// `编号,名称,卡牌代码,费用,稀有度,数量`。
class HsDeckCard {
  const HsDeckCard({
    required this.id,
    required this.name,
    required this.code,
    required this.cost,
    required this.rarity,
    required this.count,
  });

  final String id;
  final String name;

  /// 官方的卡牌代码，如 `EX1_016`。
  final String code;
  final int cost;

  /// 1 普通、2 基本、3 稀有、4 史诗、5 传说。
  final int rarity;
  final int count;

  String get imageUrl => 'https://art.hearthstonejson.com/v1/256x/$code.jpg';

  String get url => 'http://db.178.com/wow/cn/hscard/$id.html';

  /// 部分 0 费牌导出时费用写成了 `NaN`。
  static final _cardRegex = RegExp(
    r'(\d{1,10}),([^,;\r\n<>\[\]]{1,40}),([\w-]{1,40}),(\d{1,3}|NaN),(\d),(\d{1,2})(?!\d)',
  );

  /// 取出 [text] 里所有的牌，不合格式的行忽略。
  static List<HsDeckCard> parseAll(String text) => [
    for (final match in _cardRegex.allMatches(text))
      HsDeckCard(
        id: match.group(1)!,
        name: match.group(2)!.trim(),
        code: match.group(3)!,
        cost: int.tryParse(match.group(4)!) ?? 0,
        rarity: int.parse(match.group(5)!),
        count: int.parse(match.group(6)!),
      ),
  ];

  /// 卡组模拟器的地址。
  static String deckUrl(List<HsDeckCard> cards) =>
      'http://db.178.com/hs/deck/#1^'
      '${cards.map((card) => '${card.id}:${card.count}').join(',')}';

  /// 每种费用的张数，按费用从低到高。
  static Map<int, int> countByCost(List<HsDeckCard> cards) {
    final counts = SplayTreeMap<int, int>();
    for (final card in cards) {
      counts.update(
        card.cost,
        (count) => count + card.count,
        ifAbsent: () => card.count,
      );
    }
    return counts;
  }

  /// 还原为标签里的一行，[parseAll] 可以再读回来。
  @override
  String toString() => '$id,$name,$code,$cost,$rarity,$count';
}
