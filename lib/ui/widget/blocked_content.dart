import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';

/// 按屏蔽模式包装楼层 / 评论：折叠与涂抹可点击查看，隐藏不占位，淡化降低透明度。
/// 删除线模式需要作用到文字本身，由 [child] 自行处理，这里原样展示。
class BlockedContent extends StatefulWidget {
  const BlockedContent({
    super.key,
    required this.mode,
    required this.child,
    this.storageKey,
    this.maskBorderRadius,
  });

  /// null 表示未被屏蔽
  final BlockMode? mode;
  final Widget child;

  /// 可选的 [PageStorage] 持久化标识；提供后，手动展开/查看过的屏蔽项在
  /// 列表项被回收再滚回时保持可见，屏蔽模式变更时自动复位。
  final Object? storageKey;

  /// Material 折叠/涂抹遮罩的圆角；默认 `Dimen.radiusM`，置于外部已裁剪容器
  /// （如 `M3SegmentedCardItem`）内时可传 `BorderRadius.zero` 以严密贴合外圆角。
  final BorderRadius? maskBorderRadius;

  @override
  State<BlockedContent> createState() => _BlockedContentState();
}

class _BlockedContentState extends State<BlockedContent> {
  final _revealedSlot = PageStorageSlot<bool>();
  bool _revealed = false;

  bool get _isRevealable =>
      widget.mode == BlockMode.COLLAPSE || widget.mode == BlockMode.PAINT;

  Object? get _storageIdentifier {
    final key = widget.storageKey ?? widget.key;
    if (key == null || !_isRevealable) return null;
    return ('nga_blocked', key, widget.mode);
  }

  @override
  void initState() {
    super.initState();
    _revealed = _revealedSlot.init(context, _storageIdentifier) == true;
  }

  @override
  void didUpdateWidget(BlockedContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = _revealedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) => _revealed = saved == true,
    );
    if (!changed && oldWidget.mode != widget.mode) {
      _revealed = false;
    }
  }

  void _reveal() {
    setState(() => _revealed = true);
    _revealedSlot.write(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return switch (_revealed ? null : widget.mode) {
      BlockMode.GONE => const SizedBox.shrink(),
      BlockMode.COLLAPSE => _buildMask(colorScheme, "折叠的屏蔽内容，点击展开"),
      BlockMode.ALPHA => Opacity(opacity: 0.38, child: widget.child),
      BlockMode.PAINT => Stack(
        children: [
          widget.child,
          Positioned.fill(child: _buildMask(colorScheme, "已涂抹的屏蔽内容，点击查看")),
        ],
      ),
      _ => widget.child,
    };
  }

  Widget _buildMask(ColorScheme colorScheme, String hint) {
    final isApple = context.isAppleStyle;
    if (!isApple) {
      return Material(
        color: colorScheme.surfaceContainerHighest,
        borderRadius:
            widget.maskBorderRadius ?? BorderRadius.circular(Dimen.radiusM),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _reveal,
          child: Container(
            width: double.infinity,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(Dimen.spacingL),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.visibility_off_outlined,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: Dimen.spacingS),
                Flexible(
                  child: Text(
                    hint,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: _reveal,
        child: Container(
          width: double.infinity,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(Dimen.spacingL),
          child: Text(
            hint,
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
