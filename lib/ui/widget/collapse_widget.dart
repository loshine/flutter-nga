import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/motion.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';

class CollapseWidget extends StatefulWidget {
  const CollapseWidget.fromNodes({
    this.title,
    this.child,
    this.storageKey,
    super.key,
  });

  final String? title;
  final Widget? child;

  /// 可选的 [PageStorage] 持久化标识；提供后，列表项滚出视口被回收再滚回时，
  /// 仅恢复展开/收起布尔状态，不保活离屏子树。
  final Object? storageKey;

  @override
  State<CollapseWidget> createState() => _CollapseState();
}

class _CollapseState extends State<CollapseWidget> {
  final _expandedSlot = PageStorageSlot<bool>();
  var _collapsed = true; // 默认收起
  var _hasExpanded = false; // 首次展开前不挂载子树，避免预加载折叠块内图片/视频

  Object? get _storageIdentifier => widget.storageKey ?? widget.key;

  @override
  void initState() {
    super.initState();
    _applyExpanded(_expandedSlot.init(context, _storageIdentifier) == true);
  }

  @override
  void didUpdateWidget(covariant CollapseWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _expandedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) => _applyExpanded(saved == true),
    );
  }

  void _applyExpanded(bool expanded) {
    _collapsed = !expanded;
    _hasExpanded = expanded;
  }

  void _toggle() {
    setState(() {
      _collapsed = !_collapsed;
      if (!_collapsed) {
        _hasExpanded = true;
      }
    });
    _expandedSlot.write(context, !_collapsed);
  }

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
            FilledButton.tonal(onPressed: _toggle, child: Text(labelText))
          else
            FilledButton.tonalIcon(
              onPressed: _toggle,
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
              child: _hasExpanded
                  ? Offstage(offstage: _collapsed, child: widget.child)
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}
