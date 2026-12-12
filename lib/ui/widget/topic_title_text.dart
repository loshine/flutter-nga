import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/topic_misc.dart';

/// 帖子标题富文本：统一渲染 `topic_misc` 亮暗配色与字形、已读弱化、涂抹/删除线屏蔽、
/// 子版块徽章以及 `[锁定]` / `[合集]` 标记，供帖子列表与浏览历史列表共用。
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
          decoration: isDeleteBlockMode
              ? TextDecoration.lineThrough
              : miscStyle.isUnderline
              ? TextDecoration.underline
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

/// 可配置的帖子列表元信息行（支持两行默认样式及三行有序多选槽位，每槽最多 3 个控件），
/// 供 [TopicListItemWidget]（Material / Apple）与界面设置实时预览卡片共用。
class TopicMetaRows extends StatelessWidget {
  const TopicMetaRows({
    super.key,
    required this.topic,
    required this.layout,
    required this.colorScheme,
    required this.textTheme,
    this.isApple = false,
    this.appleCompact = false,
    this.blockMode,
  });

  final Topic topic;
  final TopicCardMetaLayout layout;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final bool isApple;
  final bool appleCompact;
  final BlockMode? blockMode;

  bool get _isPaintBlock => blockMode == BlockMode.PAINT;

  double get _iconSize => isApple ? (appleCompact ? 11.5 : 12) : 14;

  double? get _fontSize => isApple ? (appleCompact ? 11.5 : 12) : null;

  @override
  Widget build(BuildContext context) {
    final primaryColor = colorScheme.onSurfaceVariant;
    final secondaryColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.78);

    final row1 = _buildMetaRow(
      leftFields: layout.row1Left,
      rightFields: layout.row1Right,
      baseColor: primaryColor,
    );
    final row2 = layout.isThreeLines
        ? _buildMetaRow(
            leftFields: layout.row2Left,
            rightFields: layout.row2Right,
            baseColor: secondaryColor,
          )
        : null;

