import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/ui/widget/topic_row_background.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/topic_misc.dart';

/// 帖子标题富文本：统一渲染 `topic_misc` 亮暗配色与字形、已读弱化、涂抹/删除线屏蔽、
/// 子版块徽章以及 `[锁定]` / `[合集]` / [TopicMiscTag] 标记，供帖子列表与浏览历史列表共用。
class TopicTitleText extends StatelessWidget {
  const TopicTitleText({
    super.key,
    required this.subject,
    required this.miscStyle,
    required this.titleSizeMultiple,
    required this.lineHeight,
    required this.textTheme,
    required this.colorScheme,
    this.parentName,
    this.locked = false,
    this.isAssemble = false,
    this.isRead = false,
    this.blockMode,
    this.appleCompact = false,
  });

  final String subject;
  final TopicMiscStyle miscStyle;
  final double titleSizeMultiple;
  final CustomLineHeight lineHeight;
  final TextTheme textTheme;
  final ColorScheme colorScheme;
  final String? parentName;
  final bool locked;
  final bool isAssemble;
  final bool isRead;
  final BlockMode? blockMode;
  final bool appleCompact;

  @override
  Widget build(BuildContext context) {
    final isPaintBlockMode = blockMode == BlockMode.PAINT;
    final subjectColor = miscStyle.resolveSubjectColor(colorScheme.brightness);
    // 已读：有标题色的保留色相、降低不透明度，普通标题改用弱色
    final titleColor = isRead
        ? subjectColor?.withValues(alpha: 0.6) ?? colorScheme.onSurfaceVariant
        : subjectColor ?? textTheme.bodyLarge?.color;
    final isDeleteBlockMode = blockMode == BlockMode.DELETE_LINE;
    final baseFontSize = appleCompact ? 13.5 : Dimen.titleMedium;

    final titleText = Text.rich(
      TextSpan(
        text: subject,
        style: textTheme.titleMedium?.copyWith(
          fontSize: baseFontSize * titleSizeMultiple,
          color: isPaintBlockMode ? Colors.transparent : titleColor,
          fontWeight: miscStyle.isBold
              ? FontWeight.w600
              : (appleCompact ? FontWeight.w500 : FontWeight.normal),
          fontStyle: miscStyle.isItalic ? FontStyle.italic : FontStyle.normal,
          decoration: isDeleteBlockMode || miscStyle.isStrikethrough
              ? TextDecoration.lineThrough
              : null,
          height: lineHeight.size,
        ),
        children: [
          if (parentName?.isNotEmpty == true)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    code_utils.unescapeHtml(parentName!),
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                      fontSize: 10,
                      height: 1,
                    ),
                    // WidgetSpan 已随外层 Text.rich 整体缩放，这里不再重复缩放。
                    textScaler: TextScaler.noScaling,
                  ),
                ),
              ),
            ),
          if (locked)
            TextSpan(
              text: " [锁定]",
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.normal,
              ),
            ),
          if (isAssemble)
            TextSpan(
              text: " [合集]",
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.tertiary,
                fontWeight: FontWeight.normal,
              ),
            ),
          for (final tag in miscStyle.tags(isAssemble: isAssemble))
            TextSpan(
              text: " [${tag.label}]",
              style: textTheme.labelMedium?.copyWith(
                color: tag.restrictive
                    ? colorScheme.error
                    : colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.normal,
              ),
            ),
        ],
      ),
    );

    if (!isPaintBlockMode || subject.isEmpty) return titleText;
    final maskColor = textTheme.bodyMedium?.color ?? colorScheme.onSurface;
    return _PaintBlockTextMask(
      maskLength: subject.length,
      color: maskColor,
      child: titleText,
    );
  }
}

