import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// `[code]` 代码块：标题栏显示语言名和复制按钮，长行横向滚动。
class NgaCodeBlock extends StatefulWidget {
  const NgaCodeBlock({
    super.key,
    required this.code,
    required this.child,
    this.language,
    this.scrollStorageKey,
  });

  /// 复制用的代码原文。
  final String code;

  /// `[code=js]` 里的语言名；没有时标题栏显示「代码」。
  final String? language;

  /// 排版好的代码文字。
  final Widget child;

  /// 记住横向滚动位置用的 [PageStorage] 标识。
  final Object? scrollStorageKey;

  @override
  State<NgaCodeBlock> createState() => _NgaCodeBlockState();
}

class _NgaCodeBlockState extends State<NgaCodeBlock> {
  final _scrollController = ScrollController();

  /// 网页版支持的语言及其常见别名；其余语言名按作者写的显示。
  static const _languageLabels = {
    'c': 'C',
    'c++': 'C++',
    'cpp': 'C++',
    'c#': 'C#',
    'cs': 'C#',
    'css': 'CSS',
    'html': 'HTML',
    'java': 'Java',
    'javascript': 'JavaScript',
    'js': 'JavaScript',
    'json': 'JSON',
    'lua': 'Lua',
    'php': 'PHP',
    'py': 'Python',
    'python': 'Python',
    'sql': 'SQL',
    'xml': 'XML',
  };

  String get _label {
    final language = widget.language;
    if (language == null || language.isEmpty) return '代码';
    return _languageLabels[language] ?? language;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
      AppToast.success('已复制代码');
    } catch (_) {
      AppToast.error('复制失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final storageKey = widget.scrollStorageKey;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isApple
            ? theme.dividerColor.withValues(alpha: 0.15)
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(
          isApple ? Dimen.radiusS : Dimen.radiusM,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题栏不参与正文选择，全选、划词引用时只得到代码。
          SelectionContainer.disabled(child: _buildHeader(context)),
          Divider(
            height: 1,
            thickness: isApple ? 0.5 : 1,
            color: isApple ? theme.dividerColor : colorScheme.outlineVariant,
          ),
          RawScrollbar(
            controller: _scrollController,
            thumbVisibility: true,
            thickness: 3,
            radius: const Radius.circular(2),
            crossAxisMargin: 4,
            mainAxisMargin: 12,
            padding: EdgeInsets.zero,
            thumbColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
            child: _ScrollableWidth(
              maxNaturalWidth: MediaQuery.sizeOf(context).width / 3,
              child: SingleChildScrollView(
                key: storageKey == null
                    ? null
                    : PageStorageKey<Object>(storageKey),
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                // 不继承外层 EasyRefresh 的滚动物理，避免横滑触边误触发刷新。
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: widget.child,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium;
    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
          TextButton.icon(
            onPressed: _copy,
            style: TextButton.styleFrom(
              minimumSize: context.isAppleStyle ? const Size(0, 36) : null,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: context.isAppleStyle
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
              foregroundColor: colorScheme.onSurfaceVariant,
              textStyle: style,
            ),
            icon: Icon(AppIcons.copy(context), size: 16),
            label: const Text('复制'),
          ),
        ],
      ),
    );
  }
}

/// 代码可以横向滚动，放进表格时不按最长的一行要求宽度，否则会挤窄旁边的列，
/// 或把表格撑出屏幕；表格有富余时仍会按比例放大。
class _ScrollableWidth extends SingleChildRenderObjectWidget {
  const _ScrollableWidth({
    required this.maxNaturalWidth,
    required Widget super.child,
  });

  final double maxNaturalWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScrollableWidth(maxNaturalWidth);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderScrollableWidth renderObject,
  ) => renderObject.maxNaturalWidth = maxNaturalWidth;
}

class _RenderScrollableWidth extends RenderProxyBox {
  _RenderScrollableWidth(this._maxNaturalWidth);

  double _maxNaturalWidth;
  set maxNaturalWidth(double value) {
    if (value == _maxNaturalWidth) return;
    _maxNaturalWidth = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.min(_maxNaturalWidth, super.computeMaxIntrinsicWidth(height));
}
