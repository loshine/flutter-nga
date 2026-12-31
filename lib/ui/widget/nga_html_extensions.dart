import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_nga/data/entity/hs_deck.dart';
import 'package:flutter_nga/data/entity/lor_deck.dart';
import 'package:flutter_nga/providers/media/inline_video_playback_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/widget/adaptive/adaptive_controls.dart';
import 'package:flutter_nga/ui/widget/collapse_widget.dart';
import 'package:flutter_nga/ui/widget/dark_media_dim.dart';
import 'package:flutter_nga/ui/widget/finite_width.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/nga_achieve_card.dart';
import 'package:flutter_nga/ui/widget/nga_album.dart';
import 'package:flutter_nga/ui/widget/nga_armory_card.dart';
import 'package:flutter_nga/ui/widget/nga_audio_card.dart';
import 'package:flutter_nga/ui/widget/nga_bilibili_button.dart';
import 'package:flutter_nga/ui/widget/nga_bilibili_video.dart';
import 'package:flutter_nga/ui/widget/nga_code_block.dart';
import 'package:flutter_nga/ui/widget/nga_emoticon_image.dart';
import 'package:flutter_nga/ui/widget/nga_float_layout.dart';
import 'package:flutter_nga/ui/widget/nga_headline.dart';
import 'package:flutter_nga/ui/widget/nga_hs_deck_card.dart';
import 'package:flutter_nga/ui/widget/nga_lor_deck_card.dart';
import 'package:flutter_nga/ui/widget/nga_topic_button.dart';
import 'package:flutter_nga/ui/widget/nga_video_player.dart';
import 'package:flutter_nga/ui/widget/readable_width.dart';
import 'package:flutter_nga/ui/widget/stretched_table.dart';
import 'package:flutter_nga/ui/widget/username_text.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/bilibili_video.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/page_storage_slot.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';
import 'package:flutter_nga/utils/parser/float_groups.dart';
import 'package:flutter_nga/utils/parser/nga_crypt.dart';
import 'package:flutter_nga/utils/picture_utils.dart' as picture_utils;
import 'package:flutter_nga/utils/route.dart';

/// NGA 帖子 / 评论通用的 HTML 渲染入口。
///
/// 负责把 `NgaContentParser` 的输出交给 flutter_widget_from_html_core：
/// - 自定义标签（`nga_quote` / `nga_dice` / `album` / `collapse` / `nga_headline` /
///   `nga_crypt` / `nga_audio` / `nga_video` / `nga_bilibili` / `nga_dict` / `nga_emoticon` /
///   `nga_img_button` / `nga_topic_button` / `nga_bilibili_button` / `nga_floats` / `nga_achieve` /
///   `nga_armory` / `nga_hs_deck` / `nga_lor_deck`）由 [NgaHtmlWidgetFactory] 与 [_buildEmoticonWidget] 处理；
/// - 样式统一走 `customStylesBuilder`，颜色取自 material_ui 主题；
/// - 链接点击交给 [Routes.onLinkTap]。
///
/// 未注册的标签沿用 fwfh 的默认行为：按行内元素渲染其子节点。
class NgaHtml extends StatelessWidget {
  const NgaHtml(
    this.html, {
    super.key,
    this.textStyle,
    this.decorateBlocks = true,
    this.horizontalPadding = 0,
    this.storageScope,
  });

  final String html;

  /// 根节点文字样式（字号、行高、颜色、整体装饰）。
  final TextStyle? textStyle;

  /// 是否给引用块 / 表格加背景与边框（帖子正文开启，评论沿用默认外观）。
  final bool decorateBlocks;

  /// 正文左右内边距。大于 0 时，顶层横向可滚动表格会铺满全宽并把该留白
  /// 放进滚动内容内部，让横向滑动时内容可以顺畅滚到屏幕边缘；其余正文仍
  /// 保持相同的左右边距。
  final double horizontalPadding;

  /// 用于在 [PageStorage] 中区分不同楼层/区块内折叠块状态的稳定作用域。
  final Object? storageScope;

  /// iOS / macOS、Windows 没有名为 `monospace` 的字体，先列出系统自带的等宽字体。
  static const _codeFontFamily = 'Menlo, Consolas, monospace';

  static final _tableTagPattern = RegExp(r'<table\b', caseSensitive: false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final primary = cssColor(colorScheme.primary);
    final divider =
        '1px solid ${cssColor(isApple ? theme.dividerColor : colorScheme.outlineVariant)}';
    final unknownColor = theme.textTheme.bodySmall?.color?.withValues(
      alpha: 0.75,
    );
    final useBleedLayout =
        horizontalPadding > 0 && _tableTagPattern.hasMatch(html);
    final (:maxWidth, :devicePixelRatio) = resolveContentImageMetricsOf(
      context,
    );
    final effectiveStorageScope =
        storageScope ?? Object.hash(html, decorateBlocks);

    final widget = HtmlWidget(
      html,
      key: ValueKey(effectiveStorageScope),
      textStyle: textStyle,
      // 引用、表格等底色取自主题；文字颜色固定时（如发帖特效），仅靠 textStyle 不会在
      // 切换主题后重建。
      rebuildTriggers: [colorScheme],
      // 全项目统一使用 material_ui，直接指定模式跳过 auto 下的双主题查找。
      materialThemeMode: MaterialThemeMode.materialUi,
      // 长楼层（>1 万字符）默认会异步构建，列表里会先占位再跳变高度；与旧版一致保持同步。
      buildAsync: false,
      renderMode: useBleedLayout
          ? _BleedColumnMode(horizontalPadding)
          : RenderMode.column,
      factoryBuilder: () => NgaHtmlWidgetFactory(
        horizontalPadding: useBleedLayout ? horizontalPadding : 0,
        maxImageDecodeWidth: maxWidth,
        devicePixelRatio: devicePixelRatio,
        storageScope: effectiveStorageScope,
        decorateBlocks: decorateBlocks,
      ),
      customStylesBuilder: (element) {
        switch (element.localName) {
          case 'nga_dict':
            return {
              'color': primary,
              'text-decoration-line': 'underline',
              'text-decoration-style': 'dotted',
              'text-decoration-color': primary,
            };
          case 'hr':
            return {'margin': '8px 0', 'border-top': divider};
          case 'h3' || 'h5':
            // 与网页版一致，标题下面带一条分隔线。
            return {
              'font-size': '1.17em',
              'margin': '12px 0 8px',
              'padding-bottom': '4px',
              'border-bottom': divider,
            };
          case 'sup' || 'sub':
            return {'font-size': '0.7em'};
          case 'ul' || 'ol':
            return {'padding-inline-start': '24px'};
          case 'a' when _isOnCarousel(element):
            return {
              'color': cssColor(NgaHeadlineCarousel.captionColor),
              'text-decoration': 'none',
            };
          case 'a' when element.classes.contains(ngaMentionClass):
            return {'font-weight': 'bold', 'text-decoration': 'none'};
          case 'nga_headline_slide':
            return {
              // 浅色字只用在图片的深色遮罩上，没有图片时沿用正文颜色。
              if (_isOnCarousel(element))
                'color': cssColor(NgaHeadlineCarousel.captionColor),
              'font-size': '18px',
              'font-weight': 'bold',
            };
          case 'nga_achieve':
            return {
              'text-align': 'center',
              'font-size': '12px',
              'line-height': '1.4',
              'color': cssColor(NgaAchieveCard.textColor),
            };
          case 'div'
              when element.parent?.localName == 'nga_achieve' &&
                  element.classes.contains('title'):
            return {
              'color': cssColor(NgaAchieveCard.titleColor),
              'font-size': '14px',
              'line-height': '22px',
              'font-weight': 'bold',
              // 窄屏放不下时换行，第二行超出图片的深色标题条，靠阴影衬托。
              'text-shadow': '0 0 3px #000000',
              'margin-bottom': '5px',
            };
          case 'pre':
            return {
              'margin': '8px 0',
              'font-family': _codeFontFamily,
              'white-space': 'pre',
            };
          case 'code':
            return {'font-family': _codeFontFamily};
          case 'tr' when element.classes.contains('th'):
            // [tr th] 表头行
            return {'font-weight': 'bold'};
        }
        if (element.classes.contains('ubb-unknown')) {
          return {
            'font-family': 'monospace',
            if (unknownColor != null) 'color': cssColor(unknownColor),
          };
        }
        if (!decorateBlocks) return null;
        final border = '1px solid ${cssColor(colorScheme.outlineVariant)}';
        switch (element.localName) {
          case 'blockquote':
            // 引用常常只有一行，圆角比其他卡片小一级；嵌套时内外层交替底色，
            // 内层圆角再小一级，避免两层糊在一起。
            final depth = _quoteDepth(element);
            // 旁边有浮动时，底色和内边距由 [_NgaFloatQuote] 处理。
            if (_spansFloats(element)) return {'margin': '4px 0'};
            return {
              'margin': '4px 0',
              'padding': '${_quotePadding.top}px ${_quotePadding.left}px',
              'border-radius': '${_quoteRadius(depth)}px',
              'background-color': cssColor(_quoteColor(colorScheme, depth)),
            };
          case 'table':
            return {
              'margin': '8px 0',
              if (!_isNoBorderTable(element)) 'border': border,
              'border-collapse': 'collapse',
            };
          case 'td':
            return {
              'padding': '8px',
              if (!_isNoBorderTable(_closestTable(element))) 'border': border,
            };
        }
        return null;
      },
      onTapUrl: (url) {
        Routes.onLinkTap(context, url);
        return true;
      },
    );

    if (horizontalPadding > 0 && !useBleedLayout) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        child: widget,
      );
    }
    final fontSize =
        textStyle?.fontSize ??
        DefaultTextStyle.of(context).style.fontSize ??
        kDefaultFontSize;
    return TableCanvas(
      width: MediaQuery.textScalerOf(context).scale(fontSize) * 60,
      child: widget,
    );
  }
}

