import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/forum_icon_widget.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';

class ChildForumItemWidget extends StatelessWidget {
  final ChildForum childForum;
  final void Function(ChildForum childForum, bool subscribed)?
  onToggleSubscription;
  final bool asCard;

  const ChildForumItemWidget(
    this.childForum, {
    super.key,
    this.onToggleSubscription,
    this.asCard = false,
  });

  @override
  Widget build(BuildContext context) {
    final tid = childForum.tid;
    final isApple = context.isAppleStyle;
    final isMacDesktop = context.isMacDesktopAppleStyle;
    final desc = childForum.desc?.trim();
    final iconSize = isMacDesktop ? 28.0 : (isApple ? 36.0 : 48.0);
    final iconRadius = isMacDesktop ? 7.0 : (isApple ? 9.0 : 10.0);

    void openForum() {
      Routes.navigateToWithParams(context, Routes.FORUM_DETAIL, {
        'fid': '${childForum.fid}',
        'name': childForum.name,
        'type': '${childForum.type}',
      });
    }

    final theme = Theme.of(context);
    final tile = ListTile(
      dense: isMacDesktop,
      visualDensity: isMacDesktop ? const VisualDensity(vertical: -2) : null,
      contentPadding: isMacDesktop
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 2)
          : null,
      horizontalTitleGap: isMacDesktop ? 10 : null,
      minLeadingWidth: isMacDesktop ? iconSize : null,
      leading: ForumIconWidget(childForum, size: iconSize, radius: iconRadius),
      title: Text(
        childForum.name,
        style:
            (isMacDesktop
                    ? theme.textTheme.bodyLarge
                    : theme.textTheme.titleMedium)
                ?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: theme.colorScheme.onSurface,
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
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(Dimen.radiusL),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: openForum,
          child: Center(child: tile),
        ),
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
            indent: isMacDesktop ? 52 : (isApple ? 68 : null),
            color: isApple ? theme.colorScheme.outlineVariant : null,
          ),
        ],
      ),
    );
  }
}
