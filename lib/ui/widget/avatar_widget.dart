import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/utils/avatar_look.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

class AvatarWidget extends StatelessWidget {
  const AvatarWidget(
    this.avatar, {
    this.buffs,
    this.size = 48,
    this.username,
    super.key,
  });

  final String? avatar;

  /// 用户身上的状态，决定变头像和头像框。
  final List<UserBuff>? buffs;
  final double size;
  final String? username;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final look = resolveAvatarLook(avatar, buffs ?? const []);
    final image = _buildImage(look.url, dpr);
    final avatarView = ClipOval(
      child: code_utils.isStringEmpty(username)
          ? image
          : Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () =>
                    Routes.navigateTo(context, "${Routes.USER}?name=$username"),
                child: image,
              ),
            ),
    );
    final frame = look.frame;
    if (frame == null) return avatarView;

    // 头像框画在头像外侧，不占布局空间，有无头像框的楼层保持对齐。
    final outset = size * frame.outset;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatarView,
        Positioned(
          left: -outset,
          top: -outset,
          right: -outset,
          bottom: -outset,
          child: IgnorePointer(
            child: CachedNetworkImage(
              imageUrl: frame.url,
              memCacheWidth: picture_utils.resolveImageMemCacheExtent(
                size + outset * 2,
                dpr,
                url: frame.url,
              ),
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImage(String? avatar, double dpr) {
    final placeholder = Image.asset(
      'images/default_forum_icon.png',
      width: size,
      height: size,
    );
    if (avatar == null) return placeholder;
    final normalized = normalizeNgaImageUrl(avatar);
    final url = normalized.startsWith('http://')
        ? normalized.replaceFirst('http://', 'https://')
        : normalized;
    return CachedNetworkImage(
      width: size,
      height: size,
      fit: BoxFit.cover,
      imageUrl: url,
      // 1.5x 宽裕度保证非正方头像在 BoxFit.cover 下依然清晰，同时大幅限制超大图内存占用。
      memCacheWidth: picture_utils.resolveImageMemCacheExtent(
        size * 1.5,
        dpr,
        url: url,
      ),
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
    );
  }
}
