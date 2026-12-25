import 'package:collection/collection.dart' show mergeSort;

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/lor_cards.dart';

/// 符文之地传说卡组里的一种牌。
class LorDeckCard {
  const LorDeckCard({
    required this.id,
    required this.name,
    required this.cost,
    required this.type,
    required this.count,
  });

  /// 系列、地区、序号，如 `01DE031`。
  final String id;
  final String name;
  final int cost;

  /// 0 英雄、1 随从、2 法术。
  final int type;
  final int count;

  /// 地区代码，如 `DE`（德玛西亚）。
  String get faction => id.substring(2, 4);

  String get imageUrl => '$ngaImage4Origin/proxy/cache_attach/lordeck/$id.png';
}

/// 符文之地传说的卡组代码：Base32 编码的一串变长整数，算法与网页版
/// `LoRDeck.encode`（官方 LoRDeckCodes）一致。
abstract final class LorDeck {
  static final _ignoredRegex = RegExp(r'-|=+$');
  static const _digits = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  /// 下标是代码里的地区编号，空的是网页版也不认识的地区。
  static const _factions = [
    'DE', 'FR', 'IO', 'NX', 'PZ', 'SI', 'BW', null, null, 'MT', //
  ];

  /// 解出 [code] 里的牌，按费用从低到高；代码有误或有不认识的牌时返回 null。
  static List<LorDeckCard>? decode(String code) {
    try {
      final reader = _VarintReader(_decodeBase32(code));
      final cards = <LorDeckCard>[];
      // 依次是带 3 张、2 张、1 张的牌，每组系列和地区相同。
      for (var count = 3; count > 0; count--) {
        for (var groups = reader.next(); groups > 0; groups--) {
          final size = reader.next();
          final set = reader.next();
          final faction = reader.next();
          for (var i = 0; i < size; i++) {
            cards.add(_card(count, set, faction, reader.next()));
          }
        }
      }
      // 剩下的是超过 3 张的牌。
      while (reader.hasNext) {
        final [count, set, faction, number] = [
          for (var i = 0; i < 4; i++) reader.next(),
        ];
        cards.add(_card(count, set, faction, number));
      }
      if (cards.isEmpty) return null;
      mergeSort(cards, compare: (a, b) => a.cost.compareTo(b.cost));
      return cards;
    } on FormatException {
      return null;
    }
  }

  static LorDeckCard _card(int count, int set, int faction, int number) {
    final region = _factions.elementAtOrNull(faction);
    final id = '${'$set'.padLeft(2, '0')}$region${'$number'.padLeft(3, '0')}';
    final info = lorCards[id];
    if (info == null || count > 99) throw const FormatException();
    final (cost, name, type) = info;
    return LorDeckCard(
      id: id,
      name: name,
      cost: cost,
      type: type,
      count: count,
    );
  }

  /// 第一个字节是格式和版本，不返回。
  static List<int> _decodeBase32(String code) {
    final text = code.trim().replaceAll(_ignoredRegex, '').toUpperCase();
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final digit = _digits.indexOf(text[i]);
      if (digit < 0) throw const FormatException();
      buffer = (buffer << 5 | digit) & 0xFFF;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        bytes.add(buffer >> bits & 0xFF);
      }
    }
    return bytes.skip(1).toList();
  }
}

class _VarintReader {
  _VarintReader(this._bytes);

  final List<int> _bytes;
  var _offset = 0;

  bool get hasNext => _offset < _bytes.length;

  int next() {
    // 正常的数值不超过两个字节。
    for (var value = 0, shift = 0; shift < 28 && hasNext; shift += 7) {
      final byte = _bytes[_offset++];
      value |= (byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return value;
    }
    throw const FormatException();
  }
}
