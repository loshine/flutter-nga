import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

class AvatarWidget extends StatelessWidget {
  const AvatarWidget(this.avatar, {this.size = 48, this.username, super.key});

  final String? avatar;
  final double size;
  final String? username;

  String get _realAvatarUrl {
    if (avatar == null) {
      return "";
    }
    final url = normalizeNgaImageUrl(avatar!);
    return url.startsWith("http://")
        ? url.replaceFirst("http://", "https://")
        : url;
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return ClipOval(
      child: code_utils.isStringEmpty(username)
          ? _getAvatarImage(dpr)
          : Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () =>
                    Routes.navigateTo(context, "${Routes.USER}?name=$username"),
                child: _getAvatarImage(dpr),
              ),
            ),
    );
  }

  Widget _getAvatarImage(double dpr) {
    if (avatar == null) {
      return Image.asset(
        'images/default_forum_icon.png',
        width: size,
        height: size,
      );
    }
    final url = _realAvatarUrl;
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
      placeholder: (context, url) => Image.asset(
        'images/default_forum_icon.png',
        width: size,
        height: size,
      ),
      errorWidget: (context, url, err) => Image.asset(
        'images/default_forum_icon.png',
        width: size,
        height: size,
      ),
    );
  }
}
