import 'package:material_ui/material_ui.dart';

/// 调色板 - M3 Expressive 版本
///
/// 所有颜色都从 ColorScheme 动态获取，支持主题切换和动态色彩
class Palette {
  // ============ 种子色定义 ============
  static const seedColorLight = Colors.brown;
  static const seedColorDark = Colors.teal;

  // ============ 主题判断 ============
  static bool isDark(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark;
  }

  // ============ ColorScheme 快捷访问 ============
  static ColorScheme colorScheme(BuildContext context) {
    return Theme.of(context).colorScheme;
  }

  // ============ Primary 色系 ============
  static Color primary(BuildContext context) => colorScheme(context).primary;
  static Color onPrimary(BuildContext context) =>
      colorScheme(context).onPrimary;
  static Color primaryContainer(BuildContext context) =>
      colorScheme(context).primaryContainer;
  static Color onPrimaryContainer(BuildContext context) =>
      colorScheme(context).onPrimaryContainer;

  // ============ Secondary 色系 ============
  static Color secondary(BuildContext context) =>
      colorScheme(context).secondary;
  static Color onSecondary(BuildContext context) =>
      colorScheme(context).onSecondary;

  // ============ Surface 色系 (M3 5级容器层) ============
  static Color surface(BuildContext context) => colorScheme(context).surface;
  static Color onSurface(BuildContext context) =>
      colorScheme(context).onSurface;
  static Color surfaceContainerLowest(BuildContext context) =>
      colorScheme(context).surfaceContainerLowest;
  static Color surfaceContainerLow(BuildContext context) =>
      colorScheme(context).surfaceContainerLow;
  static Color surfaceContainer(BuildContext context) =>
      colorScheme(context).surfaceContainer;
  static Color surfaceContainerHigh(BuildContext context) =>
      colorScheme(context).surfaceContainerHigh;
  static Color surfaceContainerHighest(BuildContext context) =>
      colorScheme(context).surfaceContainerHighest;

  // ============ Outline 色系 ============
  static Color outline(BuildContext context) => colorScheme(context).outline;
  static Color outlineVariant(BuildContext context) =>
      colorScheme(context).outlineVariant;

  // ============ Error 色系 ============
  static Color error(BuildContext context) => colorScheme(context).error;
  static Color onError(BuildContext context) => colorScheme(context).onError;

  // ============ 兼容性方法（逐步废弃）============

  @Deprecated('使用 primary(context) 替代')
  static Color getColorPrimary(BuildContext context) => primary(context);

  /// 引用背景色 - 使用 surfaceContainerHigh
  static Color getColorQuoteBackground(BuildContext context) {
    return surfaceContainerHigh(context);
  }

  /// 点赞条背景 - 使用次要强调色容器
  static Color getColorThumbBackground(BuildContext context) {
    return colorScheme(context).secondaryContainer;
  }

  /// 点赞条前景（图标、数字）
  static Color getColorThumbForeground(BuildContext context) {
    return colorScheme(context).onSecondaryContainer;
  }

  /// 相册边框色 - 使用 outlineVariant
  static Color getColorAlbumBorder(BuildContext context) {
    return outlineVariant(context);
  }

  /// 相册背景色 - 使用 surfaceContainerLow
  static Color getColorAlbumBackground(BuildContext context) {
    return surfaceContainerLow(context);
  }

  /// 用户信息卡背景 - 使用 surfaceContainerLow
  static Color getColorUserInfoCard(BuildContext context) {
    return surfaceContainerLow(context);
  }

  /// 副标题颜色 - 使用 onSurfaceVariant
  static Color getColorTextSubtitle(BuildContext context) {
    return colorScheme(context).onSurfaceVariant;
  }

  /// Drawer ListTile 选中背景 - 使用 secondaryContainer
  static Color getColorDrawerListTileBackground(BuildContext context) {
    return colorScheme(context).secondaryContainer;
  }
}
