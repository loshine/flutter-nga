import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/post_item.dart';

/// 帖子上使用过的道具，右对齐排列，长按或悬停查看名称与说明。
class PostItemsBar extends StatelessWidget {
  const PostItemsBar(this.items, {super.key});

  /// 与网页版一致，最多显示数量最多的 5 种。
  static const _maxKinds = 5;
  static const _iconSize = 24.0;

  final List<PostItem> items;

  /// [items] 中是否有可显示的道具，没有时调用方不必留出间距。
  static bool hasVisible(List<PostItem> items) =>
      items.any((item) => item.kind != null);

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final visible = [
      for (final item in items)
        if (item.kind case final kind?) (item.count, kind),
    ].take(_maxKinds);
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (count, kind) in visible)
          Tooltip(
            message: '${kind.name}\n${kind.description}'.trim(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$count×', style: style),
                CachedNetworkImage(
                  imageUrl: kind.iconUrl,
                  height: _iconSize,
                  fit: BoxFit.contain,
                  placeholder: (_, _) =>
                      const SizedBox.square(dimension: _iconSize),
                  errorWidget: (_, _, _) => Text(kind.name, style: style),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
