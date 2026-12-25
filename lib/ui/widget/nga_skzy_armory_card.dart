import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/ui/widget/nga_armory_frame.dart';
import 'package:flutter_nga/ui/widget/shrink_to_width.dart';

/// 深空之眼玩家卡片，布局和颜色取自网页版 `ubbcode.skzyArmory`：左侧是玩家信息，
/// 右侧是等级最高的几个修正者。
///
/// 网页版在宽度不足 500 时只显示标签原文，这里改为上下两段，放不下玩家信息时再
/// 整体缩小。
class NgaSkzyArmoryCard extends StatelessWidget {
  const NgaSkzyArmoryCard({super.key, required this.armory});

  final SkzyArmory armory;

  static const _maxWidth = 1200.0;

  @override
  Widget build(BuildContext context) {
    return ShrinkToWidth(
      minWidth: _SkzyLayout.infoWidth,
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: Container(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          margin: const EdgeInsets.symmetric(vertical: 4),
          color: const Color(0xFF55565E),
          child: ClipRect(
            // 各部分的尺寸与背景图对应，文字不随系统字号放大。
            child: MediaQuery.withNoTextScaling(
              child: CustomMultiChildLayout(
                delegate: _SkzyLayout(armory.heroAvatars.length),
                children: [
                  LayoutId(
                    id: _Slot.background,
                    child: const NgaArmoryImage(
                      '${SkzyArmory.imageBase}.jpg',
                      fit: BoxFit.fill,
                    ),
                  ),
                  LayoutId(
                    id: _Slot.decoration,
                    child: const NgaArmoryImage(
                      '${SkzyArmory.imageBase}_sub3.png',
                    ),
                  ),
                  LayoutId(id: _Slot.info, child: _buildInfo()),
                  for (final (index, url) in armory.heroAvatars.indexed)
                    LayoutId(id: index, child: _HeroAvatar(url)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfo() {
    const textColor = Color(0xFFEEEEEE);
    return DefaultTextStyle(
      style: const TextStyle(
        color: textColor,
        fontSize: 12,
        fontWeight: FontWeight.bold,
        height: 1.2,
      ),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      child: Stack(
        children: [
          const Positioned(
            left: 0,
            top: 3,
            width: 244,
            height: 56,
            child: NgaArmoryImage('${SkzyArmory.imageBase}_sub1.png'),
          ),
          Positioned(
            left: 0,
            top: 0,
            width: 235,
            height: 40,
            child: Row(
              spacing: 5,
              children: [
                SizedBox.square(
                  dimension: 40,
                  child: switch (armory.avatarUrl) {
                    final url? => NgaArmoryImage(url),
                    _ => null,
                  },
                ),
                Expanded(
                  child: Text(
                    armory.name,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 6,
            top: 38,
            width: 60,
            height: 20,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'lv${armory.level}',
                style: const TextStyle(color: Color(0xFFFFC34D)),
              ),
            ),
          ),
          Positioned(
            left: 66,
            top: 38,
            height: 20,
            child: Center(child: Text('UID:${armory.uid}')),
          ),
          _buildStat(6, 60, '游戏天数\u2003\u2003${armory.days}'),
          _buildStat(124, 60, '成就达成\u2003\u2003${armory.achievements}'),
          _buildStat(51, 86, '修正者数量\u2003${armory.heroCount}'),
        ],
      ),
    );
  }

  static Widget _buildStat(double left, double top, String text) {
    return Positioned(
      left: left,
      top: top,
      width: 118,
      height: 21,
      child: Stack(
        children: [
          const Positioned(
            left: 0,
            top: 0,
            width: 107,
            height: 21,
            child: NgaArmoryImage('${SkzyArmory.imageBase}_sub2.png'),
          ),
          Positioned.fill(
            left: 8,
            child: Align(alignment: Alignment.centerLeft, child: Text(text)),
          ),
        ],
      ),
    );
  }
}

/// 六边形的修正者头像，外圈是边框图片。
class _HeroAvatar extends StatelessWidget {
  const _HeroAvatar(this.url);

  final String? url;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: NgaArmoryImage(
            '${SkzyArmory.imageBase}_sub4.png',
            fit: BoxFit.cover,
          ),
        ),
        Positioned.fill(
          left: _SkzyLayout.gap,
          top: _SkzyLayout.gap + 1,
          right: _SkzyLayout.gap,
          bottom: _SkzyLayout.gap,
          child: ClipPath(
            clipper: const _HexagonClipper(),
            child: ColoredBox(
              color: const Color(0xFFBBBBBB),
              child: switch (url) {
                final url? => NgaArmoryImage(url, fit: BoxFit.cover),
                _ => null,
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 尖角朝上的正六边形，按宽度计算大小，在高度上居中。
class _HexagonClipper extends CustomClipper<Path> {
  const _HexagonClipper();

  @override
  Path getClip(Size size) {
    final side = size.width / sqrt(3);
    final top = (size.height - side * 2) / 2;
    return Path()..addPolygon([
      Offset(size.width / 2, top),
      Offset(size.width, top + side / 2),
      Offset(size.width, top + side * 1.5),
      Offset(size.width / 2, top + side * 2),
      Offset(0, top + side * 1.5),
      Offset(0, top + side / 2),
    ], true);
  }

  @override
  bool shouldReclip(_HexagonClipper oldClipper) => false;
}

enum _Slot { background, decoration, info }

/// 修正者的编号从 0 开始，作为各自的 [LayoutId]。
///
/// 不用 `LayoutBuilder`：卡片可能在表格里，表格要查询自然尺寸。
class _SkzyLayout extends MultiChildLayoutDelegate {
  _SkzyLayout(this.heroCount);

  final int heroCount;

  static const gap = 5.0;
  static const _height = 120.0;
  static const infoWidth = 260.0;
  static const _padding = 6.0;
  static const _innerHeight = _height - _padding * 2;

  /// 不小于这个宽度时与网页版一样左右排列。
  static const _wideWidth = 500.0;
  static const _backgroundSize = Size(1200, 150);
  static const _decorationSize = Size(91, 23);

  bool _isWide(double width) => width >= _wideWidth;

  /// 修正者在 [width] 宽的区域里的大小，以及是否交错排成一行（否则每行 4 个，
  /// 第二行错开半个）。
  ({Size size, bool isZigzag}) _heroLayout(double width) {
    final isZigzag = heroCount > 0 && width / heroCount >= 72;
    final maxHeight = isZigzag ? _innerHeight * 0.75 : _innerHeight * 4 / 7;
    final slot = isZigzag ? width / heroCount : width / 4.5;
    final heroWidth = min(slot - gap, maxHeight * cos(pi / 6));
    return (size: Size(heroWidth, heroWidth / cos(pi / 6)), isZigzag: isZigzag);
  }

  /// 相对修正者区域左上角的位置。
  Offset _heroOffset(int index, ({Size size, bool isZigzag}) layout) {
    final (:size, :isZigzag) = layout;
    final step = size.width + gap;
    if (isZigzag) {
      return Offset(index * step, index.isOdd ? _innerHeight / 4 : 0);
    }
    final isSecondRow = index >= 4;
    return Offset(
      index % 4 * step + (isSecondRow ? size.width / 2 : 0),
      isSecondRow ? size.height * 0.75 + 1 : 0,
    );
  }

  @override
  Size getSize(BoxConstraints constraints) {
    // 表格询问自然宽度时没有上限，按上下两段的宽度回答。
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : infoWidth;
    var height = _height;
    if (!_isWide(width) && heroCount > 0) {
      final layout = _heroLayout(width - _padding);
      height += _padding + layout.size.height;
      if (layout.isZigzag ? heroCount > 1 : heroCount > 4) {
        height += _heroOffset(layout.isZigzag ? 1 : 4, layout).dy;
      }
    }
    return constraints.constrain(Size(width, height));
  }

  @override
  void performLayout(Size size) {
    final isWide = _isWide(size.width);
    // 网页版的背景图不缩放，垂直居中；上下两段时比图片高，放大到盖满。
    final scale = max(1.0, size.height / _backgroundSize.height);
    layoutChild(
      _Slot.background,
      BoxConstraints.tight(_backgroundSize * scale),
    );
    positionChild(
      _Slot.background,
      Offset(0, (size.height - _backgroundSize.height * scale) / 2),
    );
    layoutChild(_Slot.decoration, BoxConstraints.tight(_decorationSize));
    positionChild(
      _Slot.decoration,
      Offset(size.width - _decorationSize.width, 3),
    );
    layoutChild(
      _Slot.info,
      BoxConstraints.tight(const Size(infoWidth, _height)),
    );
    positionChild(_Slot.info, Offset.zero);

    final origin = isWide
        ? const Offset(infoWidth, _padding)
        : const Offset(_padding, _height);
    final layout = _heroLayout(size.width - origin.dx);
    for (var i = 0; i < heroCount; i++) {
      layoutChild(i, BoxConstraints.tight(layout.size));
      positionChild(i, origin + _heroOffset(i, layout));
    }
  }

  @override
  bool shouldRelayout(_SkzyLayout oldDelegate) =>
      oldDelegate.heroCount != heroCount;
}