    if (row1 == null && row2 == null) return const SizedBox.shrink();
    if (row2 == null) return row1!;
    if (row1 == null) return row2;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        row1,
        SizedBox(height: isApple && appleCompact ? 3 : 4),
        row2,
      ],
    );
  }

  Widget? _buildMetaRow({
    required List<TopicMetaField> leftFields,
    required List<TopicMetaField> rightFields,
    required Color baseColor,
  }) {
    final leftRendered = _renderFields(
      leftFields,
      baseColor: baseColor,
      alignEnd: false,
    );
    final rightRendered = _renderFields(
      rightFields,
      baseColor: baseColor,
      alignEnd: true,
    );
    if (leftRendered.isEmpty && rightRendered.isEmpty) return null;

    final totalCount = leftRendered.length + rightRendered.length;
    final rowGap = totalCount >= 4 ? 8.0 : 12.0;
    final itemGap = isApple ? 0.0 : rowGap;

    final leftSlot = leftRendered.isEmpty
        ? null
        : _buildSlotWidget(
            leftRendered,
            baseColor: baseColor,
            itemGap: itemGap,
          );
    final rightSlot = rightRendered.isEmpty
        ? null
        : _buildSlotWidget(
            rightRendered,
            baseColor: baseColor,
            itemGap: itemGap,
          );

    if (rightSlot == null) {
      return Align(alignment: Alignment.centerLeft, child: leftSlot);
    }
    if (leftSlot == null) {
      return Align(alignment: Alignment.centerRight, child: rightSlot);
    }

    return _WeightedMetaRow(
      leftWeight: leftRendered.length,
      rightWeight: rightRendered.length,
      gap: rowGap,
      children: [leftSlot, rightSlot],
    );
  }

  List<({Widget widget, bool isFlexible})> _renderFields(
    List<TopicMetaField> fields, {
    required Color baseColor,
    required bool alignEnd,
  }) {
    if (fields.isEmpty) return const [];
    final rendered = <({Widget widget, bool isFlexible})>[];
    for (final field in fields) {
      final widget = _buildField(
        field,
        baseColor: baseColor,
        alignEnd: alignEnd,
      );
      if (widget != null) {
        rendered.add((widget: widget, isFlexible: field.isFlexible));
      }
    }
    return rendered;
  }

  Widget _buildSlotWidget(
    List<({Widget widget, bool isFlexible})> rendered, {
    required Color baseColor,
    required double itemGap,
  }) {
    final plainStyle = _plainStyle(baseColor);
    final children = <Widget>[];
    for (var i = 0; i < rendered.length; i++) {
      if (i > 0 && isApple) {
        children.add(
          _MetaSlotItem(
            isFlexible: false,
            child: Text(' · ', style: plainStyle, maxLines: 1),
          ),
        );
      }
      final entry = rendered[i];
      children.add(
        _MetaSlotItem(isFlexible: entry.isFlexible, child: entry.widget),
      );
    }
    return _MetaSlotLayout(itemGap: itemGap, children: children);
  }

  TextStyle? _plainStyle(Color color) =>
      textTheme.bodySmall?.copyWith(fontSize: _fontSize, color: color);

  TextStyle? _maskableStyle(Color color) => textTheme.bodySmall?.copyWith(
    fontSize: _fontSize,
    color: _isPaintBlock ? Colors.transparent : color,
  );

  Color? get _userMaskColor =>
      _isPaintBlock ? colorScheme.onSurfaceVariant : null;

  Widget _wrapPaintMask(Widget child, {required bool active}) {
    final maskColor = _userMaskColor;
    if (!active || maskColor == null) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: maskColor,
        borderRadius: BorderRadius.circular(2),
      ),
      child: child,
    );
  }

  String? _resolvedLastPoster() {
    final raw = topic.lastPoster?.trim();
    if (raw == null || raw.isEmpty) return null;
    final display = name_utils.getShowName(raw).trim();
    return display.isEmpty ? null : display;
  }

  String _formatDate(int? seconds) =>
      seconds != null ? code_utils.formatPostDate(seconds * 1000) : '';

  Widget? _buildField(
    TopicMetaField field, {
    required Color baseColor,
    required bool alignEnd,
  }) {
    final plainStyle = _plainStyle(baseColor);
    final userStyle = _maskableStyle(baseColor);

    switch (field) {
      case TopicMetaField.author:
        final authorName = name_utils.getShowName(topic.author ?? '');
        if (isApple) {
          return _wrapPaintMask(
            Text(
              authorName,
              style: userStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: alignEnd ? TextAlign.end : TextAlign.start,
            ),
            active: authorName.isNotEmpty,
          );
        }
        return _iconText(
          icon: Icons.person_outline,
          text: authorName,
          iconColor: baseColor,
          textStyle: userStyle,
          alignEnd: alignEnd,
          maskText: authorName.isNotEmpty,
        );

      case TopicMetaField.lastPoster:
        final lastPoster = _resolvedLastPoster();
        if (lastPoster == null) return null;
        return _iconText(
          icon: isApple ? CupertinoIcons.arrowshape_turn_up_left : Icons.reply,
          text: lastPoster,
          iconColor: baseColor,
          textStyle: userStyle,
          alignEnd: alignEnd,
          maskText: true,
        );

      case TopicMetaField.replies:
        return _buildRepliesWidget(baseColor: baseColor, style: plainStyle);

      case TopicMetaField.lastPostTime:
        final dateText = _formatDate(topic.lastPost);
        if (dateText.isEmpty) return null;
        if (isApple) {
          return Text(
            dateText,
            style: plainStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        }
        return _iconText(
          icon: Icons.access_time,
          text: dateText,
          iconColor: baseColor,
          textStyle: plainStyle,
          alignEnd: alignEnd,
        );

      case TopicMetaField.postDate:
        final dateText = _formatDate(topic.postDate);
        if (dateText.isEmpty) return null;
        if (isApple) {
          return Text(
            dateText,
            style: plainStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        }
        return _iconText(
          icon: Icons.event_note_outlined,
          text: dateText,
          iconColor: baseColor,
          textStyle: plainStyle,
          alignEnd: alignEnd,
        );
    }
  }

  Widget _iconText({
    required IconData icon,
    required String text,
    required Color iconColor,
    required TextStyle? textStyle,
    required bool alignEnd,
    bool maskText = false,
  }) {
    final textWidget = Text(
      text,
      style: textStyle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: alignEnd ? TextAlign.end : TextAlign.start,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: alignEnd
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [
        Icon(icon, size: _iconSize, color: iconColor),
        const SizedBox(width: 4),
        Flexible(child: _wrapPaintMask(textWidget, active: maskText)),
      ],
    );
  }

  Widget _buildRepliesWidget({
    required Color baseColor,
    required TextStyle? style,
  }) {
    if (isApple) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (topic.hasAttachment()) ...[
            Icon(CupertinoIcons.paperclip, size: 12, color: baseColor),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              '${topic.replies} 回复',
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (topic.hasAttachment()) ...[
          Icon(Icons.attach_file, size: _iconSize, color: baseColor),
          const SizedBox(width: 12),
        ],
        Icon(Icons.chat_bubble_outline, size: _iconSize, color: baseColor),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '${topic.replies}',
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// 左右双槽元信息行：优先完整展示自然宽度，空间不足时按左右控件数量加权切分并把富余宽度回流给更长的一侧。
class _WeightedMetaRow extends MultiChildRenderObjectWidget {
  const _WeightedMetaRow({
    required this.leftWeight,
    required this.rightWeight,
    required this.gap,
    required super.children,
  });

  final int leftWeight;
  final int rightWeight;
  final double gap;

  @override
  _RenderWeightedMetaRow createRenderObject(BuildContext context) {
    return _RenderWeightedMetaRow(leftWeight, rightWeight, gap);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderWeightedMetaRow renderObject,
  ) {
    renderObject
      ..leftWeight = leftWeight
      ..rightWeight = rightWeight
      ..gap = gap;
  }
}

class _WeightedMetaRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderWeightedMetaRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _WeightedMetaRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _WeightedMetaRowParentData> {
  _RenderWeightedMetaRow(this._leftWeight, this._rightWeight, this._gap);

  int _leftWeight;
  int get leftWeight => _leftWeight;
  set leftWeight(int value) {
    if (_leftWeight == value) return;
    _leftWeight = value;
    markNeedsLayout();
  }

  int _rightWeight;
  int get rightWeight => _rightWeight;
  set rightWeight(int value) {
    if (_rightWeight == value) return;
    _rightWeight = value;
    markNeedsLayout();
  }

  double _gap;
  double get gap => _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _WeightedMetaRowParentData) {
      child.parentData = _WeightedMetaRowParentData();
    }
  }

  (double, double) _allocateBudgets(
    RenderBox left,
    RenderBox right,
    double maxWidth,
  ) {
    final budget = math.max(0.0, maxWidth - _gap);
    final probe = BoxConstraints(maxWidth: budget);
    final leftNatural = left.getDryLayout(probe).width;
    final rightNatural = right.getDryLayout(probe).width;
    if (leftNatural + rightNatural <= budget + 0.01) {
      return (leftNatural, rightNatural);
    }
    final totalWeight = math.max(1, _leftWeight + _rightWeight);
    final leftShare = budget * _leftWeight / totalWeight;
    final rightShare = budget - leftShare;
    if (leftNatural <= leftShare) {
      return (leftNatural, math.max(0.0, budget - leftNatural));
    }
    if (rightNatural <= rightShare) {
      return (math.max(0.0, budget - rightNatural), rightNatural);
    }
    return (leftShare, rightShare);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final left = firstChild;
    final right = lastChild;
    if (left == null || right == null || identical(left, right)) {
      return constraints.constrain(Size.zero);
    }
    if (!constraints.maxWidth.isFinite) {
      final lSize = left.getDryLayout(const BoxConstraints());
      final rSize = right.getDryLayout(const BoxConstraints());
      return constraints.constrain(
        Size(
          lSize.width + _gap + rSize.width,
          math.max(lSize.height, rSize.height),
        ),
      );
    }
    final (leftBudget, rightBudget) = _allocateBudgets(
      left,
      right,
      constraints.maxWidth,
    );
    final lSize = left.getDryLayout(BoxConstraints(maxWidth: leftBudget));
    final rSize = right.getDryLayout(BoxConstraints(maxWidth: rightBudget));
    return constraints.constrain(
      Size(constraints.maxWidth, math.max(lSize.height, rSize.height)),
    );
  }

  @override
  void performLayout() {
    final left = firstChild;
    final right = lastChild;
    if (left == null || right == null || identical(left, right)) {
      size = constraints.constrain(Size.zero);
      return;
    }
    final leftData = left.parentData! as _WeightedMetaRowParentData;
    final rightData = right.parentData! as _WeightedMetaRowParentData;

    if (!constraints.maxWidth.isFinite) {
      left.layout(const BoxConstraints(), parentUsesSize: true);
      right.layout(const BoxConstraints(), parentUsesSize: true);
      final rowHeight = math.max(left.size.height, right.size.height);
      leftData.offset = Offset(0, (rowHeight - left.size.height) / 2);
      rightData.offset = Offset(
        left.size.width + _gap,
        (rowHeight - right.size.height) / 2,
      );
      size = constraints.constrain(
        Size(left.size.width + _gap + right.size.width, rowHeight),
      );
      return;
    }

    final maxWidth = constraints.maxWidth;
    final (leftBudget, rightBudget) = _allocateBudgets(left, right, maxWidth);
    left.layout(BoxConstraints(maxWidth: leftBudget), parentUsesSize: true);
    right.layout(BoxConstraints(maxWidth: rightBudget), parentUsesSize: true);

    final rowHeight = math.max(left.size.height, right.size.height);
    leftData.offset = Offset(0, (rowHeight - left.size.height) / 2);
    rightData.offset = Offset(
      math.max(0.0, maxWidth - right.size.width),
      (rowHeight - right.size.height) / 2,
    );
    size = constraints.constrain(Size(maxWidth, rowHeight));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }
}

class _MetaSlotParentData extends ContainerBoxParentData<RenderBox> {
  bool isFlexible = false;
}

class _MetaSlotItem extends ParentDataWidget<_MetaSlotParentData> {
  const _MetaSlotItem({required this.isFlexible, required super.child});

  final bool isFlexible;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _MetaSlotParentData;
    if (data.isFlexible != isFlexible) {
      data.isFlexible = isFlexible;
      renderObject.parent?.markNeedsLayout();
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _MetaSlotLayout;
}

/// 单个元信息槽位的防溢出水平排版：
/// 1. 空间充足时完整展示自然宽度；
/// 2. 空间不足时优先压缩可变长用户名（带富余回流），保证时间/回复数完整；
/// 3. 极端窄宽或大字号下仍超限时整体等比缩容，确保 0 RenderFlex overflow。
class _MetaSlotLayout extends MultiChildRenderObjectWidget {
  const _MetaSlotLayout({required this.itemGap, required super.children});

  final double itemGap;

  @override
  _RenderMetaSlotLayout createRenderObject(BuildContext context) {
    return _RenderMetaSlotLayout(itemGap);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMetaSlotLayout renderObject,
  ) {
    renderObject.itemGap = itemGap;
  }
}

class _RenderMetaSlotLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _MetaSlotParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _MetaSlotParentData> {
  _RenderMetaSlotLayout(this._itemGap);

  static const double _minFlexibleWidth = 44.0;
  static const double _measureWidthCap = 2000.0;

  double _itemGap;
  double get itemGap => _itemGap;
  set itemGap(double value) {
    if (_itemGap == value) return;
    _itemGap = value;
    markNeedsLayout();
  }

  double _scale = 1.0;
  final LayerHandle<TransformLayer> _transformLayer =
      LayerHandle<TransformLayer>();

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaSlotParentData) {
      child.parentData = _MetaSlotParentData();
    }
  }

  List<RenderBox> _collectChildren() {
    final list = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      list.add(child);
      child = childAfter(child);
    }
    return list;
  }

  List<double> _computeChildMaxWidths(
    List<RenderBox> children,
    double maxWidth,
  ) {
    final measureCap = maxWidth.isFinite
        ? math.max(maxWidth, _measureWidthCap)
        : _measureWidthCap;
    final probe = BoxConstraints(maxWidth: measureCap);
    final naturalWidths = [
      for (final child in children) child.getDryLayout(probe).width,
    ];
    final totalGaps = children.length > 1
        ? _itemGap * (children.length - 1)
        : 0.0;
    final totalNatural =
        naturalWidths.fold(0.0, (sum, w) => sum + w) + totalGaps;

    if (!maxWidth.isFinite || totalNatural <= maxWidth + 0.01) {
      return List<double>.filled(children.length, measureCap);
    }

    final flexIndices = <int>[];
    var fixedTotal = totalGaps;
    var minFlexTotal = 0.0;
    for (var i = 0; i < children.length; i++) {
      final isFlex =
          (children[i].parentData! as _MetaSlotParentData).isFlexible;
      if (isFlex) {
        flexIndices.add(i);
        minFlexTotal += math.min(naturalWidths[i], _minFlexibleWidth);
      } else {
        fixedTotal += naturalWidths[i];
      }
    }

    final result = List<double>.filled(children.length, measureCap);
    if (flexIndices.isEmpty) {
      return result;
    }

    final flexBudget = maxWidth - fixedTotal;
    if (flexBudget >= minFlexTotal) {
      // 柔性项按数量均分预算，较短项用不完的部分回流给更长项
      var remaining = flexBudget;
      final unresolved = List<int>.from(flexIndices);
      while (unresolved.isNotEmpty) {
        final share = remaining / unresolved.length;
        final settled = <int>[];
        for (final idx in unresolved) {
          if (naturalWidths[idx] <= share + 0.01) {
            result[idx] = measureCap;
            remaining -= naturalWidths[idx];
            settled.add(idx);
          }
        }
        if (settled.isEmpty) {
          for (final idx in unresolved) {
            result[idx] = math.max(0.0, share);
          }
          break;
        }
        unresolved.removeWhere(settled.contains);
      }
      return result;
    }

    // 极端窄宽：柔性项收到保底宽度，再由外层统一等比缩容兜底
    for (final idx in flexIndices) {
      result[idx] = math.min(naturalWidths[idx], _minFlexibleWidth);
    }
    return result;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final children = _collectChildren();
    if (children.isEmpty) return constraints.constrain(Size.zero);
    if (constraints.maxWidth.isFinite && constraints.maxWidth <= 0) {
      return constraints.constrain(Size.zero);
    }

    final childMaxWidths = _computeChildMaxWidths(
      children,
      constraints.maxWidth,
    );
    var unscaledWidth = 0.0;
    var unscaledHeight = 0.0;
    for (var i = 0; i < children.length; i++) {
      if (i > 0) unscaledWidth += _itemGap;
      final childSize = children[i].getDryLayout(
        BoxConstraints(maxWidth: childMaxWidths[i]),
      );
      unscaledWidth += childSize.width;
      unscaledHeight = math.max(unscaledHeight, childSize.height);
    }

    final scale =
        constraints.maxWidth.isFinite &&
            unscaledWidth > constraints.maxWidth &&
            unscaledWidth > 0
        ? constraints.maxWidth / unscaledWidth
        : 1.0;
    return constraints.constrain(
      Size(unscaledWidth * scale, unscaledHeight * scale),
    );
  }

  @override
  void performLayout() {
    final children = _collectChildren();
    if (children.isEmpty) {
      _scale = 1.0;
      size = constraints.constrain(Size.zero);
      return;
    }

    final childMaxWidths = _computeChildMaxWidths(
      children,
      constraints.maxWidth,
    );
    var unscaledWidth = 0.0;
    var unscaledHeight = 0.0;
    for (var i = 0; i < children.length; i++) {
      if (i > 0) unscaledWidth += _itemGap;
      final child = children[i];
      child.layout(
        BoxConstraints(maxWidth: childMaxWidths[i]),
        parentUsesSize: true,
      );
      unscaledWidth += child.size.width;
      unscaledHeight = math.max(unscaledHeight, child.size.height);
    }

    var x = 0.0;
    for (var i = 0; i < children.length; i++) {
      if (i > 0) x += _itemGap;
      final child = children[i];
      final data = child.parentData! as _MetaSlotParentData;
      data.offset = Offset(x, (unscaledHeight - child.size.height) / 2);
      x += child.size.width;
    }

    if (constraints.maxWidth.isFinite && constraints.maxWidth <= 0) {
      _scale = 0.0;
      size = constraints.constrain(Size.zero);
      return;
    }

    _scale =
        constraints.maxWidth.isFinite &&
            unscaledWidth > constraints.maxWidth &&
            unscaledWidth > 0
        ? constraints.maxWidth / unscaledWidth
        : 1.0;
    size = constraints.constrain(
      Size(unscaledWidth * _scale, unscaledHeight * _scale),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if ((_scale - 1.0).abs() >= 1e-4) {
      transform.multiply(Matrix4.diagonal3Values(_scale, _scale, 1.0));
    }
    super.applyPaintTransform(child, transform);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_scale <= 0) {
      _transformLayer.layer = null;
      return;
    }
    if ((_scale - 1.0).abs() < 1e-4) {
      _transformLayer.layer = null;
      defaultPaint(context, offset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.diagonal3Values(_scale, _scale, 1.0),
      defaultPaint,
      oldLayer: _transformLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_scale <= 0) return false;
    final scaledPos = (_scale - 1.0).abs() < 1e-4
        ? position
        : position / _scale;
    return defaultHitTestChildren(result, position: scaledPos);
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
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
  _RenderPaintBlockTextMask(this._maskLength, this._color);

  int _maskLength;
  int get maskLength => _maskLength;
  set maskLength(int value) {
    if (_maskLength == value) return;
    _maskLength = value;
    markNeedsPaint();
  }

  Color _color;
  Color get color => _color;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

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
  void paint(PaintingContext context, Offset offset) {
    final paragraph = _findParagraph(child);
    if (paragraph != null && _maskLength > 0) {
      final plainLength = paragraph.text.toPlainText().length;
      final extent = math.min(_maskLength, plainLength);
      if (extent > 0) {
        final textBoxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: extent),
        );
        final lineRects = mergePaintBlockLineRects([
          for (final box in textBoxes) box.toRect(),
        ]);
        if (lineRects.isNotEmpty) {
          final delta = MatrixUtils.transformPoint(
            paragraph.getTransformTo(this),
            Offset.zero,
          );
          final paint = Paint()..color = _color;
          for (final rect in lineRects) {
            context.canvas.drawRRect(
              RRect.fromRectAndRadius(
                rect.shift(offset + delta),
                const Radius.circular(2),
              ),
              paint,
            );
          }
        }
      }
    }
    super.paint(context, offset);
  }
}
