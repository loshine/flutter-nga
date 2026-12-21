import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;

/// 阅读型内容的默认最大宽度，对应 Material 3 的 expanded 断点。
const double kReadableMaxWidth = 840;

/// 基于当前视口与 [kReadableMaxWidth] 计算正文大图的内存解码宽度上限（物理像素）。
///
/// 当 [listen] 为 `false` 时，采用不注册依赖的 [BuildContext.getInheritedWidgetOfExactType]
/// 读取一次 `MediaQueryData`，避免纯文本或一次性构造工厂的场景订阅窗口尺寸变化。
int? resolveContentImageDecodeWidthOf(
  BuildContext context, {
  String? url,
  bool listen = true,
}) {
  if (url != null && picture_utils.isGifImageUrl(url)) return null;
  final double viewportWidth;
  final double devicePixelRatio;
  if (listen) {
    viewportWidth = MediaQuery.maybeSizeOf(context)?.width ?? kReadableMaxWidth;
    devicePixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
  } else {
    final mq = context.getInheritedWidgetOfExactType<MediaQuery>()?.data;
    viewportWidth = mq?.size.width ?? kReadableMaxWidth;
    devicePixelRatio = mq?.devicePixelRatio ?? 1.0;
  }
  return picture_utils.resolveContentImageDecodeWidth(
    viewportWidth: viewportWidth,
    devicePixelRatio: devicePixelRatio,
    maxReadableWidth: kReadableMaxWidth,
  );
}

/// 把内容水平居中并限制最大宽度，用于非滚动或整体包裹的页面内容。
///
/// 滚动列表请改用 [ReadableListPadding]：滚动视图保持全宽，只把内容收窄，
/// 下拉刷新和滚动条仍可在整个宽度内操作。
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({
    super.key,
    required this.child,
    this.maxWidth = kReadableMaxWidth,
    this.alignment = Alignment.topCenter,
  });

  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// 计算让 [viewportWidth] 宽的滚动视图把内容收窄到 [maxWidth] 所需的内边距。
///
/// 结果在 [base] 的基础上，左右各补上超出部分的一半；视口不超过 [maxWidth] 时
/// 原样返回 [base]。
EdgeInsets readableListPadding(
  double viewportWidth, {
  EdgeInsets base = EdgeInsets.zero,
  double maxWidth = kReadableMaxWidth,
}) {
  final inset = math.max(0.0, (viewportWidth - maxWidth) / 2);
  if (inset == 0) return base;
  return base + EdgeInsets.symmetric(horizontal: inset);
}

/// 为滚动列表提供收窄内容用的 [EdgeInsets]，交给 `ListView.padding` 或
/// `SliverPadding` 使用。
///
/// 滚动视图本身仍占满全宽，所以下拉刷新、滚动条和拖动区域不变；列表项、
/// 分隔线和列表项背景一起收窄，不会出现内容收窄而分隔线撑满的情况。
///
/// [padding] 为空时沿用 [ListView] 默认行为，把 [MediaQuery] 的上下安全区
/// 作为基础内边距，避免因显式传入 padding 而丢掉底部安全区。
class ReadableListPadding extends StatelessWidget {
  const ReadableListPadding({
    super.key,
    required this.builder,
    this.padding,
    this.maxWidth = kReadableMaxWidth,
  });

  final Widget Function(BuildContext context, EdgeInsets padding) builder;
  final EdgeInsets? padding;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final explicitPadding = padding;
    if (explicitPadding != null) {
      return LayoutBuilder(
        builder: (context, constraints) => builder(
          context,
          readableListPadding(
            constraints.maxWidth,
            base: explicitPadding,
            maxWidth: maxWidth,
          ),
        ),
      );
    }
    final mediaPadding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = math.max(0.0, (constraints.maxWidth - maxWidth) / 2);
        return builder(
          context,
          EdgeInsets.fromLTRB(
            math.max(inset, mediaPadding.left),
            mediaPadding.top,
            math.max(inset, mediaPadding.right),
            mediaPadding.bottom,
          ),
        );
      },
    );
  }
}