/// 将 `RenderParagraph.getBoxesForSelection` 返回的各字体回退分段边界框按视觉行合并为
/// 上下齐平的单行矩形，避免中英文混排涂抹屏蔽时出现高低台阶。
@visibleForTesting
List<Rect> mergePaintBlockLineRects(List<Rect> boxes) {
  final lines = <Rect>[];
  for (final box in boxes) {
    if (box.width <= 0 || box.height <= 0) continue;
    var mergedIndex = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final overlap =
          math.min(line.bottom, box.bottom) - math.max(line.top, box.top);
      final minHeight = math.min(line.height, box.height);
      if (overlap >= minHeight * 0.5) {
        mergedIndex = i;
        break;
      }
    }
    if (mergedIndex >= 0) {
      final line = lines[mergedIndex];
      lines[mergedIndex] = Rect.fromLTRB(
        math.min(line.left, box.left),
        math.min(line.top, box.top),
        math.max(line.right, box.right),
        math.max(line.bottom, box.bottom),
      );
    } else {
      lines.add(box);
    }
  }
  return lines;
}

/// 涂抹屏蔽模式下的多行标题遮罩：按实际视觉行合并字形框绘制圆角矩形，
/// 既保留多行末行按字长收尾，又彻底消除中英文混排 `TextStyle.backgroundColor` 高低差。
class _PaintBlockTextMask extends SingleChildRenderObjectWidget {
  const _PaintBlockTextMask({
    required this.maskLength,
    required this.color,
    required super.child,
  });

  final int maskLength;
  final Color color;

  @override
  _RenderPaintBlockTextMask createRenderObject(BuildContext context) {
    return _RenderPaintBlockTextMask(maskLength, color);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPaintBlockTextMask renderObject,
  ) {
    renderObject
      ..maskLength = maskLength
      ..color = color;
  }
}

class _RenderPaintBlockTextMask extends RenderProxyBox {
  _RenderPaintBlockTextMask(this._maskLength, this._color) {
    _maskPaint.color = _color;
  }

  int _maskLength;
  int get maskLength => _maskLength;
  set maskLength(int value) {
    if (_maskLength == value) return;
    _maskLength = value;
    _cachedLineRects = null;
    markNeedsPaint();
  }

  Color _color;
  Color get color => _color;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    _maskPaint.color = value;
    markNeedsPaint();
  }

  final Paint _maskPaint = Paint();
  List<Rect>? _cachedLineRects;
  InlineSpan? _cachedText;
  Size? _cachedSize;
  int? _cachedMaskLength;

  static RenderParagraph? _findParagraph(RenderObject? root) {
    if (root == null) return null;
    if (root is RenderParagraph) return root;
    RenderParagraph? found;
    root.visitChildren((child) {
      found ??= _findParagraph(child);
    });
    return found;
  }

  @override
  void performLayout() {
    super.performLayout();
    _cachedLineRects = null;
  }

  List<Rect> _resolveLineRects() {
    final paragraph = _findParagraph(child);
    if (paragraph == null || _maskLength <= 0) return const [];
    if (_cachedLineRects != null &&
        identical(_cachedText, paragraph.text) &&
        _cachedSize == paragraph.size &&
        _cachedMaskLength == _maskLength) {
      return _cachedLineRects!;
    }
    final plainLength = paragraph.text.toPlainText().length;
    final extent = math.min(_maskLength, plainLength);
    if (extent <= 0) {
      _cachedLineRects = const [];
    } else {
      final textBoxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: extent),
      );
      final merged = mergePaintBlockLineRects([
        for (final box in textBoxes) box.toRect(),
      ]);
      final delta = MatrixUtils.transformPoint(
        paragraph.getTransformTo(this),
        Offset.zero,
      );
      _cachedLineRects = delta == Offset.zero
          ? merged
          : [for (final rect in merged) rect.shift(delta)];
    }
    _cachedText = paragraph.text;
    _cachedSize = paragraph.size;
    _cachedMaskLength = _maskLength;
    return _cachedLineRects!;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final rect in _resolveLineRects()) {
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(rect.shift(offset), const Radius.circular(2)),
        _maskPaint,
      );
    }
    super.paint(context, offset);
  }
}

/// Material 风格主题/浏览历史共用行容器：
/// 统一处理双栏选中态的 `secondaryContainer` 圆角胶囊、前景色覆盖、行尾图标着色与分割线显隐。
class M3SelectableTopicRow extends StatelessWidget {
  const M3SelectableTopicRow({
    super.key,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.trailing,
    this.opacity = 1.0,
    this.backgroundImageUrl,
    required this.builder,
  });

