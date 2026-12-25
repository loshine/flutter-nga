import 'dart:convert';
import 'dart:ui';

/// NGA 主题标题配色枚举（对应 `topic_misc` 中 type=1 段的低 5 位颜色标志）。
enum TopicSubjectColor {
  red(mask: 0x01, light: Color(0xFFC62828), dark: Color(0xFFFF6B6B)),
  blue(mask: 0x02, light: Color(0xFF1565C0), dark: Color(0xFF64B5F6)),
  green(mask: 0x04, light: Color(0xFF2E7D32), dark: Color(0xFF81C784)),
  // NGA 橙/琥珀金高亮标题（含安科区等金色标题）
  orange(mask: 0x08, light: Color(0xFFC47A00), dark: Color(0xFFFFCA28)),
  silver(mask: 0x10, light: Color(0xFF607D8B), dark: Color(0xFFB0BEC5));

  const TopicSubjectColor({
    required this.mask,
    required this.light,
    required this.dark,
  });

  final int mask;
  final Color light;
  final Color dark;

  /// 根据当前主题明暗模式返回兼顾 NGA 视觉语义与可读对比度的标题色。
  Color resolve(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// `topic_misc` 中所有用户可见的主题属性，顺序与文字取自网页版 `js_commonui.js` 的
/// `TMB` 表；表中只对版主显示的（开放、下沉、折叠、带图）不在此列。
enum TopicMiscTag {
  allLocked(mask: 0x00020000, label: '全锁', restrictive: true),
  anonymousReply(mask: 0x00200000, label: '全匿', restrictive: true),
  hiddenReply(mask: 0x02000000, label: '全隐', restrictive: true),
  replyOnce(mask: 0x40000000, label: '单帖'),
  live(mask: 0x00010000, label: '直播'),
  newestFirst(mask: 0x00040000, label: '倒序', restrictive: true);

  const TopicMiscTag({
    required this.mask,
    required this.label,
    this.restrictive = false,
  });

  final int mask;
  final String label;

  /// 网页版用红底（`#C58080`）标出的属性，其余为灰底。
  final bool restrictive;
}

/// 解析后的 NGA `topic_misc` 主题标题样式。
///
/// NGA `topic_misc` 为 Base64 编码的多段 5 字节记录拼接：
/// 每段由 1 字节类型（`type`）+ 4 字节大端无符号整数（`value`）组成：
/// - `type == 1`：标题样式与主题属性位掩码（低 8 位为颜色与粗/斜/删除线）；
/// - `type == 2`（所属合集 `_STID`）及其他 5 字节段在解析样式时会被自动跳过。
class TopicMiscStyle {
  const TopicMiscStyle({this.bits = 0});

  static const int boldMask = 0x20;
  static const int italicMask = 0x40;

  /// 网页版常量名为 `_FONT_U`，但主题列表（`js_forum.js`）画的是删除线。
  static const int strikethroughMask = 0x80;

  /// 「带图」：主题列表用第一张附件图作背景（网页版 `TMB` 表的 67108864）。
  static const int backgroundImageMask = 0x04000000;

  static const empty = TopicMiscStyle();

  final int bits;

  bool get isBold => (bits & boldMask) != 0;

  bool get isItalic => (bits & italicMask) != 0;

  bool get isStrikethrough => (bits & strikethroughMask) != 0;

  bool get hasBackgroundImage => (bits & backgroundImageMask) != 0;

  /// 标题后显示的主题属性；「全锁」只对合集生效。
  List<TopicMiscTag> tags({required bool isAssemble}) => [
    for (final tag in TopicMiscTag.values)
      if ((bits & tag.mask) != 0 &&
          (isAssemble || tag != TopicMiscTag.allLocked))
        tag,
  ];

  TopicSubjectColor? get subjectColor {
    for (final color in TopicSubjectColor.values) {
      if ((bits & color.mask) != 0) return color;
    }
    return null;
  }

  Color? resolveSubjectColor(Brightness brightness) =>
      subjectColor?.resolve(brightness);

  static TopicMiscStyle parse(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return empty;
    final List<int> bytes;
    try {
      bytes = base64.decode(base64.normalize(trimmed));
    } on FormatException {
      return empty;
    }
    if (bytes.length < 5) return empty;

    var bits = 0;
    for (var offset = 0; offset + 5 <= bytes.length; offset += 5) {
      if (bytes[offset] != 1) continue;
      bits |=
          (bytes[offset + 1] << 24) |
          (bytes[offset + 2] << 16) |
          (bytes[offset + 3] << 8) |
          bytes[offset + 4];
    }

    return bits == 0 ? empty : TopicMiscStyle(bits: bits);
  }
}
