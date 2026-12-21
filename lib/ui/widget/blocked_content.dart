import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 按屏蔽模式包装楼层 / 评论：折叠与涂抹可点击查看，隐藏不占位，淡化降低透明度。
/// 删除线模式需要作用到文字本身，由 [child] 自行处理，这里原样展示。
class BlockedContent extends StatefulWidget {
  const BlockedContent({
    super.key,
    required this.mode,
    required this.child,
    this.storageKey,
  });

  /// null 表示未被屏蔽
  final BlockMode? mode;
  final Widget child;

  /// 可选的 [PageStorage] 持久化标识；提供后，手动展开/查看过的屏蔽项在
  /// 列表项被回收再滚回时保持可见，屏蔽模式变更时自动复位。
  final Object? storageKey;

  @override
  State<BlockedContent> createState() => _BlockedContentState();
}

class _BlockedContentState extends State<BlockedContent> {
  bool _revealed = false;

  Object? get _storageIdentifier {
    final key = widget.storageKey ?? widget.key;
    final mode = widget.mode;
    if (key == null || mode == null) return null;
    return ('nga_blocked', key, mode);
  }

  @override
  void initState() {
    super.initState();
    _restoreRevealed();
  }

  @override
  void didUpdateWidget(BlockedContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = oldWidget.storageKey ?? oldWidget.key;
    final newKey = widget.storageKey ?? widget.key;
    if (oldWidget.mode != widget.mode || oldKey != newKey) {
      _revealed = false;
      _restoreRevealed();
    }
  }

  void _restoreRevealed() {
    final id = _storageIdentifier;
    if (id == null) return;
    final saved = PageStorage.maybeOf(context)
        ?.readState(context, identifier: id);
    if (saved == true) {
      _revealed = true;
    }
  }

  void _reveal() {
    setState(() => _revealed = true);
    final id = _storageIdentifier;
    if (id != null) {
      PageStorage.maybeOf(context)?.writeState(context, true, identifier: id);
    }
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
        borderRadius: BorderRadius.circular(Dimen.radiusM),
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