bool _isBleedWidget(Widget? widget) {
  var current = widget;
  while (current is CssBlock) {
    current = current.child;
  }
  return current is _BleedPassthrough;
}

class _BleedPassthrough extends StatelessWidget {
  const _BleedPassthrough({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _BleedColumnMode extends RenderMode {
  const _BleedColumnMode(this.horizontalPadding);

  final double horizontalPadding;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _BleedColumnMode && other.horizontalPadding == horizontalPadding;

  @override
  int get hashCode => horizontalPadding.hashCode;

  @override
  Widget buildBodyWidget(
    WidgetFactory wf,
    BuildContext context,
    List<Widget> children,
  ) {
    final built = wf.buildColumnWidget(context, children);
    if (horizontalPadding <= 0 || _isBleedWidget(built)) {
      return built;
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: built,
    );
  }
}

/// 列宽相加的浮点误差会让刚好放得下的表格多出约 1e-13 的可滚动距离，里层表格
/// 因此抢走拖动手势，外层滑不动；这样的距离当作不能滚动。
class _TableScrollPhysics extends ClampingScrollPhysics {
  const _TableScrollPhysics({super.parent});

  @override
  _TableScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _TableScrollPhysics(parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      position.maxScrollExtent - position.minScrollExtent > 0.01 &&
      super.shouldAcceptUserOffset(position);
}

/// 表格底色，铺满整张表格：写在 `td` 上的话，某一行单元格比其他行少时空位会露出
/// 后面的颜色，像是短了一截；写在 `table` 上则会画到横向滚动区域外面。
class _TableBackground extends StatelessWidget {
  const _TableBackground({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerLowest
        .withValues(alpha: 0.6),
    child: child,
  );
}

/// `[table noborder]` 生成的表格。
bool _isNoBorderTable(dom.Element? table) =>
    table != null && table.classes.contains('noborder');

/// 从近到远的祖先元素。
Iterable<dom.Element> _ancestorsOf(dom.Element element) sync* {
  for (var e = element.parent; e != null; e = e.parent) {
    yield e;
  }
}

const _carouselClass = 'carousel';

/// 是否叠在 [NgaHeadlineCarousel] 的图片上。
bool _isOnCarousel(dom.Element element) =>
    _ancestorsOf(element).any((e) => e.classes.contains(_carouselClass));

/// 外面还套着几层引用（`[quote]` 或回复引用卡），最外层为 0。
int _quoteDepth(dom.Element element) =>
    _ancestorsOf(element)
        .where((e) => e.localName == 'blockquote' || e.localName == 'nga_quote')
        .length;

const _quotePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

double _quoteRadius(int depth) => depth > 0 ? Dimen.radiusXS : Dimen.radiusS;

Color _quoteColor(ColorScheme colorScheme, int depth) => depth.isEven
    ? colorScheme.surfaceContainerHigh
    : colorScheme.surfaceContainerLow;

/// 是否直接排在 `[l]` / `[r]` 浮动旁边（中间可以隔着对齐用的 `<div>`），这样的框
/// 要占满整行、垫在浮动下面。
bool _spansFloats(dom.Element element) =>
    _ancestorsOf(element)
        .skipWhile((e) => e.localName == 'div')
        .firstOrNull
        ?.localName ==
    'nga_floats';

dom.Element? _closestTable(dom.Element element) =>
    _ancestorsOf(element).where((e) => e.localName == 'table').firstOrNull;

/// 把 [Color] 转成 csslib 能解析的 `rgba()`。
@visibleForTesting
String cssColor(Color color) {
  int channel(double value) => (value * 255).round().clamp(0, 255);
  final alpha = color.a.toStringAsFixed(3);
  return 'rgba(${channel(color.r)}, ${channel(color.g)}, ${channel(color.b)}, $alpha)';
}

/// 行内表情：`<nga_emoticon src height descent>`，加载失败或缺 src 时回退为
/// `[表情]`。
///
/// 与网页版一致按原图尺寸显示：高度取 `height`（图片原始高度），宽度随图片比例；
/// 缺 `height` 时按图片自身尺寸。垂直方向对齐文字基线，底边再下沉 `descent`
/// （网页的 `vertical-align` 负值）。
///
/// 用 [CachedNetworkImage] 走磁盘缓存，App 重启后不必重新下载。加载中显示与
/// 高度相同的透明正方形占位：OctoImage 的占位不受 `height` 约束，默认的空
/// `Container` 在行内会撑满整行宽度；正方形保证行高不跳，宽度也接近多数表情。
/// 占位和图片都没有文字基线，[EmoticonBaseline] 按同一个 `descent` 对齐，
/// 加载前后位置一致；失败时的 `[表情]` 沿用文字自身基线。关掉淡入淡出，
/// 避免占位在淡出期间把宽度撑在正方形上，也让缓存命中的表情直接出现。
Widget? _buildEmoticonWidget(dom.Element element, {double? devicePixelRatio}) {
  if (element.localName != 'nga_emoticon') return null;
  final src = element.attributes['src'];
  if (src == null || src.isEmpty) {
    return const InlineCustomWidget(child: Text('[表情]'));
  }
  final height = double.tryParse(element.attributes['height'] ?? '');
  final memCacheHeight = (height != null && devicePixelRatio != null)
      ? picture_utils.resolveImageMemCacheExtent(
          height,
          devicePixelRatio,
          url: src,
        )
      : null;
  return InlineCustomWidget(
    child: EmoticonBaseline(
      descent: double.tryParse(element.attributes['descent'] ?? '') ?? 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: NgaEmoticonImage(
          url: src,
          height: height,
          memCacheHeight: memCacheHeight,
          disableFade: true,
          placeholder: SizedBox.square(dimension: height ?? 0),
          errorWidget: const Text('[表情]'),
        ),
      ),
    ),
  );
}

/// 让没有文字基线的子组件（图片）以「距底部 [descent]」处作为基线，
/// 等价于 CSS 的 `vertical-align: -descent`。子组件自带基线（如加载失败时的
/// 占位文字）时沿用其基线。
@visibleForTesting
class EmoticonBaseline extends SingleChildRenderObjectWidget {
  const EmoticonBaseline({
    super.key,
    required this.descent,
    required super.child,
  });

  final double descent;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderEmoticonBaseline(descent);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderEmoticonBaseline renderObject,
  ) {
    renderObject.descent = descent;
  }
}

/// [EmoticonBaseline] 的渲染对象。
class RenderEmoticonBaseline extends RenderProxyBox {
  RenderEmoticonBaseline(this._descent);

  double _descent;

  set descent(double value) {
    if (value == _descent) return;
    _descent = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      child?.getDistanceToActualBaseline(baseline) ?? size.height - _descent;

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) =>
      child?.getDryBaseline(constraints, baseline) ??
      getDryLayout(constraints).height - _descent;
}

/// 注册 NGA 自定义块级标签，并把图片加载 / 失败占位换成 material_ui 组件。
class NgaHtmlWidgetFactory extends WidgetFactory {
  NgaHtmlWidgetFactory({
    this.horizontalPadding = 0,
    this.maxImageDecodeWidth,
    this.devicePixelRatio,
    this.storageScope,
    this.decorateBlocks = true,
  });

  final double horizontalPadding;

  /// 同 [NgaHtml.decorateBlocks]。
  final bool decorateBlocks;

  /// 正文网络图片的解码宽度上限（物理像素）；为 null 时按原图解码。
  final int? maxImageDecodeWidth;

  /// 当前设备的像素密度，用于按实际物理像素计算行内表情解码上限；为 null 时不加限制。
  final double? devicePixelRatio;

  /// 折叠块 / 手动展图 / 加密块 / 横滑容器的状态持久化作用域，与文档内出现序号组合为唯一 [PageStorage] 标识。
  final Object? storageScope;

  Map<String, int>? _slotCounters;
  Map<String, Expando<int>>? _slotIndices;

  /// 按出现顺序为同类型元素分配文档内稳定序号。
  ///
  /// `collapse` / `nga_crypt` 等块级标签的 `onRenderBlock` 在嵌套场景下可能自底向上触发，
  /// 因此必须在自顶向下的 `parse()` 阶段先调用本方法预编号，再于渲染阶段以
  /// `assignIfMissing: false` 读取，保证同一文档重建时各块序号一致。
  int _assignSlotIndex(String kind, dom.Element element) {
    final indices = (_slotIndices ??= {})[kind] ??= Expando<int>();
    final existing = indices[element];
    if (existing != null) return existing;
    final counters = _slotCounters ??= {};
    final next = counters[kind] ?? 0;
    counters[kind] = next + 1;
    indices[element] = next;
    return next;
  }

  Object? _scopedStorageKey(
    String kind,
    dom.Element element, {
    bool assignIfMissing = true,
    Object? extra,
  }) {
    final scope = storageScope;
    if (scope == null) return null;
    final index = assignIfMissing
        ? _assignSlotIndex(kind, element)
        : _slotIndices?[kind]?[element];
    if (index == null) return null;
    return extra == null ? (kind, scope, index) : (kind, scope, index, extra);
  }

  @override
  void reset(State state) {
    super.reset(state);
    _slotCounters?.clear();
  }

  @override
  Widget? customWidgetBuilder(dom.Element element) {
    if (element.localName == 'nga_img_button') {
      final src = element.attributes['src']?.trim();
      if (src == null || src.isEmpty) {
        return const InlineCustomWidget(child: Text('[图片]'));
      }
      final sizeLabel = element.attributes['size']?.trim();
      return InlineCustomWidget(
        child: _NgaManualImage(
          url: src,
          sizeLabel: (sizeLabel == null || sizeLabel.isEmpty)
              ? null
              : sizeLabel,
          insideLink: NgaHtmlWidgetFactory.isInsideLink(element),
          memCacheWidth: picture_utils.isGifImageUrl(src)
              ? null
              : maxImageDecodeWidth,
          storageKey: _scopedStorageKey('nga_manual_img', element),
          loadingShapeSeed: _assignSlotIndex('nga_image_loading', element),
        ),
      );
    }
    if (element.localName == 'nga_topic_button') {
      final tid = int.tryParse(element.attributes['tid'] ?? '');
      if (tid != null) {
        return InlineCustomWidget(child: NgaTopicButton(tid: tid));
      }
    }
    // Linux 不能在应用内播放，点链接本身就会打开浏览器。
    if (element.localName == 'nga_bilibili_button' &&
        isInlineVideoSupportedPlatform()) {
      final video = BilibiliVideoRef.tryParse(element.attributes['src']);
      if (video != null) {
        return InlineCustomWidget(child: NgaBilibiliButton(video: video));
      }
    }
    return _buildEmoticonWidget(element, devicePixelRatio: devicePixelRatio) ??
        super.customWidgetBuilder(element);
  }

  BuildOp? _quoteOp;
  BuildOp? _diceOp;
  BuildOp? _collapseOp;
  BuildOp? _headlineOp;
  BuildOp? _headlineSlideOp;
  BuildOp? _headlineItemOp;
  BuildOp? _floatsOp;
  BuildOp? _floatQuoteOp;
  BuildOp? _floatOp;
  BuildOp? _achieveOp;
  BuildOp? _armoryOp;
  BuildOp? _hsDeckOp;
  BuildOp? _lorDeckOp;
  BuildOp? _codeOp;
  BuildOp? _cryptOp;
  BuildOp? _audioOp;
  BuildOp? _videoOp;
  BuildOp? _bilibiliOp;
  BuildOp? _dictOp;
  BuildOp? _bleedMarkerOp;
  BuildOp? _nestedTableOp;

  final _bleedContainerCache = Expando<bool>();

  /// 相册里不再按正文显示的节点：进入网格的图片，以及它们留下的多余换行。
  final _albumHidden = Expando<bool>();

  /// 相册内这些元素里的图片留在原处，不进入网格。
  static const _albumOpaqueTags = {
    'a',
    'album',
    'blockquote',
    'collapse',
    'nga_crypt',
    'nga_headline',
    'nga_quote',
    'table',
  };

  /// 返回相册里的图片地址；不少于两张时图片改由网格显示，从正文里去掉。
  List<String> _prepareAlbum(dom.Element album) {
    final images = <dom.Element>[];
    final containers = <dom.Element>{album};
    void collect(dom.Element parent) {
      for (final child in parent.children) {
        if (child.localName == 'img') {
          if ((child.attributes['src'] ?? '').isEmpty) continue;
          images.add(child);
          containers.add(parent);
        } else if (!_albumOpaqueTags.contains(child.localName)) {
          collect(child);
        }
      }
    }

    collect(album);
    if (images.length > 1) {
      for (final image in images) {
        _albumHidden[image] = true;
      }
    }
    containers.forEach(_hideAlbumBreaks);
    return [for (final e in images) e.attributes['src']!];
  }

  /// 去掉首尾的换行；图片移走后，两段文字之间只留一个换行。
  void _hideAlbumBreaks(dom.Element container) {
    var breaks = <dom.Element>[];
    var hasContent = false;
    var skippedImage = false;
    void hide(Iterable<dom.Element> elements) {
      for (final element in elements) {
        _albumHidden[element] = true;
      }
    }

    for (final node in container.nodes) {
      if (node is dom.Text && node.text.trim().isEmpty) continue;
      if (node is dom.Element) {
        if (_albumHidden[node] == true) {
          skippedImage = true;
          continue;
        }
        if (node.localName == 'br') {
          breaks.add(node);
          continue;
        }
      }
      if (!hasContent) {
        hide(breaks);
      } else if (skippedImage) {
        hide(breaks.skip(1));
      }
      breaks = [];
      hasContent = true;
      skippedImage = false;
    }
    hide(breaks);
  }

  /// 取出每条头条的图片地址，图片由 [NgaHeadlineCarousel] 显示，不再留在标题里；
  /// 有条目没有图片（无图模式）时返回 null。
  static List<String>? _takeSlideImages(dom.Element slides) {
    final images = [
      for (final slide in slides.children) slide.querySelector('img'),
    ].nonNulls.toList();
    if (images.isEmpty || images.length != slides.children.length) return null;
    for (final image in images) {
      image.remove();
    }
    return [for (final image in images) image.attributes['src'] ?? ''];
  }

  static const _transparentContainers = {
    'html',
    'body',
    'div',
    'center',
    'section',
    'main',
    'article',
  };

  static final _boxStylePattern = RegExp(
    r'(?<![-\w])(?:border|background|padding|margin)\s*:',
    caseSensitive: false,
  );

  bool _isTransparentContainer(dom.Element element) {
    if (!_transparentContainers.contains(element.localName)) return false;
    final style = element.attributes['style'];
    return style == null || !_boxStylePattern.hasMatch(style);
  }

  bool _isBleedContainer(dom.Element element) {
    final cached = _bleedContainerCache[element];
    if (cached != null) return cached;
    if (!_isTransparentContainer(element)) {
      return _bleedContainerCache[element] = false;
    }
    for (final child in element.children) {
      if (child.localName == 'table' || _isBleedContainer(child)) {
        return _bleedContainerCache[element] = true;
      }
    }
    return _bleedContainerCache[element] = false;
  }

  bool _isTopLevelTable(dom.Element element) =>
      element.localName == 'table' && _hasTransparentAncestors(element);

  /// 外面没有引用、列表等自带边距的容器；在它们里面的表格与旁边的文字对齐，
  /// 不需要单独处理左右留白。
  bool _hasTransparentAncestors(dom.Element element) {
    var parent = element.parent;
    while (parent != null && parent.localName != 'root') {
      if (!_isTransparentContainer(parent)) return false;
      parent = parent.parent;
    }
    return true;
  }

  /// 占满整行的块级标签：统一包一层 [FiniteWidth]，放进表格单元格时才能测量。
  static BuildOp _fullWidthBlock(
    String debugLabel,
    Widget Function(BuildTree tree, WidgetPlaceholder placeholder) build, {
    DefaultStyles? defaultStyles,
  }) => BuildOp(
    debugLabel: debugLabel,
    defaultStyles: defaultStyles,
    onRenderBlock: (tree, placeholder) =>
        FiniteWidth(child: build(tree, placeholder)),
  );

  @override
  void parse(BuildTree tree) {
    if (_albumHidden[tree.element] == true) return;
    if (horizontalPadding > 0 &&
        (tree.element.localName == 'table' ||
            _isBleedContainer(tree.element)) &&
        _hasTransparentAncestors(tree.element)) {
      tree.register(
        _bleedMarkerOp ??= BuildOp(
          priority: 1 << 30,
          onRenderBlock: (_, child) => _BleedPassthrough(child: child),
        ),
      );
    }
    switch (tree.element.localName) {
      case 'table' when _closestTable(tree.element) != null:
        tree.register(
          _nestedTableOp ??= BuildOp(
            debugLabel: 'nested table',
            onRenderBlock: (_, placeholder) => NestedTable(child: placeholder),
          ),
        );
      case 'br':
        // 对齐 flutter_html：块元素后紧跟的第一个换行不再额外占一行。
        if (_followsBlockElement(tree.element)) return;
      case 'td':
      case 'th':
        // NGA 的 [td20] 会输出 width:20%，fwfh 会把它作用在单元格内容上，
        // 导致文字被挤成竖排；样式解析前挪到属性里，由 [StretchedTable] 分配列宽。
        final attributes = tree.element.attributes;
        final style = attributes['style'];
        final width = style == null ? null : _widthDecl.firstMatch(style);
        if (width != null) {
          attributes[_widthAttribute] = width.group(1)!;
          attributes['style'] = style!.replaceAll(_widthDecl, '');
        }
      case 'blockquote':
        if (decorateBlocks && _spansFloats(tree.element)) {
          tree.register(
            _floatQuoteOp ??= _fullWidthBlock(
              'blockquote',
              (tree, placeholder) => _NgaFloatQuote(
                depth: _quoteDepth(tree.element),
                child: placeholder,
              ),
            ),
          );
        }
      case 'nga_quote':
        tree.register(
          _quoteOp ??= _fullWidthBlock(
            'nga_quote',
            (tree, placeholder) => _NgaQuoteBar(
              attributes: _attributesOf(tree),
              body: placeholder.isEmpty ? null : placeholder,
            ),
          ),
        );
      case 'nga_dice':
        tree.register(
          _diceOp ??= BuildOp(
            debugLabel: 'nga_dice',
            onRenderBlock: (tree, _) {
              final resolvers = tree.inheritanceResolvers;
              return _NgaDiceCard(
                attributes: _attributesOf(tree),
                textStyleOf: (context) =>
                    _unscaledTextStyle(resolvers.resolve(context)),
              );
            },
          ),
        );
      case 'album':
        final images = _prepareAlbum(tree.element);
        tree.register(
          _fullWidthBlock(
            'album',
            (tree, placeholder) => NgaAlbum(
              title: tree.element.attributes['title'],
              images: images,
              body: placeholder.isEmpty ? null : placeholder,
            ),
          ),
        );
      case 'collapse':
        if (storageScope != null) {
          _assignSlotIndex('nga_collapse', tree.element);
        }
        tree.register(
          _collapseOp ??= _fullWidthBlock(
            'collapse',
            (tree, placeholder) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: CollapseWidget.fromNodes(
                title: tree.element.attributes['title'],
                spansFloats: _spansFloats(tree.element),
                storageKey: _scopedStorageKey(
                  'nga_collapse',
                  tree.element,
                  assignIfMissing: false,
                ),
                child: placeholder,
              ),
            ),
          ),
        );
      case 'pre':
        tree.register(
          _codeOp ??= _fullWidthBlock(
            'pre',
            defaultStyles: (_) => const {'display': 'block'},
            (tree, placeholder) => NgaCodeBlock(
              code: tree.element.text,
              language: tree.element.attributes['data-lang'],
              scrollStorageKey: _scopedStorageKey('nga_hscroll', tree.element),
              child: placeholder,
            ),
          ),
        );
        // 不走 fwfh 自带的 `<pre>`：横向滚动由 [NgaCodeBlock] 处理，标题栏不跟着滚动。
        return;
      case 'nga_headline':
        tree.register(
          _headlineOp ??= _fullWidthBlock(
            'nga_headline',
            (tree, placeholder) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: placeholder,
            ),
          ),
        );
      case 'nga_headline_slides':
        final images = _takeSlideImages(tree.element);
        // 无图模式下没有图片，标题和图片链接按普通内容显示。
        if (images != null) {
          tree.element.classes.add(_carouselClass);
          tree.register(
            BuildOp(
              debugLabel: 'nga_headline_slides',
              onRenderBlock: (_, placeholder) => placeholder,
              onRenderedChildren: (_, children) => WidgetPlaceholder(
                child: NgaHeadlineCarousel(
                  images: images,
                  captions: children.toList(),
                ),
              ),
            ),
          );
        }
      case 'nga_headline_slide':
        tree.register(
          _headlineSlideOp ??= BuildOp(
            debugLabel: 'nga_headline_slide',
            onRenderBlock: (_, placeholder) => SizedBox(child: placeholder),
          ),
        );
      case 'nga_headline_item':
        tree.register(
          _headlineItemOp ??= _fullWidthBlock(
            'nga_headline_item',
            (tree, placeholder) => NgaHeadlineItem(
              isOdd:
                  tree.element.parent?.children.indexOf(tree.element).isOdd ??
                  false,
              child: placeholder,
            ),
          ),
        );
      case 'nga_floats':
        tree.register(
          _floatsOp ??= BuildOp(
            debugLabel: 'nga_floats',
            onRenderBlock: (_, placeholder) => placeholder,
            onRenderedChildren: (_, children) => WidgetPlaceholder(
              child: NgaFloatLayout(children: children.toList()),
            ),
          ),
        );
      case 'nga_float':
        tree.register(
          _floatOp ??= BuildOp(
            debugLabel: 'nga_float',
            onRenderBlock: (tree, placeholder) =>
                tree.element.parent?.localName == 'nga_floats'
                ? NgaFloat(
                    side: tree.element.attributes['side'] == 'right'
                        ? NgaFloatSide.right
                        : NgaFloatSide.left,
                    child: placeholder,
                  )
                : placeholder,
          ),
        );
      case 'nga_achieve':
        tree.register(
          _achieveOp ??= BuildOp(
            debugLabel: 'nga_achieve',
            onRenderBlock: (tree, placeholder) => NgaAchieveCard(
              iconUrl: tree.element.attributes['icon'],
              body: placeholder,
            ),
          ),
        );
      case 'nga_armory':
        tree.register(
          _armoryOp ??= _fullWidthBlock('nga_armory', (tree, _) {
            final attributes = tree.element.attributes;
            return NgaArmoryCard(
              game: attributes['game'] ?? '',
              region: attributes['region'] ?? '',
              realm: attributes['realm'] ?? '',
              name: attributes['name'] ?? '',
            );
          }),
        );
      case 'nga_hs_deck':
        tree.register(
          _hsDeckOp ??= _fullWidthBlock(
            'nga_hs_deck',
            (tree, _) => NgaHsDeckCard(
              cards: HsDeckCard.decode(tree.element.attributes['cards'] ?? ''),
              noImg: tree.element.attributes.containsKey('noimg'),
            ),
          ),
        );
      case 'nga_lor_deck':
        tree.register(
          _lorDeckOp ??= _fullWidthBlock('nga_lor_deck', (tree, _) {
            final code = tree.element.attributes['code'] ?? '';
            return NgaLorDeckCard(
              code: code,
              cards: LorDeck.decode(code) ?? const [],
              noImg: tree.element.attributes.containsKey('noimg'),
            );
          }),
        );
      case 'nga_crypt':
        // 解密后的正文要按当前位置的文字样式渲染，所以把样式解析器传下去。
        if (storageScope != null) {
          _assignSlotIndex('nga_crypt_decrypted', tree.element);
        }
        tree.register(
          _cryptOp ??= _fullWidthBlock('nga_crypt', (tree, _) {
            final resolvers = tree.inheritanceResolvers;
            final attributes = tree.element.attributes;
            int? intAttr(String key) => int.tryParse(attributes[key] ?? '');
            final cipher = NgaCrypt.fromHex(attributes['data'] ?? '');
            final storageKey = _scopedStorageKey(
              'nga_crypt_decrypted',
              tree.element,
              assignIfMissing: false,
              extra: _cipherDigest(cipher),
            );
            return NgaCryptBlock(
              cipher: cipher,
              authorId: intAttr('author'),
              tid: intAttr('tid'),
              pid: intAttr('pid'),
              storageKey: storageKey,
              textStyleOf: (context) =>
                  _unscaledTextStyle(resolvers.resolve(context)),
            );
          }),
        );
      case 'nga_audio':
        tree.register(
          _audioOp ??= BuildOp(
            debugLabel: 'nga_audio',
            onRenderBlock: (tree, _) {
              final src = (tree.element.attributes['src'] ?? '').trim();
              final isExternal = tree.element.attributes['external'] == '1';
              if (src.isEmpty) {
                return Text(isExternal ? '[站外音频]' : '[音频]');
              }
              return NgaAudioCard(url: src, isExternal: isExternal);
            },
          ),
        );
      case 'nga_video':
        tree.register(
          _videoOp ??= BuildOp(
            debugLabel: 'nga_video',
            onRenderBlock: (tree, _) {
              final attrs = tree.element.attributes;
              final src = (attrs['src'] ?? '').trim();
              final isExternal = attrs['external'] == '1';
              if (src.isEmpty) {
                return Text(isExternal ? '[站外视频]' : '[视频]');
              }
              final mode = NgaVideoPlayMode.fromHtmlAttr(attrs['mode']);
              final poster = attrs['poster']?.trim();
              final width = int.tryParse(attrs['width'] ?? '');
              final height = int.tryParse(attrs['height'] ?? '');
              return NgaVideoPlayer(
                url: src,
                mode: mode,
                isExternal: isExternal,
                posterUrl: (poster == null || poster.isEmpty) ? null : poster,
                initialWidth: width,
                initialHeight: height,
              );
            },
          ),
        );
      case 'nga_bilibili':
        tree.register(
          _bilibiliOp ??= BuildOp(
            debugLabel: 'nga_bilibili',
            onRenderBlock: (tree, child) {
              final video = BilibiliVideoRef.tryParse(
                tree.element.attributes['src'],
              );
              return video == null ? child : NgaBilibiliVideo(video: video);
            },
          ),
        );
      case 'nga_dict':
        // 行内块：沿用继承来的文字样式渲染词条，外面包一层点击弹出注释。
        tree.register(
          _dictOp ??= BuildOp.inline(
            debugLabel: 'nga_dict',
            onRenderInlineBlock: (tree, child) {
              final term = (tree.element.attributes['term'] ?? '').trim();
              final definition = (tree.element.attributes['definition'] ?? '')
                  .trim();
              if (term.isEmpty || definition.isEmpty) return child;
              return _NgaDictionaryTerm(
                term: term,
                definition: definition,
                child: child,
              );
            },
          ),
        );
    }
    super.parse(tree);
  }

  /// 让单独成段的行内组件按自身尺寸靠行首显示。
  ///
  /// 整段只有一个行内组件时，fwfh 不经过文字排版而直接返回该组件，父级的满宽
  /// 约束会原样传进去，使表情居中、小图被放大、按钮和点击区域占满整行。此时
  /// `super` 返回的正是那个 [WidgetSpan]，在它外面放宽约束即可；与文字混排时
  /// 返回 [TextSpan]，不受影响。
  @override
  InlineSpan? buildTextSpan({
    List<InlineSpan>? children,
    GestureRecognizer? recognizer,
    TextStyle? style,
    String? text,
  }) {
    final span = super.buildTextSpan(
      children: children,
      recognizer: recognizer,
      style: style,
      text: text,
    );
    if (span is! WidgetSpan) return span;
    return WidgetSpan(
      alignment: span.alignment,
      baseline: span.baseline,
      style: span.style,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        heightFactor: 1,
        child: span.child,
      ),
    );
  }

