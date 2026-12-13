import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/name_utils.dart' as name_utils;
import 'package:flutter_nga/utils/time_display.dart';

/// 可配置的帖子列表元信息行（支持两行默认样式及三行有序多选槽位，每槽最多 3 个控件），
/// 供 [TopicListItemWidget]（Material / Apple）与界面设置实时预览卡片共用。
class TopicMetaRows extends StatelessWidget {
  const TopicMetaRows({
    super.key,
    required this.topic,
    required this.layout,
    required this.colorScheme,
    required this.textTheme,
    this.timeConfig = TimeDisplayConfig.defaults,
    this.isApple = false,
    this.appleCompact = false,
    this.blockMode,
  });

  final Topic topic;
  final TopicCardMetaLayout layout;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final TimeDisplayConfig timeConfig;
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
    final plainStyle = textTheme.bodySmall?.copyWith(
      fontSize: _fontSize,
      color: baseColor,
    );
    final userStyle = _isPaintBlock
        ? plainStyle?.copyWith(color: Colors.transparent)
        : plainStyle;

    final leftItems = _renderFields(
      leftFields,
      baseColor: baseColor,
      plainStyle: plainStyle,
      userStyle: userStyle,
      alignEnd: false,
    );
    final rightItems = _renderFields(
      rightFields,
      baseColor: baseColor,
      plainStyle: plainStyle,
      userStyle: userStyle,
      alignEnd: true,
    );
    if (leftItems.isEmpty && rightItems.isEmpty) return null;

    final totalCount = leftItems.length + rightItems.length;
    final rowGap = totalCount >= 4 ? 8.0 : 12.0;
    final itemGap = isApple ? 0.0 : rowGap;

    final leftSlot = leftItems.isEmpty
        ? null
        : _buildSlotWidget(leftItems, plainStyle: plainStyle, itemGap: itemGap);
    final rightSlot = rightItems.isEmpty
        ? null
        : _buildSlotWidget(
            rightItems,
            plainStyle: plainStyle,
            itemGap: itemGap,
          );

    if (rightSlot == null) {
      return Align(alignment: Alignment.centerLeft, child: leftSlot);
    }
    if (leftSlot == null) {
      return Align(alignment: Alignment.centerRight, child: rightSlot);
    }

