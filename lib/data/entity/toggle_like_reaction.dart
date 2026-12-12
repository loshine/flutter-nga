import 'package:flutter_nga/utils/json_cast.dart';

class ToggleLikeReaction {
  const ToggleLikeReaction(this.message, this.countChange);

  Map<String, dynamic> toJson() {
    return {'0': message, '1': countChange};
  }

  factory ToggleLikeReaction.fromJson(Map map) {
    if (!map.containsKey('0')) {
      throw const FormatException('点赞响应缺少 "0" 字段');
    }
    final rawMessage = map['0'];
    if (rawMessage == null ||
        rawMessage == false ||
        rawMessage is Map ||
        rawMessage is List) {
      throw FormatException('点赞响应格式异常: ${rawMessage.runtimeType}');
    }
    final message = rawMessage.toString();
    if (message.trim().isEmpty) {
      throw const FormatException('点赞响应文案为空');
    }
    return ToggleLikeReaction(message, asJsonInt(map['1']) ?? 0);
  }

  final String message;
  final int countChange;
}