  @override
  Widget buildColumnWidget(
    BuildContext context,
    List<Widget> children, {
    CrossAxisAlignment? crossAxisAlignment,
    TextDirection? dir,
  }) {
    if (horizontalPadding > 0 && children.any(_isBleedWidget)) {
      final padded = [
        for (final child in children)
          _isBleedWidget(child)
              ? child
              : Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                  child: child,
                ),
      ];
      final built = super.buildColumnWidget(
        context,
        padded,
        crossAxisAlignment: crossAxisAlignment,
        dir: dir,
      );
      return _isBleedWidget(built) ? built : _BleedPassthrough(child: built);
    }
    return super.buildColumnWidget(
      context,
      children,
      crossAxisAlignment: crossAxisAlignment,
      dir: dir,
    );
  }

  /// 宽表格的横向滚动容器显式使用独立 [_TableScrollPhysics]，
  /// 避免经由祖先 `ScrollConfiguration` 继承外层 `EasyRefresh` 注入的 `_ERScrollPhysics`，
  /// 导致横向左拉/右拉触边时误触发纵向刷新或加载更多；同时通过 [PageStorageKey]
  /// 记住横向滚动位置，列表项回收滚回后不重置到最左端。
  @override
  Widget? buildHorizontalScrollView(BuildTree tree, Widget child) {
    final padding = horizontalPadding > 0 && _isTopLevelTable(tree.element)
        ? EdgeInsets.symmetric(horizontal: horizontalPadding)
        : null;
    final key = _scopedStorageKey('nga_hscroll', tree.element);
    if (tree.element.localName == 'table') {
      child = _stretchTable(tree.element, child, padding?.horizontal ?? 0);
    }
    return SingleChildScrollView(
      key: key != null ? PageStorageKey<Object>(key) : null,
      scrollDirection: Axis.horizontal,
      physics: const _TableScrollPhysics(),
      padding: padding,
      child: child,
    );
  }

  /// 让表格占满可用宽度（或 `[table 60]` 指定的比例），并扣除滚动区域的
  /// [horizontalPadding]。外层测量列宽时，嵌套表格按内容收缩，否则会把其他列
  /// 挤窄；列宽确定后再占满单元格。
  Widget _stretchTable(
    dom.Element element,
    Widget child,
    double horizontalPadding,
  ) {
    if (child case CssSizingHint(
      :final maxWidth?,
      :final minWidth,
      child: ValignBaselineContainer(child: final HtmlTable table),
    )) {
      final measuring = maxWidth >= NestedTable.unboundedWidth;
      final available = measuring
          ? double.infinity
          : maxWidth - horizontalPadding;
      final option = element.attributes[_widthAttribute];
      final percent = option == null ? 100.0 : double.tryParse(option);
      final containsTable = element.querySelector('table') != null;
      final stretched = StretchedTable(
        table: table,
        width: percent == null || measuring ? 0 : available * percent / 100,
        containsTable: containsTable,
        cellPercents: [
          for (final body in element.children)
            for (final row in body.children)
              for (final cell in row.children)
                double.tryParse(cell.attributes[_widthAttribute] ?? ''),
        ],
      );
      final content = ValignBaselineContainer(
        child: decorateBlocks ? _TableBackground(child: stretched) : stretched,
      );
      Widget sized(double maxWidth) =>
          CssSizingHint(maxWidth: maxWidth, minWidth: minWidth, child: content);
      if (!containsTable || _closestTable(element) != null) {
        return sized(available);
      }
      // 只有一列的表格多半是正文外框，仍按一行排版，免得读长文字要来回横滑。
      final hasColumns = table.children.any(
        (cell) => cell is HtmlTableCell && cell.columnStart > 0,
      );
      return TableLineWidth(
        width: available,
        child: Builder(
          builder: (context) => sized(
            hasColumns
                ? math.max(available, TableCanvas.widthOf(context))
                : available,
          ),
        ),
      );
    }
    return child;
  }

  /// 表格与单元格的宽度百分比；表格还可以是 `auto`。
  static const _widthAttribute = 'data-width';
  static final _widthDecl = RegExp(r'(?<![-\w])width\s*:\s*([\d.]*)[^;]*;?');

  /// [node] 之前（文档顺序、跳过空白文本，并穿过以它开头的行内父元素）
  /// 最近的节点是否为块元素。
  static bool _followsBlockElement(dom.Node node) {
    var current = node;
    while (true) {
      final parent = current.parentNode;
      if (parent == null) return false;
      final siblings = parent.nodes;
      var index = siblings.indexOf(current) - 1;
      while (index >= 0) {
        final prev = siblings[index];
        if (prev is dom.Text && prev.text.trim().isEmpty) {
          index--;
          continue;
        }
        return prev is dom.Element && ngaBlockTags.contains(prev.localName);
      }
      // 是父元素的首个内容：父元素为行内元素时继续向外找。
      if (parent is! dom.Element || ngaBlockTags.contains(parent.localName)) {
        return false;
      }
      current = parent;
    }
  }

  /// 正文网络图片统一走 [CachedNetworkImageProvider] 磁盘缓存，并对非 GIF
  /// 静态大图按视口物理宽度降采样解码（`allowUpscaling: false` 保证不放大小图）；
  /// 磁盘仍保存原图，点击大图预览或保存相册时可直接复用缓存。
  @override
  ImageProvider? imageProviderFromNetwork(String url) {
    if (url.isEmpty) return null;
    final provider = CachedNetworkImageProvider(url);
    final maxWidth = maxImageDecodeWidth;
    if (maxWidth == null || picture_utils.isGifImageUrl(url)) {
      return provider;
    }
    return ResizeImage.resizeIfNeeded(maxWidth, null, provider);
  }

  /// 为网络图片补充 `frameBuilder`：在磁盘缓存查询、下载与解码完成前（`frame == null`）
  /// 持续展示同一加载指示器，避免图片区域先塌陷为 0×0，也避免阶段切换时形变动画重启。
  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final url = src.url;
    if (url.startsWith('asset:') ||
        url.startsWith('data:image/') ||
        url.startsWith('file:')) {
      return super.buildImageWidget(tree, src);
    }
    final provider = imageProviderFromNetwork(url);
    if (provider == null) return null;

    final image = src.image;
    final semanticLabel = image?.alt ?? image?.title;
    final shapeSeed = _assignSlotIndex('nga_image_loading', tree.element);
    return Image(
      image: provider,
      fit: BoxFit.fill,
      excludeFromSemantics: semanticLabel == null,
      semanticLabel: semanticLabel,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          return DarkMediaDimmer(child: child);
        }
        return _buildLoadingIndicator(shapeSeed: shapeSeed);
      },
      errorBuilder: (context, error, _) => _buildErrorIcon(context),
    );
  }

  /// 正文 `<img>` 点击打开大图预览。表情是 `nga_emoticon` 自定义组件，不经过
  /// 这里；放在链接里的图片（`[url][img]…[/img][/url]`）保留链接跳转。
  ///
  /// 不用 [HtmlWidget.onTapImage]：它会给所有图片加手势，盖过外层链接。
  @override
  Widget? buildImage(BuildTree tree, ImageMetadata data) {
    final built = super.buildImage(tree, data);
    final url = data.sources.isEmpty ? null : data.sources.first.url;
    if (built == null || url == null || url.isEmpty) return built;
    final decorated = picture_utils.isOriginalUrl(url)
        ? built
        : _NgaThumbnailFrame(child: built);
    if (isInsideLink(tree.element)) return decorated;
    return _NgaPreviewableImage(url: url, child: decorated);
  }

  static bool isInsideLink(dom.Element element) =>
      _ancestorsOf(element)
          .any((e) => e.localName == 'a' && e.attributes.containsKey('href'));

  /// fwfh 解析出的文字样式已乘过系统文字缩放；交给嵌套的 [HtmlWidget] 前
  /// 还原字号，否则会被再缩放一次。
  static TextStyle _unscaledTextStyle(InheritedProperties resolved) {
    final style = resolved.prepareTextStyle();
    final scale = resolved.get<TextScaleFactor>()?.value ?? 1;
    final fontSize = style.fontSize;
    if (fontSize == null || scale == 1 || scale <= 0) return style;
    return style.copyWith(fontSize: fontSize / scale);
  }

  static Map<String, String> _attributesOf(BuildTree tree) => {
    for (final entry in tree.element.attributes.entries)
      '${entry.key}': entry.value,
  };

  static Widget _buildLoadingIndicator({int shapeSeed = 0}) {
    return _NgaImageLoadingIndicator(shapeSeed: shapeSeed);
  }

  static Widget _buildErrorIcon(BuildContext context) {
    return Icon(
      Icons.broken_image_outlined,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
  }

  @override
  Widget? onLoadingBuilder(
    BuildContext context,
    BuildTree tree, [
    double? loadingProgress,
    dynamic data,
  ]) => _buildLoadingIndicator(
    shapeSeed: _assignSlotIndex('nga_image_loading', tree.element),
  );

  @override
  Widget? onErrorBuilder(
    BuildContext context,
    BuildTree tree, [
    dynamic error,
    dynamic data,
  ]) => _buildErrorIcon(context);
}