    return _WeightedMetaRow(
      leftWeight: leftItems.length,
      rightWeight: rightItems.length,
      gap: rowGap,
      children: [leftSlot, rightSlot],
    );
  }

  List<_MetaSlotItem> _renderFields(
    List<TopicMetaField> fields, {
    required Color baseColor,
    required TextStyle? plainStyle,
    required TextStyle? userStyle,
    required bool alignEnd,
  }) {
    if (fields.isEmpty) return const [];
    final items = <_MetaSlotItem>[];
    for (final field in fields) {
      final widget = _buildField(
        field,
        baseColor: baseColor,
        plainStyle: plainStyle,
        userStyle: userStyle,
        alignEnd: alignEnd,
      );
      if (widget != null) {
        items.add(_MetaSlotItem(isFlexible: field.isFlexible, child: widget));
      }
    }
    return items;
  }

  Widget _buildSlotWidget(
    List<_MetaSlotItem> items, {
    required TextStyle? plainStyle,
    required double itemGap,
  }) {
    if (!isApple || items.length <= 1) {
      return _MetaSlotLayout(itemGap: itemGap, children: items);
    }
    final children = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        children.add(
          _MetaSlotItem(
            isFlexible: false,
            child: Text(' · ', style: plainStyle, maxLines: 1),
          ),
        );
      }
      children.add(items[i]);
    }
    return _MetaSlotLayout(itemGap: itemGap, children: children);
  }

  Widget _wrapPaintMask(Widget child, {required bool active}) {
    if (!active || !_isPaintBlock) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.onSurfaceVariant,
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

  Widget? _buildDateField({
    required int? seconds,
    required IconData icon,
    required Color baseColor,
    required TextStyle? style,
    required bool alignEnd,
  }) {
    if (seconds == null) return null;
    final dateText = code_utils.formatPostDate(
      seconds * 1000,
      config: timeConfig,
    );
    if (dateText.isEmpty) return null;
    return _iconText(
      icon: isApple ? null : icon,
      text: dateText,
      iconColor: baseColor,
      textStyle: style,
      alignEnd: alignEnd,
    );
  }

  Widget? _buildField(
    TopicMetaField field, {
    required Color baseColor,
    required TextStyle? plainStyle,
    required TextStyle? userStyle,
    required bool alignEnd,
  }) {
    switch (field) {
      case TopicMetaField.author:
        final authorName = name_utils.getShowName(topic.author ?? '');
        return _iconText(
          icon: isApple ? null : Icons.person_outline,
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
        return _buildDateField(
          seconds: topic.lastPost,
          icon: Icons.access_time,
          baseColor: baseColor,
          style: plainStyle,
          alignEnd: alignEnd,
        );

      case TopicMetaField.postDate:
        return _buildDateField(
          seconds: topic.postDate,
          icon: Icons.event_note_outlined,
          baseColor: baseColor,
          style: plainStyle,
          alignEnd: alignEnd,
        );
    }
  }

  Widget _iconText({
    required IconData? icon,
    required String text,
    required Color iconColor,
    required TextStyle? textStyle,
    required bool alignEnd,
    bool maskText = false,
  }) {
    final textWidget = _wrapPaintMask(
      Text(
        text,
        style: textStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: alignEnd ? TextAlign.end : TextAlign.start,
      ),
      active: maskText,
    );
    if (icon == null) return textWidget;
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: alignEnd
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [
        Icon(icon, size: _iconSize, color: iconColor),
        const SizedBox(width: 4),
        Flexible(child: textWidget),
      ],
    );
  }

  Widget _buildRepliesWidget({
    required Color baseColor,
    required TextStyle? style,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (topic.hasAttachment()) ...[
          Icon(
            isApple ? CupertinoIcons.paperclip : Icons.attach_file,
            size: isApple ? 12 : _iconSize,
            color: baseColor,
          ),
          SizedBox(width: isApple ? 6 : 12),
        ],
        if (!isApple) ...[
          Icon(Icons.chat_bubble_outline, size: _iconSize, color: baseColor),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(
            isApple ? '${topic.replies} 回复' : '${topic.replies}',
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

  (double, double) _splitOverflowBudgets(
    double leftWidth,
    double rightWidth,
    double budget,
  ) {
    final totalWeight = math.max(1, _leftWeight + _rightWeight);
    final leftShare = budget * _leftWeight / totalWeight;
    final rightShare = budget - leftShare;
    if (leftWidth <= leftShare) {
      return (leftWidth, math.max(0.0, budget - leftWidth));
    }
    if (rightWidth <= rightShare) {
      return (math.max(0.0, budget - rightWidth), rightWidth);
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
    final budget = math.max(0.0, constraints.maxWidth - _gap);
    final probe = BoxConstraints(maxWidth: budget);
    var lSize = left.getDryLayout(probe);
    var rSize = right.getDryLayout(probe);
    if (lSize.width + rSize.width > budget + 0.01) {
      final (leftBudget, rightBudget) = _splitOverflowBudgets(
        lSize.width,
        rSize.width,
        budget,
      );
      if (leftBudget < lSize.width - 0.01) {
        lSize = left.getDryLayout(BoxConstraints(maxWidth: leftBudget));
      }
      if (rightBudget < rSize.width - 0.01) {
        rSize = right.getDryLayout(BoxConstraints(maxWidth: rightBudget));
      }
    }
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
    final budget = math.max(0.0, maxWidth - _gap);
    final initial = BoxConstraints(maxWidth: budget);
    // 快路径：直接用 budget 测量一次；两侧之和不超宽时零 dryLayout、零重排
    left.layout(initial, parentUsesSize: true);
    right.layout(initial, parentUsesSize: true);

    if (left.size.width + right.size.width > budget + 0.01) {
      final (leftBudget, rightBudget) = _splitOverflowBudgets(
        left.size.width,
        right.size.width,
        budget,
      );
      if (leftBudget < left.size.width - 0.01) {
        left.layout(BoxConstraints(maxWidth: leftBudget), parentUsesSize: true);
      }
      if (rightBudget < right.size.width - 0.01) {
        right.layout(
          BoxConstraints(maxWidth: rightBudget),
          parentUsesSize: true,
        );
      }
    }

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
/// 1. 空间充足时完整展示自然宽度（零 dryLayout 快路径）；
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

  bool get _isScaled => (_scale - 1.0).abs() >= 1e-4;

  static double _computeScale(double unscaledWidth, double maxWidth) {
    if (!maxWidth.isFinite) return 1.0;
    if (maxWidth <= 0) return 0.0;
    if (unscaledWidth > maxWidth && unscaledWidth > 0) {
      return maxWidth / unscaledWidth;
    }
    return 1.0;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MetaSlotParentData) {
      child.parentData = _MetaSlotParentData();
    }
  }

  /// 计算溢出场景下各柔性子项收窄后的最大宽度（无需收窄的项不写入结果表）。
  Map<int, double> _computeNarrowedFlexWidths({
    required List<int> flexIndices,
    required List<double> naturalWidths,
    required double fixedTotal,
    required double maxWidth,
  }) {
    final narrowed = <int, double>{};
    var minFlexTotal = 0.0;
    for (final idx in flexIndices) {
      minFlexTotal += math.min(naturalWidths[idx], _minFlexibleWidth);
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
            remaining -= naturalWidths[idx];
            settled.add(idx);
          }
        }
        if (settled.isEmpty) {
          final capped = math.max(0.0, share);
          for (final idx in unresolved) {
            narrowed[idx] = capped;
          }
          break;
        }
        unresolved.removeWhere(settled.contains);
      }
      return narrowed;
    }

    // 极端窄宽：柔性项收到保底宽度，再由外层统一等比缩容兜底
    for (final idx in flexIndices) {
      if (naturalWidths[idx] > _minFlexibleWidth + 0.01) {
        narrowed[idx] = _minFlexibleWidth;
      }
    }
    return narrowed;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    if (firstChild == null) return constraints.constrain(Size.zero);
    final maxWidth = constraints.maxWidth;
    if (maxWidth.isFinite && maxWidth <= 0) {
      return constraints.constrain(Size.zero);
    }

    final measureCap = maxWidth.isFinite
        ? math.max(maxWidth, _measureWidthCap)
        : _measureWidthCap;
    final probe = BoxConstraints(maxWidth: measureCap);

    final children = getChildrenAsList();
    final naturalWidths = <double>[];
    final flexIndices = <int>[];
    var unscaledWidth = 0.0;
    var unscaledHeight = 0.0;
    var fixedTotal = children.length > 1
        ? _itemGap * (children.length - 1)
        : 0.0;

    for (var i = 0; i < children.length; i++) {
      if (i > 0) unscaledWidth += _itemGap;
      final child = children[i];
      final childSize = child.getDryLayout(probe);
      naturalWidths.add(childSize.width);
      unscaledWidth += childSize.width;
      unscaledHeight = math.max(unscaledHeight, childSize.height);
      if ((child.parentData! as _MetaSlotParentData).isFlexible) {
        flexIndices.add(i);
      } else {
        fixedTotal += childSize.width;
      }
    }

    if (maxWidth.isFinite &&
        unscaledWidth > maxWidth + 0.01 &&
        flexIndices.isNotEmpty) {
      final narrowed = _computeNarrowedFlexWidths(
        flexIndices: flexIndices,
        naturalWidths: naturalWidths,
        fixedTotal: fixedTotal,
        maxWidth: maxWidth,
      );
      if (narrowed.isNotEmpty) {
        unscaledWidth = children.length > 1
            ? _itemGap * (children.length - 1)
            : 0.0;
        for (var i = 0; i < children.length; i++) {
          final targetWidth = narrowed[i];
          if (targetWidth != null) {
            final childSize = children[i].getDryLayout(
              BoxConstraints(maxWidth: targetWidth),
            );
            unscaledWidth += childSize.width;
            unscaledHeight = math.max(unscaledHeight, childSize.height);
          } else {
            unscaledWidth += naturalWidths[i];
          }
        }
      }
    }

    final scale = _computeScale(unscaledWidth, maxWidth);
    return constraints.constrain(
      Size(unscaledWidth * scale, unscaledHeight * scale),
    );
  }

  @override
  void performLayout() {
    if (firstChild == null) {
      _scale = 1.0;
      size = constraints.constrain(Size.zero);
      return;
    }

    final maxWidth = constraints.maxWidth;
    final measureCap = maxWidth.isFinite
        ? math.max(maxWidth, _measureWidthCap)
        : _measureWidthCap;
    final initial = BoxConstraints(maxWidth: measureCap);

    // 快路径：按链表直接单次 layout，不分配临时 List、不调用 getDryLayout
    var unscaledWidth = 0.0;
    var unscaledHeight = 0.0;
    var hasFlexible = false;
    var index = 0;
    var child = firstChild;
    while (child != null) {
      if (index > 0) unscaledWidth += _itemGap;
      child.layout(initial, parentUsesSize: true);
      unscaledWidth += child.size.width;
      unscaledHeight = math.max(unscaledHeight, child.size.height);
      if ((child.parentData! as _MetaSlotParentData).isFlexible) {
        hasFlexible = true;
      }
      child = childAfter(child);
      index++;
    }

    // 慢路径：仅在超宽且存在柔性项时对被收窄的柔性项重新 layout
    if (maxWidth.isFinite && unscaledWidth > maxWidth + 0.01 && hasFlexible) {
      final children = getChildrenAsList();
      final naturalWidths = <double>[];
      final flexIndices = <int>[];
      var fixedTotal = children.length > 1
          ? _itemGap * (children.length - 1)
          : 0.0;
      for (var i = 0; i < children.length; i++) {
        final w = children[i].size.width;
        naturalWidths.add(w);
        if ((children[i].parentData! as _MetaSlotParentData).isFlexible) {
          flexIndices.add(i);
        } else {
          fixedTotal += w;
        }
      }

      final narrowed = _computeNarrowedFlexWidths(
        flexIndices: flexIndices,
        naturalWidths: naturalWidths,
        fixedTotal: fixedTotal,
        maxWidth: maxWidth,
      );
      if (narrowed.isNotEmpty) {
        unscaledWidth = 0.0;
        unscaledHeight = 0.0;
        for (var i = 0; i < children.length; i++) {
          if (i > 0) unscaledWidth += _itemGap;
          final entry = children[i];
          final targetWidth = narrowed[i];
          if (targetWidth != null) {
            entry.layout(
              BoxConstraints(maxWidth: targetWidth),
              parentUsesSize: true,
            );
          }
          unscaledWidth += entry.size.width;
          unscaledHeight = math.max(unscaledHeight, entry.size.height);
        }
      }
    }

    var x = 0.0;
    var posChild = firstChild;
    var posIndex = 0;
    while (posChild != null) {
      if (posIndex > 0) x += _itemGap;
      final data = posChild.parentData! as _MetaSlotParentData;
      data.offset = Offset(x, (unscaledHeight - posChild.size.height) / 2);
      x += posChild.size.width;
      posChild = childAfter(posChild);
      posIndex++;
    }

    _scale = _computeScale(unscaledWidth, maxWidth);
    size = constraints.constrain(
      Size(unscaledWidth * _scale, unscaledHeight * _scale),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_isScaled) {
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
    if (!_isScaled) {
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
    final scaledPos = _isScaled ? position / _scale : position;
    return defaultHitTestChildren(result, position: scaledPos);
  }

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }
}