  final bool selected;
  final VoidCallback onTap;
  final GestureLongPressCallback? onLongPress;
  final Widget? trailing;
  final double opacity;

  /// 行背景图地址，见 [TopicRowBackground]。
  final String? backgroundImageUrl;
  final Widget Function(
    ColorScheme effectiveColorScheme,
    TextTheme effectiveTextTheme,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final effectiveColorScheme = selected
        ? colorScheme.copyWith(
            onSurface: colorScheme.onSecondaryContainer,
            onSurfaceVariant: colorScheme.onSecondaryContainer.withValues(
              alpha: 0.8,
            ),
          )
        : colorScheme;
    final effectiveTextTheme = selected
        ? textTheme.apply(
            bodyColor: colorScheme.onSecondaryContainer,
            displayColor: colorScheme.onSecondaryContainer,
          )
        : textTheme;

    Widget rowContent = builder(effectiveColorScheme, effectiveTextTheme);
    final trailingWidget = trailing;
    if (trailingWidget != null) {
      final styledTrailing = selected
          ? IconTheme.merge(
              data: IconThemeData(color: colorScheme.onSecondaryContainer),
              child: trailingWidget,
            )
          : trailingWidget;
      rowContent = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: rowContent),
          styledTrailing,
        ],
      );
    }

    Widget padded = Padding(
      padding: EdgeInsets.fromLTRB(
        selected ? 8 : 16,
        selected ? 14 : 16,
        trailingWidget == null ? (selected ? 8 : 16) : 4,
        selected ? 14 : 16,
      ),
      child: rowContent,
    );
    if (opacity < 1.0) {
      padded = Opacity(opacity: opacity, child: padded);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: selected
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
              : EdgeInsets.zero,
          child: Material(
            color: selected
                ? colorScheme.secondaryContainer
                : Colors.transparent,
            borderRadius: selected
                ? BorderRadius.circular(Dimen.radiusL)
                : BorderRadius.zero,
            clipBehavior: Clip.antiAlias,
            child: TopicRowBackground(
              imageUrl: backgroundImageUrl,
              child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: padded,
              ),
            ),
          ),
        ),
        if (!selected) const Divider(height: 1),
      ],
    );
  }
}

/// Apple 风格下的可选中列表行容器（自动适配 macOS 紧凑圆角选中态与 iOS 通栏分隔线），
/// 供浏览历史与楼层书签等列表项共用。
class AppleSelectableTopicRow extends StatelessWidget {
  const AppleSelectableTopicRow({
    super.key,
    required this.selected,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.trailing,
  });

  final bool selected;
  final Widget child;
  final VoidCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isMac = context.isMacDesktopAppleStyle;
    final selectedBg = isMac
        ? colorScheme.primary.withValues(alpha: 0.14)
        : colorScheme.primary.withValues(alpha: 0.10);

    final rowBody = Padding(
      padding: EdgeInsets.fromLTRB(
        isMac ? 10 : 16,
        isMac ? 9 : 12,
        trailing == null ? (isMac ? 10 : 16) : 4,
        isMac ? 9 : 12,
      ),
      child: trailing == null
          ? child
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: child),
                trailing!,
              ],
            ),
    );

    if (isMac) {
      Widget item = Material(
        color: selected ? selectedBg : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, onLongPress: onLongPress, child: rowBody),
      );
      if (onSecondaryTapDown != null) {
        item = GestureDetector(
          onSecondaryTapDown: onSecondaryTapDown,
          child: item,
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: item,
          ),
          if (!selected)
            Divider(
              height: 0.5,
              thickness: 0.5,
              indent: 18,
              endIndent: 18,
              color: colorScheme.outlineVariant,
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: selected ? selectedBg : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: rowBody,
          ),
        ),
        Divider(
          height: 0.5,
          thickness: 0.5,
          indent: 16,
          color: colorScheme.outlineVariant,
        ),
      ],
    );
  }
}