/// 为缩略图叠加与网页端 `adjImgSize` 一致的 1px 内描边，提示点击可查看原图。
class _NgaThumbnailFrame extends StatelessWidget {
  const _NgaThumbnailFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: child,
    );
  }
}

/// 正文图片加载占位：
/// - Material You：无底色的 M3 Expressive 几何形变 [LoadingIndicator]，按楼层内图片序号
///   以步长 3（与 7 互质）错开起始形状，使同楼层多图同时加载时首帧形状互不相同且反差明显；
/// - Apple 风格：使用 [AppActivityIndicator]（渲染 [CupertinoActivityIndicator]）。
class _NgaImageLoadingIndicator extends StatelessWidget {
  const _NgaImageLoadingIndicator({this.shapeSeed = 0, this.centered = true});

  final int shapeSeed;
  final bool centered;

  static const double _materialSize = 32;

  static final List<RoundedPolygon> _basePolygons = List.unmodifiable([
    MaterialShapes.softBurst,
    MaterialShapes.cookie9Sided,
    MaterialShapes.pentagon,
    MaterialShapes.pill,
    MaterialShapes.sunny,
    MaterialShapes.cookie4Sided,
    MaterialShapes.oval,
  ]);

  static final List<List<RoundedPolygon>?> _rotatedPolygons = List.unmodifiable(
    [
      // 偏移 0 与 LoadingIndicator 默认序列一致，传 null 可复用 material_ui 静态 Morph 缓存。
      null,
      for (var offset = 1; offset < _basePolygons.length; offset++)
        List<RoundedPolygon>.unmodifiable([
          for (var i = 0; i < _basePolygons.length; i++)
            _basePolygons[(offset + i) % _basePolygons.length],
        ]),
    ],
  );

