import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/motion.dart';

class CollapseWidget extends StatefulWidget {
  const CollapseWidget.fromNodes({this.title, this.child, super.key});

  final String? title;
  final Widget? child;

  @override
  State<CollapseWidget> createState() => _CollapseState();
}

class _CollapseState extends State<CollapseWidget> {
  var _collapsed = true; // 默认收起

  @override
  Widget build(BuildContext context) {
    final labelText = () {
      final action = _collapsed ? '点击展开' : '点击收起';
      final title = widget.title?.trim() ?? '';
      return title.isEmpty ? action : '$action:$title';
    }();
    final isApple = context.isAppleStyle;

    // 因为要占据一行，所以必须 infinity
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isApple)
            FilledButton.tonal(
              onPressed: () => setState(() => _collapsed = !_collapsed),
              child: Text(labelText),
            )
          else
            FilledButton.tonalIcon(
              onPressed: () => setState(() => _collapsed = !_collapsed),
              icon: AnimatedRotation(
                turns: _collapsed ? 0 : 0.5,
                duration: Motion.resolveDuration(
                  context,
                  Motion.durationShort4,
                ),
                curve: Motion.emphasized,
                child: const Icon(Icons.expand_more, size: 18),
              ),
              label: Text(labelText),
            ),
          AnimatedSize(
            duration: Motion.resolveDuration(context, Motion.durationMedium2),
            curve: Motion.emphasized,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: double.infinity,
              child: Offstage(offstage: _collapsed, child: widget.child),
            ),
          ),
        ],
      ),
    );
  }
}
