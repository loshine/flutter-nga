import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/app_icons.dart';
import 'package:flutter_nga/ui/widget/finite_width.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

/// 相册 `[album]`：标题栏显示张数，多张图片排成方形缩略图网格，点开后可在
/// 相册内连续翻看。
class NgaAlbum extends StatelessWidget {
  const NgaAlbum({
    super.key,
    required this.title,
    required this.images,
    this.body,
  });

  /// 网格最多显示的格数，多出的图片折叠在最后一格。
  static const maxTiles = 9;

  final String? title;

  /// 相册里的图片地址；不足两张时由 [body] 按普通图片显示。
  final List<String> images;

  /// 网格之外的内容：说明文字、视频、单张图片等。
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final text = (title ?? '').trim();
    final body = this.body;
    return FiniteWidth(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(
            isApple ? Dimen.radiusS : Dimen.radiusM,
          ),
          border: Border.all(
            color: isApple
                ? theme.dividerColor.withValues(alpha: 0.8)
                : colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(
                  AppIcons.resolve(context, Icons.image_outlined),
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                Expanded(
                  child: Text(
                    text.isEmpty ? '相册' : text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (images.isNotEmpty)
                  SelectionContainer.disabled(
                    child: Text(
                      '${images.length} 张',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            if (body != null)
              Align(alignment: AlignmentDirectional.centerStart, child: body),
            if (images.length > 1)
              SelectionContainer.disabled(
                child: _AlbumGrid(
                  children: [
                    for (var i = 0; i < math.min(images.length, maxTiles); i++)
                      _AlbumTile(images: images, index: i),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({required this.images, required this.index});

  final List<String> images;
  final int index;

  @override
  Widget build(BuildContext context) {
    final url = images[index];
    final remaining = index == NgaAlbum.maxTiles - 1
        ? images.length - index
        : 1;
    final collapsed = remaining > 1;
    return Semantics(
      button: true,
      label: collapsed
          ? '其余 $remaining 张图片'
          : '第 ${index + 1} 张图片，共 ${images.length} 张',
      hint: '查看大图',
      excludeSemantics: true,
      onTap: () => _open(context),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Dimen.radiusXS),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _TileImage(
              url: picture_utils.resolveNgaThumbUrl(url),
              fallbackUrl: picture_utils.getOriginalUrl(url),
              showIcon: !collapsed,
            ),
            if (collapsed)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.55),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '+$remaining',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: Colors.white),
                    ),
                  ),
                ),
              ),
            // 水波纹盖在图片上方。
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: () => _open(context)),
            ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context) =>
      Routes.openAlbumPreview(context, images, index);
}

/// 格子里的图片：先加载缩略图 [url]，服务器没有时改用原图 [fallbackUrl]。
class _TileImage extends StatelessWidget {
  const _TileImage({
    required this.url,
    required this.fallbackUrl,
    required this.showIcon,
  });

  final String url;
  final String fallbackUrl;

  /// 加载中和失败时是否显示占位图标。
  final bool showIcon;

  @override
  Widget build(BuildContext context) =>
      _buildImage(context, url, canFallBack: url != fallbackUrl);

  Widget _buildImage(
    BuildContext context,
    String url, {
    bool canFallBack = false,
  }) {
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      memCacheWidth: picture_utils.resolveImageMemCacheExtent(
        240,
        MediaQuery.devicePixelRatioOf(context),
        url: url,
      ),
      placeholder: (_, _) =>
          _TilePlaceholder(icon: showIcon ? Icons.image_outlined : null),
      errorWidget: (context, _, _) => canFallBack
          ? _buildImage(context, fallbackUrl)
          : _TilePlaceholder(
              icon: showIcon ? Icons.broken_image_outlined : null,
            ),
    );
  }
}

class _TilePlaceholder extends StatelessWidget {
  const _TilePlaceholder({this.icon});

  /// 为 null 时只显示底色，给「+N」让出位置。
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final icon = this.icon;
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: icon == null
          ? null
          : Icon(
              AppIcons.resolve(context, icon),
              color: colorScheme.onSurfaceVariant,
            ),
    );
  }
}

/// 方格网格：至少三列，宽屏按 [_maxExtent] 增加列数。
///
/// 不用 `GridView` / `LayoutBuilder`，它们不支持表格测量列宽时的固有尺寸计算。
class _AlbumGrid extends MultiChildRenderObjectWidget {
  const _AlbumGrid({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAlbumGrid(Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, _RenderAlbumGrid renderObject) {
    renderObject.textDirection = Directionality.of(context);
  }
}

class _AlbumGridParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderAlbumGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _AlbumGridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _AlbumGridParentData> {
  _RenderAlbumGrid(this._textDirection);

  static const _minColumns = 3;
  static const _gap = 4.0;
  static const _minExtent = 40.0;
  static const _maxExtent = 160.0;

  TextDirection _textDirection;

  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  static double _widthOf(double extent) =>
      extent * _minColumns + _gap * (_minColumns - 1);

  ({int columns, double extent}) _metrics(double width) {
    final columns = math.max(
      _minColumns,
      ((width + _gap) / (_maxExtent + _gap)).floor(),
    );
    return (
      columns: columns,
      extent: math.max(0, (width - _gap * (columns - 1)) / columns),
    );
  }

  double _heightFor(double width) {
    final (:columns, :extent) = _metrics(width);
    final rows = (childCount / columns).ceil();
    return rows == 0 ? 0 : rows * (extent + _gap) - _gap;
  }

  double _widthFor(BoxConstraints constraints) =>
      constraints.hasBoundedWidth ? constraints.maxWidth : _widthOf(_maxExtent);

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _AlbumGridParentData) {
      child.parentData = _AlbumGridParentData();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) => _widthOf(_minExtent);

  @override
  double computeMaxIntrinsicWidth(double height) => _widthOf(_maxExtent);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _heightFor(width.isFinite ? width : _widthOf(_maxExtent));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final width = _widthFor(constraints);
    return constraints.constrain(Size(width, _heightFor(width)));
  }

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
    final (:columns, :extent) = _metrics(size.width);
    var index = 0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(BoxConstraints.tight(Size.square(extent)));
      final left = index % columns * (extent + _gap);
      (child.parentData! as _AlbumGridParentData).offset = Offset(
        _textDirection == TextDirection.ltr ? left : size.width - extent - left,
        index ~/ columns * (extent + _gap),
      );
      index++;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
