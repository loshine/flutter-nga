import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user_buff.dart';

/// 圆形头像框。
class AvatarFrame {
  const AvatarFrame({required this.url, required this.outset});

  final String url;

  /// 头像框超出头像边缘的宽度与头像直径之比。
  final double outset;
}

/// 套用道具效果后实际显示的头像，[url] 为 null 时显示默认头像。
typedef AvatarLook = ({String? url, AvatarFrame? frame});

/// 按网页版 `js_commonui.js` 的 `selectUserPortrait` 计算头像。
AvatarLook resolveAvatarLook(
  String? avatar,
  List<UserBuff> buffs, {
  DateTime? now,
}) {
  if (buffs.isEmpty) return (url: avatar, frame: null);
  final time = now ?? DateTime.now();
  if (buffs.latest(UserBuff.typeHideAvatar, time) != null) {
    return (url: null, frame: null);
  }

  final morph = _morphImages[buffs.latest(UserBuff.typeMorph, time)?.value];
  final url = morph == null ? avatar : '$ngaImage4Origin/ngabbs/face/$morph';

  final effect = buffs.latest(UserBuff.typeAvatarEffect, time);
  if (effect == null) return (url: url, frame: null);
  final vipOnly = effect.flags & 1 != 0;
  final isVip =
      buffs.latest(UserBuff.typePrivilege, time)?.value == UserBuff.vipValue;
  if (effect.value < _firstRoundFrame || (vipOnly && !isVip)) {
    return (url: url, frame: null);
  }
  final (width, margin) = _frameSizes[effect.value] ?? _defaultFrameSize;
  return (
    url: url,
    frame: AvatarFrame(
      url: '$ngaImage4Origin/common_res/avatar_effect/120_${effect.value}.png',
      outset: margin / width,
    ),
  );
}

/// 变头像期间附在楼层正文末尾的 BBCode（如「……咩~」），没有时为空字符串。
String morphContentSuffix(List<UserBuff> buffs, {DateTime? now}) {
  if (buffs.isEmpty) return '';
  final morph = buffs.latest(UserBuff.typeMorph, now ?? DateTime.now());
  final sound = _morphSounds[morph?.value];
  return sound == null ? '' : ' [color=silver]……$sound~[/color]';
}

const _morphSounds = <int, String>{1: '咩', 4: '咕', 7: 'poi', 12: '待机中'};

/// 变头像的图片，取自网页版 `__AVATAR_LIST`；文件名没有规律，NGA 新增道具时需要补充。
const _morphImages = <int, String>{
  1: 'a_sheep.png',
  4: 'a_sheep_b.png',
  7: 'a_sheep_c.png',
  11: 'a_sheep_d.png',
  12: 'bronya1.png',
  15: 'a_sheep_e.png',
  17: 'a_doc.png',
  19: 'croco.png',
  20: 'a_paimon.png',
  21: 'a_uncle.png',
  22: 'a_bro.png',
  23: 'a_uu.png',
  24: 'a_vo.png',
  25: 'a_2226.png',
  26: 'a_mlz.png',
  27: 'a_rosa.png',
  28: 'a_qv.png',
  29: 'a_millet.png',
  30: 'a_lzy.png',
  31: 'a_sherry.png',
  32: 'a_kaka.png',
  33: 'a_pen1.png',
  34: 'a_pen2.png',
  35: 'a_w.png',
  36: 'a_luu.png',
  37: 'a_seer.png',
  38: 'a_pepe.png',
  39: 'a_lap.png',
  40: 'a_aobot.png',
  41: 'a_tsunami.png',
  42: 'a_awak1.webp',
  43: 'a_yuu.png',
  44: 'a_neng.png',
  45: 'a_hosgm.png',
  46: 'a_silv.png',
  47: 'a_perlica.webp',
  48: 'a_pens.webp',
  49: 'a_king.webp',
  50: 'a_wang.webp',
  51: 'a_zhuang.webp',
  52: 'a_kalsit.webp',
  53: 'a_hiu.webp',
  54: 'a_arcane.webp',
  55: 'a_liino.webp',
  56: 'a_ang.webp',
  57: 'a_si.webp',
  58: 'a_talu.webp',
};

/// 圆形头像框的起始编号；2～6 是给方形大头像设计的特效，网页版在使用圆形
/// 小头像时也不显示。
const _firstRoundFrame = 7;

/// 图片地址有规律，未收录的新头像框按常见尺寸直接显示。
const _defaultFrameSize = (228, 31);

/// 圆形头像框的图片宽度与边距，取自网页版 `__AVATAR_EFFECT_LIST`。
const _frameSizes = <int, (int, int)>{
  7: (228, 31),
  8: (228, 29),
  9: (258, 39),
  10: (258, 29),
  11: (228, 24),
  12: (228, 24),
  13: (228, 24),
  14: (258, 52),
  15: (258, 52),
  16: (228, 41),
  17: (228, 31),
  18: (232, 37),
  19: (228, 24),
  20: (228, 28),
  21: (228, 22),
  22: (228, 31),
  23: (228, 36),
  24: (228, 33),
  25: (228, 32),
  26: (228, 36),
};