  static List<RoundedPolygon>? _polygonsForSeed(int seed) {
    final index = (seed * 3) % _basePolygons.length;
    return _rotatedPolygons[index];
  }

  @override
  Widget build(BuildContext context) {
    final Widget indicator = context.isAppleStyle
        ? const AppActivityIndicator(radius: 10)
        : LoadingIndicator(
            polygons: _polygonsForSeed(shapeSeed),
            constraints: const BoxConstraints.tightFor(
              width: _materialSize,
              height: _materialSize,
            ),
          );
    final padded = Padding(padding: const EdgeInsets.all(8), child: indicator);
    return centered ? Center(child: padded) : padded;
  }
}

/// `[img0]`：对齐网页端默认显示「显示图片」按钮，点击后再加载并展示图片。
class _NgaManualImage extends StatefulWidget {
  const _NgaManualImage({
    required this.url,
    this.sizeLabel,
    this.insideLink = false,
    this.memCacheWidth,
    this.storageKey,
    this.loadingShapeSeed = 0,
  });

  final String url;
  final String? sizeLabel;
  final bool insideLink;
  final int? memCacheWidth;
  final Object? storageKey;
  final int loadingShapeSeed;

  @override
  State<_NgaManualImage> createState() => _NgaManualImageState();
}

class _NgaManualImageState extends State<_NgaManualImage> {
  final _expandedSlot = PageStorageSlot<bool>();
  bool _expanded = false;

