import 'package:flutter_nga/utils/json_cast.dart';

class ToggleLikeReaction {
  const ToggleLikeReaction(this.message, this.countChange);

  Map<String, dynamic> toJson() {
    return {'0': message, '1': countChange};
  }

  factory ToggleLikeReaction.fromJson(Map map) {
    return ToggleLikeReaction(
      map['0']?.toString() ?? '',
      asJsonInt(map['1']) ?? 0,
    );
  }

  final String message;
  final int countChange;
}
