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

  /// 一套卡组最多有多少种牌；正常的卡组不超过 40 种。
  static const maxCards = 60;

  String get imageUrl => 'https://art.hearthstonejson.com/v1/256x/$code.jpg';

  String get url => 'http://db.178.com/wow/cn/hscard/$id.html';

  /// 部分 0 费牌导出时费用写成了 `NaN`。名称里不能有解析器代码块的占位符
  /// （`\uE000`、`\uE001`）：还原后会多出 `;` 和 `,`，[decode] 读到的牌就变了。
  static final _cardRegex = RegExp(
    r'(\d{1,10}),([^,;\r\n<>\[\]\uE000\uE001]{1,40}),([\w-]{1,40}),(\d{1,3}|NaN),(\d),(\d{1,2})(?!\d)',
  );

  /// 取出标签内容 [text] 里的牌，不合格式的行忽略；逐张读取，可以提前停止。
  static Iterable<HsDeckCard> parseAll(String text) => _cardRegex
      .allMatches(text)
      .map((match) => _fromFields(match.groups(const [1, 2, 3, 4, 5, 6])));

  static HsDeckCard _fromFields(List<String?> fields) {
    final [id!, name!, code!, cost!, rarity!, count!] = fields;
    return HsDeckCard(
      id: id,
      name: name.trim(),
      code: code,
      cost: int.tryParse(cost) ?? 0,
      rarity: int.tryParse(rarity) ?? 0,
      count: int.tryParse(count) ?? 0,
    );
  }

  /// 编码成一个字符串，用 [decode] 读回来。
  static String encode(List<HsDeckCard> cards) => cards
      .map(
        (card) => [
          card.id,
          card.name,
          card.code,
          card.cost,
          card.rarity,
          card.count,
        ].join(','),
      )
      .join(';');

  /// 只用于 [encode] 的结果。名称里没有 `,` 和 `;`，但可能有转义还原出来的
  /// 尖括号，不能再用 [parseAll] 读。
  ///
  /// 加密内容的明文可以直接写 HTML，属性不一定来自 [encode]，所以坏数据按 0 处理，
  /// 最多读 [maxCards] 种。
  static List<HsDeckCard> decode(String text) => text
      .split(';')
      .map((card) => card.split(','))
      .where((fields) => fields.length == 6)
      .take(maxCards)
      .map(_fromFields)
      .toList();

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
}