  Object? get _storageIdentifier => widget.storageKey ?? widget.key;

  @override
  void initState() {
    super.initState();
    _expanded = _expandedSlot.init(context, _storageIdentifier) == true;
  }

  @override
  void didUpdateWidget(covariant _NgaManualImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _expandedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) => _expanded = saved == true,
    );
  }

  void _expand() {
    setState(() => _expanded = true);
    _expandedSlot.write(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isApple = context.isAppleStyle;
    if (!_expanded) {
      final label = widget.sizeLabel == null
          ? '显示图片'
          : '显示图片 (${widget.sizeLabel})';
      if (!isApple) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: OutlinedButton.icon(
            onPressed: _expand,
            icon: const Icon(Icons.image_outlined, size: 18),
            label: Text(label),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _expand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.image_outlined,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: colorScheme.onSurface),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget image = DarkMediaDimmer(
      child: CachedNetworkImage(
        imageUrl: widget.url,
        memCacheWidth: widget.memCacheWidth,
        placeholder: (_, _) => _NgaImageLoadingIndicator(
          shapeSeed: widget.loadingShapeSeed,
          centered: false,
        ),
        errorWidget: (context, _, _) => Icon(
          Icons.broken_image_outlined,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
    if (!picture_utils.isOriginalUrl(widget.url)) {
      image = _NgaThumbnailFrame(child: image);
    }
    if (!widget.insideLink) {
      image = _NgaPreviewableImage(url: widget.url, child: image);
    }
    return image;
  }
}

/// 点击后打开 [Routes.PHOTO_PREVIEW] 查看 [url] 的大图。
class _NgaPreviewableImage extends StatelessWidget {
  const _NgaPreviewableImage({required this.url, required this.child});

  final String url;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      hint: '查看大图',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Routes.openPhotoPreview(context, url),
          child: child,
        ),
      ),
    );
  }
}

