import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/emoticon.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

class EmoticonGroupTabsWidget extends StatefulWidget {
  const EmoticonGroupTabsWidget({this.callback, super.key});
  final InputCallback? callback;

  @override
  State<EmoticonGroupTabsWidget> createState() => _EmoticonGroupTabsState();
}

class _EmoticonGroupTabsState extends State<EmoticonGroupTabsWidget> {
  final List<EmoticonGroup> _groups = [];
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    if (_groups.isEmpty) return const SizedBox.shrink();

    final isApple = context.isAppleStyle;
    if (isApple) {
      final colorScheme = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              itemCount: _groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final selected = _selectedIndex == index;
                return GestureDetector(
                  onTap: () => setState(() => _selectedIndex = index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 4,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? colorScheme.primary
                          : colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      _groups[index].name,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected
                            ? colorScheme.onPrimary
                            : colorScheme.onSurface,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _EmoticonGroupWidget(
              key: ValueKey(_selectedIndex),
              group: _groups[_selectedIndex],
              callback: widget.callback,
            ),
          ),
        ],
      );
    }

    return DefaultTabController(
      length: _groups.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TabBar.secondary(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: _groups.map((g) => Tab(text: g.name)).toList(),
          ),
          Expanded(
            child: TabBarView(
              children: _groups
                  .map(
                    (group) => _EmoticonGroupWidget(
                      group: group,
                      callback: widget.callback,
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _groups.addAll(Data().emoticonRepository.getEmoticonGroups());
  }
}

class _EmoticonGroupWidget extends StatelessWidget {
  const _EmoticonGroupWidget({super.key, this.group, this.callback});

  final EmoticonGroup? group;
  final InputCallback? callback;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final isApple = context.isAppleStyle;
    final inkBorderRadius = isApple
        ? null
        : BorderRadius.circular(Dimen.radiusS);
    final expressions = group?.expressionList ?? const [];
    return GridView.builder(
      padding: EdgeInsets.only(bottom: bottomInset),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 64,
      ),
      itemCount: expressions.length,
      itemBuilder: (context, index) {
        final expression = expressions[index];
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: inkBorderRadius,
            onTap: () => callback?.call(expression.content, "", false),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: CachedNetworkImage(
                imageUrl: expression.url,
                memCacheWidth: picture_utils.resolveImageMemCacheExtent(
                  72,
                  dpr,
                  url: expression.url,
                ),
                placeholder: (context, url) =>
                    Image.asset('images/default_forum_icon.png'),
                errorWidget: (context, url, err) =>
                    Image.asset('images/default_forum_icon.png'),
              ),
            ),
          ),
        );
      },
    );
  }
}
