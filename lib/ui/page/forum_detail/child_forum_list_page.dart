import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive_layout.dart';
import 'package:flutter_nga/ui/widget/list_status_view.dart';
import 'package:flutter_nga/ui/widget/m3_settings_group.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';

import 'child_forum_item_widget.dart';

typedef ChildForumSubscriptionChanged = void Function(
  ChildForum childForum,
  bool subscribed,
);

class ChildForumListPage extends StatelessWidget {
  final ForumInfo? forumInfo;
  final ChildForumSubscriptionChanged? onToggleSubscription;
  final ScrollController? scrollController;

  const ChildForumListPage(
    this.forumInfo, {
    super.key,
    this.onToggleSubscription,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final subForums = forumInfo?.subForums;
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: subForums == null || subForums.isEmpty
          ? const ListStatusView(
              icon: Icons.forum_outlined,
              message: '暂无子版块',
              scrollable: true,
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= kCompactBreakpoint) {
                  final mediaPadding = MediaQuery.paddingOf(context);
                  final isApple = context.isAppleStyle;
                  return GridView.builder(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(
                      math.max(16.0, mediaPadding.left),
                      12,
                      math.max(16.0, mediaPadding.right),
                      16 + mediaPadding.bottom,
                    ),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 420,
                      mainAxisExtent: 84,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: isApple ? 4 : 12,
                    ),
                    itemCount: subForums.length,
                    itemBuilder: (_, index) => ChildForumItemWidget(
                      subForums[index],
                      onToggleSubscription: onToggleSubscription,
                      asCard: !isApple,
                    ),
                  );
                }
                final isApple = context.isAppleStyle;
                return ReadableListPadding(
                  builder: (context, padding) => ListView.separated(
                    controller: scrollController,
                    padding: isApple
                        ? padding
                        : padding.add(
                            const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                    itemCount: subForums.length,
                    separatorBuilder: (_, _) => isApple
                        ? const SizedBox.shrink()
                        : const SizedBox(height: kM3SegmentedCardGap),
                    itemBuilder: (_, index) => ChildForumItemWidget(
                      subForums[index],
                      onToggleSubscription: onToggleSubscription,
                      segmentIndex: index,
                      segmentCount: subForums.length,
                    ),
                  ),
                );
              },
            ),
    );
  }
}
