import 'package:flutter_nga/utils/json_cast.dart';

/// 用户身上的状态（接口的 `buffs` 字段），由道具或版主操作产生。
class UserBuff {
  const UserBuff({
    required this.id,
    required this.type,
    required this.end,
    this.value = 0,
    this.flags = 0,
  });

  /// 变头像，[value] 决定变成哪张图片。
  static const int typeMorph = 131;

  /// 头像特效，[value] 决定样式；[flags] 最低位为 1 时只有 VIP 才显示。
  static const int typeAvatarEffect = 120;

  /// 用户权益，[value] 为 [vipValue] 时是 VIP。
  static const int typePrivilege = 129;
  static const int vipValue = 2048;

  /// 不显示头像。
  static const int typeHideAvatar = 111;

  final int id;
  final int type;

  /// 结束时间，秒级时间戳。
  final int end;

  /// 网页版的 `v0` 与 `v1`，含义由 [type] 决定。
  final int value;
  final int flags;

  /// 解析 `buffs`，格式不符的项直接跳过。
  ///
  /// 帖子接口按类型分组，组内是多条记录，也可能直接是一条记录（如 103）；
  /// 用户信息接口则是不分组的记录列表。类型一律取自记录本身，不依赖外层的键。
  static List<UserBuff> listFromJson(dynamic raw) {
    final result = <UserBuff>[];
    for (final group in _values(raw)) {
      final values = _values(group);
      final isRecord =
          values.isNotEmpty && values.first is! Map && values.first is! List;
      for (final record in isRecord ? [group] : values) {
        final buff = _fromRecord(record);
        if (buff != null) result.add(buff);
      }
    }
    return result;
  }

  static Iterable<dynamic> _values(dynamic raw) => switch (raw) {
    Map() => raw.values,
    List() => raw,
    _ => const [],
  };

  /// 记录有两种排列，按网页版 `transbuff` 用是否存在第 6 项区分：
  /// `[id, type, from, to, start, end, v0, v1]` 与 `[from, end, type, v0, v1, id]`。
  static UserBuff? _fromRecord(dynamic raw) {
    if (raw is! Map && raw is! List) return null;
    final record = asJsonIndexedMap(raw, 'buffs');
    final isFull = record.containsKey('6');
    final type = asJsonInt(record[isFull ? '1' : '2']);
    if (type == null) return null;
    return UserBuff(
      id: asJsonInt(record[isFull ? '0' : '5']) ?? 0,
      type: type,
      end: asJsonInt(record[isFull ? '5' : '1']) ?? 0,
      value: asJsonInt(record[isFull ? '6' : '3']) ?? 0,
      flags: asJsonInt(record[isFull ? '7' : '4']) ?? 0,
    );
  }
}

extension UserBuffs on List<UserBuff> {
  /// [type] 类型中 [now] 时未过期且 id 最大的一条；接口会返回已过期的记录。
  UserBuff? latest(int type, DateTime now) {
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    UserBuff? result;
    for (final buff in this) {
      if (buff.type != type || buff.end < seconds) continue;
      if (result == null || buff.id > result.id) result = buff;
    }
    return result;
  }
}
