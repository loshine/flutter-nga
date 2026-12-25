import 'package:cached_network_image/cached_network_image.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/ui/widget/shrink_to_width.dart';
import 'package:flutter_nga/utils/route.dart';

/// 人物卡片的公共外观，取自网页版 `js_armory.js` 的 `armorychr_v2`：黑底，左侧
/// 头像，右侧内容。颜色固定，不随主题变化。
class NgaArmoryFrame extends StatelessWidget {
  const NgaArmoryFrame({
    super.key,
    this.portrait,
    this.contentLeft = portraitWidth,
    required this.children,
  });

  /// 头像，一般是 [Positioned]。
  final Widget? portrait;

  /// 内容的左边距。
  final double contentLeft;
  final List<Widget> children;

  static const portraitWidth = 130.0;

  /// 再窄时整体缩小，否则头像旁边放不下内容。
  static const _minWidth = 280.0;
  static const spacing = 3.0;

  static const textColor = Color(0xFFDDD5BE);
  static const nameColor = Color(0xFFFFF6DC);
  static const labelColor = Color(0xFFC09A67);
  static const textStyle = TextStyle(
    color: textColor,
    fontSize: 12,
    height: 1.4,
  );
  static const nameStyle = TextStyle(
    color: nameColor,
    fontSize: 14,
    fontWeight: FontWeight.bold,
  );
  static const noteStyle = TextStyle(color: labelColor, fontSize: 10);

  static final _dateFormat = DateFormat('yyyy-MM-dd');

  /// 缓存已停止更新，标明数据的日期。
  static String dateLabel(DateTime date) => '数据日期 ${_dateFormat.format(date)}';

  @override
  Widget build(BuildContext context) {
    return ShrinkToWidth(
      minWidth: _minWidth,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Stack(
          children: [
            ?portrait,
            Container(
              constraints: const BoxConstraints(minHeight: 92),
              padding: EdgeInsets.fromLTRB(contentLeft, 4, 4, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片标题；[url] 不为 null 时点击打开官方人物页。
class NgaArmoryTitle extends StatelessWidget {
  const NgaArmoryTitle({super.key, required this.spans, this.url});

  final List<InlineSpan> spans;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final title = Text.rich(
      TextSpan(children: spans),
      style: NgaArmoryFrame.textStyle,
    );
    final url = this.url;
    if (url == null) return title;
    return NgaArmoryLink(url: url, child: title);
  }
}

/// 点击 [child] 打开 [url]，电脑上显示手形光标。
class NgaArmoryLink extends StatelessWidget {
  const NgaArmoryLink({super.key, required this.url, required this.child});

  final String url;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => Routes.onLinkTap(context, url),
        child: child,
      ),
    );
  }
}

/// 点按（电脑上为悬停）[child] 时显示 [message]，没有文字时不加提示。
class NgaArmoryTooltip extends StatelessWidget {
  const NgaArmoryTooltip({
    super.key,
    required this.message,
    required this.child,
  });

  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) => message.isEmpty
      ? child
      : Tooltip(
          message: message,
          triggerMode: TooltipTriggerMode.tap,
          child: child,
        );
}

/// 带边框的装备、技能图标，点按（电脑上为悬停）显示 [name]。
class NgaArmoryIcon extends StatelessWidget {
  const NgaArmoryIcon({
    super.key,
    required this.name,
    required this.url,
    required this.size,
    required this.borderColor,
    this.backgroundColor = Colors.black,
  });

  final String name;
  final String url;
  final Size size;
  final Color borderColor;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return NgaArmoryTooltip(
      message: name,
      child: Container(
        width: size.width,
        height: size.height,
        decoration: BoxDecoration(
          color: backgroundColor,
          border: Border.all(color: borderColor),
        ),
        child: NgaArmoryImage(url),
      ),
    );
  }
}

/// 加载中留空的图片，失败时显示 [fallback]。
class NgaArmoryImage extends StatelessWidget {
  const NgaArmoryImage(
    this.url, {
    super.key,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.fallback = const SizedBox.shrink(),
  });

  final String url;
  final BoxFit fit;
  final Alignment alignment;
  final Widget fallback;

  @override
  Widget build(BuildContext context) => CachedNetworkImage(
    imageUrl: url,
    fit: fit,
    alignment: alignment,
    fadeInDuration: Duration.zero,
    placeholder: (_, _) => const SizedBox.shrink(),
    errorWidget: (_, _, _) => fallback,
  );
}