/// 加密内容 `[crypt]`：输入密码后在本地解密（[NgaCrypt]），把明文当作正文
/// 重新解析渲染。与网页版一致，密码错误无法识别，只会得到乱码，可以重新输入。
@visibleForTesting
class NgaCryptBlock extends StatefulWidget {
  const NgaCryptBlock({
    super.key,
    required this.cipher,
    this.authorId,
    this.tid,
    this.pid,
    this.storageKey,
    this.textStyleOf,
  });

  /// 密文；为 null 表示无法识别。
  final String? cipher;

  /// 所在楼层的解析参数，解密后原样传给 [NgaContentParser.parse]。
  final int? authorId;
  final int? tid;
  final int? pid;

  /// 可选的 [PageStorage] 持久化标识，列表回收再滚回时保留已解密内容。
  final Object? storageKey;

  /// 解密后正文的文字样式，缺省沿用 [DefaultTextStyle]。
  final TextStyle Function(BuildContext context)? textStyleOf;

  @override
  State<NgaCryptBlock> createState() => _NgaCryptBlockState();
}

Object _cipherDigest(String? cipher) =>
    cipher == null ? 0 : (cipher.length, cipher.hashCode);

class _NgaCryptBlockState extends State<NgaCryptBlock> {
  final _controller = TextEditingController();
  final _decryptedSlot = PageStorageSlot<String>();
  String? _html;

  Object? get _storageIdentifier => widget.storageKey ?? widget.key;

  static String? _nonEmpty(String? value) =>
      value != null && value.isNotEmpty ? value : null;

  @override
  void initState() {
    super.initState();
    _html = _nonEmpty(_decryptedSlot.init(context, _storageIdentifier));
  }

  @override
  void didUpdateWidget(covariant NgaCryptBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _decryptedSlot.sync(
      context,
      _storageIdentifier,
      onChanged: (saved) => _html = _nonEmpty(saved),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _decrypt() {
    final cipher = widget.cipher;
    if (cipher == null) return;
    final plain = NgaCrypt.decrypt(_controller.text, cipher);
    if (plain == null) return;
    final decrypted = NgaContentParser.parse(
      plain.replaceAll('\r\n', '\n').replaceAll('\n', '<br/>'),
      authorId: widget.authorId,
      tid: widget.tid,
      pid: widget.pid,
    );
    setState(() => _html = decrypted);
    _decryptedSlot.write(context, decrypted);
  }

  void _resetDecrypted() {
    setState(() => _html = null);
    _decryptedSlot.write(context, null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final hintStyle = theme.textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final html = _html;

    final Widget child;
    if (widget.cipher == null) {
      child = Text('加密内容格式无法识别', style: hintStyle);
    } else if (html != null) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NgaHtml(
            html,
            textStyle: widget.textStyleOf?.call(context),
            storageScope: (
              'nga_crypt',
              _storageIdentifier ??
                  (widget.tid, widget.pid, _cipherDigest(widget.cipher)),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _resetDecrypted,
              child: const Text('重新输入密码'),
            ),
          ),
        ],
      );
    } else {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, size: 16, color: hintStyle?.color),
              const SizedBox(width: 8),
              Expanded(child: Text('输入正确的密码以浏览加密的内容', style: hintStyle)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  decoration: isApple
                      ? const InputDecoration(
                          isDense: true,
                          hintText: '密码',
                          border: OutlineInputBorder(),
                        )
                      : const InputDecoration(isDense: true, hintText: '密码'),
                  onSubmitted: (_) => _decrypt(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(onPressed: _decrypt, child: const Text('确认')),
            ],
          ),
        ],
      );
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(isApple ? 8 : Dimen.radiusM),
      ),
      child: child,
    );
  }
}

