import 'package:material_ui/material_ui.dart';

/// 尺寸常量 - M3 Typography 对齐版本
///
/// 推荐使用 Theme.of(context).textTheme 获取文字样式，
/// 本类提供数值常量用于特殊场景
class Dimen {
  // ============ M3 Typography Scale ============
  // 参考: https://m3.material.io/styles/typography/type-scale-tokens

  /// Display Large: 57sp
  static const double displayLarge = 57;

  /// Display Medium: 45sp
  static const double displayMedium = 45;

  /// Display Small: 36sp
  static const double displaySmall = 36;

  /// Headline Large: 32sp
  static const double headlineLarge = 32;

  /// Headline Medium: 28sp
  static const double headlineMedium = 28;

  /// Headline Small: 24sp
  static const double headlineSmall = 24;

  /// Title Large: 22sp
  static const double titleLarge = 22;

  /// Title Medium: 16sp
  static const double titleMedium = 16;

  /// Title Small: 14sp
  static const double titleSmall = 14;

  /// Body Large: 16sp
  static const double bodyLarge = 16;

  /// Body Medium: 14sp
  static const double bodyMedium = 14;

  /// Body Small: 12sp
  static const double bodySmall = 12;

  /// Label Large: 14sp
  static const double labelLarge = 14;

  /// Label Medium: 12sp
  static const double labelMedium = 12;

  /// Label Small: 11sp
  static const double labelSmall = 11;

  // ============ 布局尺寸 ============

  /// 底部面板高度
  static const double bottomPanelHeight = 240;

  /// 普通图标尺寸
  static const double icon = 12;

  /// M3 推荐图标尺寸
  static const double iconSmall = 20;
  static const double iconMedium = 24;
  static const double iconLarge = 40;

  // ============ M3 间距常量 ============

  /// 紧凑间距: 4dp
  static const double spacingXS = 4;

  /// 小间距: 8dp
  static const double spacingS = 8;

  /// 中等间距: 12dp
  static const double spacingM = 12;

  /// 标准间距: 16dp
  static const double spacingL = 16;

  /// 大间距: 24dp
  static const double spacingXL = 24;

  /// 超大间距: 32dp
  static const double spacingXXL = 32;

  // ============ M3 圆角常量 ============

  /// 无圆角
  static const double radiusNone = 0;

  /// 超小圆角: 4dp
  static const double radiusXS = 4;

  /// 小圆角: 8dp
  static const double radiusS = 8;

  /// 中等圆角: 12dp (Card, ListTile)
  static const double radiusM = 12;

  /// 大圆角: 16dp (FAB)
  static const double radiusL = 16;

  /// 大增强圆角: 20dp (M3 Expressive CornerLargeIncreased)
  static const double radiusLargeIncreased = 20;

  /// 超大圆角: 28dp (Dialog)
  static const double radiusXL = 28;

  /// 超大增强圆角: 32dp (M3 Expressive CornerExtraLargeIncreased)
  static const double radiusXLIncreased = 32;

  /// 特大圆角: 48dp (M3 Expressive CornerExtraExtraLarge)
  static const double radiusXXL = 48;

  /// 完全圆角 (优先使用 [shapeFull] 即 [StadiumBorder])
  static const double radiusFull = 100;

  /// M3 完全圆角形状（替代硬编码 100dp 圆角）
  static const OutlinedBorder shapeFull = StadiumBorder();

  // ============ 辅助方法 ============

  /// 获取 M3 TextTheme
  static TextTheme textTheme(BuildContext context) {
    return Theme.of(context).textTheme;
  }
}

/// Material 3 Expressive 2025 Emphasized 字阶空安全回退扩展（仅用于 Material 分支）。
/// 当单测或回退主题未提供 2025 Emphasized 字阶时，平滑降级到同级标准字阶。
extension NgaEmphasizedTextTheme on TextTheme {
  TextStyle? get headlineSmallEmphasizedOrDefault =>
      headlineSmallEmphasized ?? headlineSmall;

  TextStyle? get titleLargeEmphasizedOrMedium =>
      titleLargeEmphasized ?? titleLarge?.copyWith(fontWeight: FontWeight.w500);

  TextStyle? get titleMediumEmphasizedOrBold =>
      titleMediumEmphasized ??
      titleMedium?.copyWith(fontWeight: FontWeight.bold);

  TextStyle? get titleSmallEmphasizedOrSemiBold =>
      titleSmallEmphasized ?? titleSmall?.copyWith(fontWeight: FontWeight.w600);

  TextStyle? get bodyLargeEmphasizedOrSemiBold =>
      bodyLargeEmphasized ?? bodyLarge?.copyWith(fontWeight: FontWeight.w600);

  TextStyle? get bodySmallEmphasizedOrMedium =>
      bodySmallEmphasized ?? bodySmall?.copyWith(fontWeight: FontWeight.w500);

  TextStyle? get labelLargeEmphasizedOrDefault =>
      labelLargeEmphasized ?? labelLarge;

  TextStyle? get labelLargeEmphasizedOrBold =>
      labelLargeEmphasized ?? labelLarge?.copyWith(fontWeight: FontWeight.bold);

  /// 跨风格强调 `titleSmall` 解析（单次 `copyWith`）：
  /// - Apple 风格仅使用标准 `titleSmall` + `w600`，不读取 M3E Emphasized 字阶；
  /// - Material 优先使用 `titleSmallEmphasized`，缺失时回退到 `titleSmall` + `w600`。
  TextStyle? adaptiveTitleSmallEmphasized({
    required bool isApple,
    Color? color,
    double? fontSize,
    double? height,
    TextDecoration? decoration,
  }) {
    final emphasized = isApple ? null : titleSmallEmphasized;
    if (emphasized != null) {
      if (color == null &&
          fontSize == null &&
          height == null &&
          decoration == null) {
        return emphasized;
      }
      return emphasized.copyWith(
        color: color,
        fontSize: fontSize,
        height: height,
        decoration: decoration,
      );
    }
    return titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: color,
      fontSize: fontSize,
      height: height,
      decoration: decoration,
    );
  }

  /// 跨风格强调 `bodySmall` 解析（单次 `copyWith`）：
  /// - Apple 风格使用标准 `bodySmall` + `w500`；
  /// - Material 优先使用 `bodySmallEmphasized`，缺失时回退到 `bodySmall` + `w500`。
  TextStyle? adaptiveBodySmallEmphasized({
    required bool isApple,
    Color? color,
  }) {
    final emphasized = isApple ? null : bodySmallEmphasized;
    if (emphasized != null) {
      return color == null ? emphasized : emphasized.copyWith(color: color);
    }
    return bodySmall?.copyWith(fontWeight: FontWeight.w500, color: color);
  }
}
