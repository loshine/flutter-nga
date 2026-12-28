import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

class ChildForumItemWidget extends StatelessWidget {
  final ChildForum childForum;
  final void Function(ChildForum childForum, bool subscribed)?
  onToggleSubscription;
  final bool asCard;
  final int? segmentIndex;
  final int? segmentCount;

  const ChildForumItemWidget(
    this.childForum, {
    super.key,
    this.onToggleSubscription,
    this.asCard = false,
    this.segmentIndex,
    this.segmentCount,
  });

  @override
  Widget build(BuildContext context) {
    final tid = childForum.tid;
    final isApple = context.isAppleStyle;
    final desc = childForum.desc?.trim();

    void openForum() {
      Routes.navigateToWithParams(context, Routes.FORUM_DETAIL, {
        'fid': '${childForum.fid}',
        'name': childForum.name,
        'type': '${childForum.type}',
      });
    }

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final iconUrl = childForum.getIconUrl();
    final useSegmentedCard =
        !isApple && !asCard && segmentIndex != null && segmentCount != null;
    final tile = ListTile(
      onTap: (!isApple && (asCard || useSegmentedCard)) ? openForum : null,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CachedNetworkImage(
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          imageUrl: iconUrl,
          memCacheWidth: picture_utils.resolveImageMemCacheExtent(
            48,
            dpr,
            url: iconUrl,
          ),
          placeholder: (context, url) => Image.asset(
            'images/default_forum_icon.png',
            width: 48,
            height: 48,
          ),
          errorWidget: (context, url, err) => Image.asset(
            'images/default_forum_icon.png',
            width: 48,
            height: 48,
          ),
        ),
      ),
      title: Text(
        childForum.name,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: desc != null && desc.isNotEmpty
          ? Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis)
          : null,
      trailing: tid != null && onToggleSubscription != null
          ? Tooltip(
              message: '在父版显示主题',
              child: AppSwitch(
                value: childForum.selected,
                onChanged: (v) => onToggleSubscription!(childForum, v),
              ),
            )
          : null,
    );

    if (asCard && !isApple) {
      return Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(Dimen.radiusL),
        clipBehavior: Clip.antiAlias,
        child: Center(child: tile),
      );
    }

    if (useSegmentedCard) {
      return M3SegmentedCardItem(
        index: segmentIndex!,
        count: segmentCount!,
        child: tile,
      );
    }

    return InkWell(
      onTap: openForum,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tile,
          Divider(
            height: isApple ? 0.5 : 1,
            thickness: isApple ? 0.5 : null,
            color: isApple
                ? Theme.of(context).colorScheme.outlineVariant
                : null,
          ),
        ],
      ),
    );
  }
}