class _NgaDictionaryTerm extends StatelessWidget {
  final String term;
  final String definition;
  final Widget child;

  const _NgaDictionaryTerm({
    required this.term,
    required this.definition,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: term,
      hint: '查看词条注释',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showDefinition(context),
        child: child,
      ),
    );
  }

  void _showDefinition(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => M3Dialog(
        title: term,
        scrollable: true,
        content: NgaHtml(
          definition,
          textStyle: TextStyle(
            color: Theme.of(dialogContext).textTheme.bodyMedium?.color,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

/// 排在 `[l]` / `[r]` 旁边的引用框：底色占满整行，只有文字避开浮动。
class _NgaFloatQuote extends StatelessWidget {
  const _NgaFloatQuote({required this.depth, required this.child});

  final int depth;
  final Widget child;

  @override
  Widget build(BuildContext context) => NgaFloatBackdrop(
    decoration: BoxDecoration(
      color: _quoteColor(Theme.of(context).colorScheme, depth),
      borderRadius: BorderRadius.circular(_quoteRadius(depth)),
    ),
    child: Padding(padding: _quotePadding, child: child),
  );
}

/// 回复引用卡：`<nga_quote pid tid uid author floor date>原文</nga_quote>`
/// - 标题条：作者 / 时间，整条可点进原帖
/// - 子节点：被引用原文（与网页端 quote 块一致）
class _NgaQuoteBar extends StatelessWidget {
  final Map<String, String> attributes;
  final Widget? body;

  const _NgaQuoteBar({required this.attributes, this.body});

  @override
  Widget build(BuildContext context) {
    final pid = attributes['pid'];
    final tid = attributes['tid'];
    final uid = attributes['uid'];
    final author = (attributes['author'] ?? '').trim();
    final floor = attributes['floor'];
    final date = (attributes['date'] ?? '').trim();
    final hasBody = body != null;

    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isApple = context.isAppleStyle;
    final baseStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final authorStyle = textTheme.adaptiveBodySmallEmphasized(
      isApple: isApple,
      color: colorScheme.primary,
    );

    final header = Row(
      children: [
        Icon(Icons.format_quote, size: 16, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Row(
            children: [
              Text('回复', style: baseStyle),
              if (author.isNotEmpty)
                Flexible(
                  child: UsernameText(
                    username: author,
                    uid: int.tryParse(uid ?? ''),
                    suffix: floor == null ? '' : '($floor)',
                    style: authorStyle,
                  ),
                ),
              if (date.isNotEmpty)
                Text(' · $date', style: baseStyle, maxLines: 1),
            ],
          ),
        ),
        Icon(
          Icons.chevron_right,
          size: 16,
          color: colorScheme.onSurfaceVariant,
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(isApple ? 8 : Dimen.radiusM),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => _openQuote(context, pid: pid, tid: tid),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: isApple ? 0 : 48),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: header,
                  ),
                ),
              ),
            ),
            if (hasBody) ...[
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: body,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 复用站内链接路由：pid 弹楼层详情，tid 跳话题详情
  void _openQuote(BuildContext context, {String? pid, String? tid}) {
    if (pid != null && pid.isNotEmpty) {
      Routes.onLinkTap(context, 'read.php?searchpost=1&pid=$pid');
    } else if (tid != null && tid.isNotEmpty) {
      Routes.onLinkTap(context, 'read.php?tid=$tid');
    }
  }
}

/// 骰子卡片：`<nga_dice original expanded total error></nga_dice>`
///
/// 采用与 [_NgaQuoteBar] 一致的块级卡片视觉风格，宽度随内容自适应（长展开时
/// 撑满行宽并自动折行），按 NGA 官方格式 `ROLL : <原式>=<逐项展开>=<总和>`
/// 展示每颗骰子的独立点数与最终结果。
class _NgaDiceCard extends StatelessWidget {
  static final _expandedTokenRegex = RegExp(
    r'(d\d+)\((\d+)\)|(OUT OF LIMIT|INVALID)',
    caseSensitive: false,
  );

  final Map<String, String> attributes;
  final TextStyle Function(BuildContext context)? textStyleOf;

  const _NgaDiceCard({required this.attributes, this.textStyleOf});

  @override
  Widget build(BuildContext context) {
    final original = attributes['original'] ?? '';
    final expanded = attributes['expanded'] ?? '';
    final total = attributes['total'] ?? '';
    final isError = attributes['error'] == 'true' || total == 'ERROR';

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isApple = context.isAppleStyle;
    final inherited = textStyleOf?.call(context);
    final fontSize =
        inherited?.fontSize ?? theme.textTheme.bodyMedium?.fontSize ?? 14;
    final lineHeight = inherited?.height ?? 1.4;
    final iconSize = (fontSize * 1.15).clamp(16.0, 24.0);
    final iconTopPadding = ((fontSize * lineHeight - iconSize) / 2).clamp(
      0.0,
      double.infinity,
    );

    final errorAccentColor = isApple
        ? colorScheme.error
        : colorScheme.onErrorContainer;
    final baseStyle = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: fontSize,
          height: lineHeight,
          decoration: inherited?.decoration,
          color: isError
              ? colorScheme.onErrorContainer
              : colorScheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    final labelStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w600,
      color: isError ? colorScheme.onErrorContainer : colorScheme.onSurface,
    );
    final rollValueStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w600,
      color: isError ? colorScheme.onErrorContainer : colorScheme.onSurface,
    );
    final errorTokenStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w600,
      color: errorAccentColor,
    );
    final totalStyle = baseStyle.copyWith(
      fontWeight: FontWeight.w700,
      color: isError ? errorAccentColor : colorScheme.primary,
    );

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Material(
          color: isError
              ? (isApple
                    ? colorScheme.errorContainer.withValues(alpha: 0.45)
                    : colorScheme.errorContainer)
              : colorScheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(isApple ? 8 : Dimen.radiusM),
            side: BorderSide(
              color: isError
                  ? (isApple
                        ? colorScheme.error.withValues(alpha: 0.45)
                        : colorScheme.onErrorContainer.withValues(alpha: 0.25))
                  : colorScheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: iconTopPadding),
                  child: Icon(
                    isError ? Icons.error_outline : Icons.casino_outlined,
                    size: iconSize,
                    color: isError ? errorAccentColor : colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      style: baseStyle,
                      children: [
                        TextSpan(text: 'ROLL : $original', style: labelStyle),
                        const TextSpan(text: '='),
                        ..._buildExpandedSpans(
                          expanded,
                          rollValueStyle: rollValueStyle,
                          errorTokenStyle: errorTokenStyle,
                        ),
                        const TextSpan(text: '='),
                        TextSpan(text: total, style: totalStyle),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static List<InlineSpan> _buildExpandedSpans(
    String expanded, {
    required TextStyle rollValueStyle,
    required TextStyle errorTokenStyle,
  }) {
    if (expanded.isEmpty) return const [];
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _expandedTokenRegex.allMatches(expanded)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: expanded.substring(cursor, match.start)));
      }
      final dicePrefix = match.group(1);
      final rollValue = match.group(2);
      final errorToken = match.group(3);
      if (dicePrefix != null && rollValue != null) {
        spans.add(TextSpan(text: '$dicePrefix('));
        spans.add(TextSpan(text: rollValue, style: rollValueStyle));
        spans.add(const TextSpan(text: ')'));
      } else if (errorToken != null) {
        spans.add(TextSpan(text: errorToken, style: errorTokenStyle));
      }
      cursor = match.end;
    }
    if (cursor < expanded.length) {
      spans.add(TextSpan(text: expanded.substring(cursor)));
    }
    return spans;
  }
}
