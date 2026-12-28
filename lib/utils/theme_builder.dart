import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/utils/apple_native_service.dart';
import 'package:flutter_nga/utils/dimen.dart';

/// 主题构建工具类
class ThemeBuilder {
  ThemeBuilder._();

  // 经典暗金/琥珀色：与棕色 primary 完美协调，更贴近 NGA 的经典质感，同时提供足够的亮度。
  static const _secondarySeed = Color(0xFFDCA965);

  /// Apple HIG 官方系统强调色表（iOS / iPadOS / macOS 26 规范，见 color.md › System colors）。
  /// 含亮色、暗色与高对比度变体；保留旧版靛蓝/青蓝映射以兼容已保存偏好。
  static const Map<
    int,
    ({Color light, Color dark, Color hcLight, Color hcDark})
  >
  _appleAccentPalette = {
    0xFF795548: (
      light: Color(0xFFAC7F5E),
      dark: Color(0xFFB78A66),
      hcLight: Color(0xFF956D51),
      hcDark: Color(0xFFDBA679),
    ),
    0xFFF44336: (
      light: Color(0xFFFF383C),
      dark: Color(0xFFFF4245),
      hcLight: Color(0xFFE9152D),
      hcDark: Color(0xFFFF6165),
    ),
    0xFFFF9800: (
      light: Color(0xFFFF8D28),
      dark: Color(0xFFFF9230),
      hcLight: Color(0xFFC55300),
      hcDark: Color(0xFFFFA056),
    ),
    0xFFFFC107: (
      // 亮色微调为暖金（相比纯 #FFCC00 保持浅底文字与按钮可读），暗色/高对比遵循 Apple systemYellow
      light: Color(0xFFE0A300),
      dark: Color(0xFFFFD600),
      hcLight: Color(0xFFA16A00),
      hcDark: Color(0xFFFEDF43),
    ),
    0xFF4CAF50: (
      light: Color(0xFF34C759),
      dark: Color(0xFF30D158),
      hcLight: Color(0xFF008932),
      hcDark: Color(0xFF4AD968),
    ),
    0xFF009688: (
      light: Color(0xFF00C3D0),
      dark: Color(0xFF00D2E0),
      hcLight: Color(0xFF008198),
      hcDark: Color(0xFF3BDDEC),
    ),
    0xFF2196F3: (
      light: Color(0xFF0088FF),
      dark: Color(0xFF0091FF),
      hcLight: Color(0xFF1E6EF4),
      hcDark: Color(0xFF5CB8FF),
    ),
    0xFF9C27B0: (
      light: Color(0xFFCB30E0),
      dark: Color(0xFFDB34F2),
      hcLight: Color(0xFFB02FC2),
      hcDark: Color(0xFFEA8DFF),
    ),
    0xFFE91E63: (
      // iOS systemPink (#FF2D55) 色相 349° 与红色几乎重叠；改用 macOS 系统设置真粉色（色相 332°）
      light: Color(0xFFF74F9E),
      dark: Color(0xFFFF66B0),
      hcLight: Color(0xFFC81D74),
      hcDark: Color(0xFFFF8AC4),
    ),
    0xFF607D8B: (
      // Apple Graphite / systemGray
      light: Color(0xFF8E8E93),
      dark: Color(0xFF98989D),
      hcLight: Color(0xFF6C6C70),
      hcDark: Color(0xFFAEAEB2),
    ),
    // 兼容旧版已保存的靛蓝 / 青蓝预设
    0xFF3F51B5: (
      light: Color(0xFF6155F5),
      dark: Color(0xFF6D7CFF),
      hcLight: Color(0xFF564ADE),
      hcDark: Color(0xFFA7AAFF),
    ),
    0xFF00BCD4: (
      light: Color(0xFF00C0E8),
      dark: Color(0xFF3CD3FE),
      hcLight: Color(0xFF007EAE),
      hcDark: Color(0xFF6DD9FF),
    ),
  };

  /// 解析 Apple 风格的强调色：
  /// - 命中预设时直接返回 Apple HIG 官方明暗 / 高对比系统色，避免被 M3 `tonalSpot` 压成莫兰迪灰；
  /// - 动态色（如 macOS `controlAccentColor`）或自定义色直接保留原色色度，仅在极端明度或高对比模式下微调。
  static Color resolveAppleAccentColor(
    Color seedColor, {
    required Brightness brightness,
    bool isHighContrast = false,
  }) {
    final isDark = brightness == Brightness.dark;
    final preset = _appleAccentPalette[seedColor.toARGB32()];
    if (preset != null) {
      if (isHighContrast) {
        return isDark ? preset.hcDark : preset.hcLight;
      }
      return isDark ? preset.dark : preset.light;
    }

    final hsl = HSLColor.fromColor(seedColor);
    if (isHighContrast) {
      final clamped = isDark
          ? hsl.lightness.clamp(0.65, 0.80)
          : hsl.lightness.clamp(0.25, 0.42);
      return hsl.withLightness(clamped).toColor();
    }
    if (isDark && hsl.lightness < 0.48) {
      return hsl.withLightness(0.55).toColor();
    }
    if (!isDark && hsl.lightness > 0.62) {
      return hsl.withLightness(0.48).toColor();
    }
    return seedColor;
  }

  /// 计算 Apple 强调色表面上的前景色（默认保持 Apple 原生高对比纯白，极亮强调色或高对比暗色自动切黑）。
  static Color appleOnAccentColor(
    Color accent, {
    required Brightness brightness,
    bool isHighContrast = false,
  }) {
    final threshold = isHighContrast && brightness == Brightness.dark
        ? 0.35
        : 0.58;
    return accent.computeLuminance() > threshold ? Colors.black : Colors.white;
  }

  /// 构建 Material 3 配色方案（默认 `tonalSpot` 莫兰迪柔和色阶；预设石墨灰使用 `neutral` 保持真实中性灰质感），
  /// 供正式主题与调色盘预览复用。
  static ColorScheme buildMaterialColorScheme(
    Color seedColor, {
    required Brightness brightness,
    bool isDynamic = false,
    double contrastLevel = 0.0,
  }) {
    // 预设粉色沿用 Colors.pink 持久化键，使用更偏玫粉的种子色在莫兰迪色阶下与红色拉开区分。
    final effectiveSeed = !isDynamic && seedColor.toARGB32() == 0xFFE91E63
        ? const Color(0xFFF74F9E)
        : seedColor;
    // tonalSpot 会把低饱和色强制拉高到 chroma=36，导致石墨灰（blueGrey）变成青蓝色；
    // 预设石墨灰使用 M3 原生 neutral 变体，保留克制的冷灰莫兰迪质感。
    final variant = !isDynamic && seedColor.toARGB32() == 0xFF607D8B
        ? DynamicSchemeVariant.neutral
        : DynamicSchemeVariant.tonalSpot;
    final base = ColorScheme.fromSeed(
      seedColor: effectiveSeed,
      brightness: brightness,
      dynamicSchemeVariant: variant,
      contrastLevel: contrastLevel,
    );
    final secondarySeed = getSecondaryForSeed(seedColor, isDynamic: isDynamic);
    if (secondarySeed == null) return base;
    return _withRefinedSecondary(
      base,
      secondarySeed,
      contrastLevel: contrastLevel,
    );
  }

  /// 仅为经典棕色主题提供暗金辅色；其他预设与系统动态配色保留 M3 原生和谐的
  /// tonal secondary 色阶，避免选中胶囊与 primaryContainer 争夺焦点。
  static Color? getSecondaryForSeed(Color seed, {bool isDynamic = false}) {
    if (isDynamic) return null;
    if (seed == Colors.brown) return _secondarySeed;
    return null;
  }

  /// 从 ColorScheme 构建 ThemeData
  static ThemeData buildTheme(
    ColorScheme baseColorScheme, [
    Color? secondarySeed,
    double contrastLevel = 0.0,
  ]) {
    final colorScheme = secondarySeed == null
        ? baseColorScheme
        : _withRefinedSecondary(
            baseColorScheme,
            secondarySeed,
            contrastLevel: contrastLevel,
          );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      // M3 Expressive 页面过渡
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
        },
      ),
      // AppBar 主题
      appBarTheme: AppBarTheme(
        centerTitle: true,
        scrolledUnderElevation: 2,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
      ),
      // Card 主题
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        color: colorScheme.surfaceContainerLow,
      ),
      // FAB 主题
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      // Divider 主题
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant,
        thickness: 1,
      ),
      // ListTile 主题
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      // M3 Dialog Theme
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        backgroundColor: colorScheme.surfaceContainerHigh,
      ),
      // M3 Button Themes
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(100),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        ),
      ),
      // M3 Input Decoration Theme
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: colorScheme.error, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: colorScheme.error, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
      bottomAppBarTheme: BottomAppBarThemeData(
        color: colorScheme.surfaceContainer,
        elevation: 0,
        height: kToolbarHeight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      // M3 NavigationBar Theme
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colorScheme.surfaceContainer,
        indicatorColor: colorScheme.secondaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        height: 80,
      ),
      // M3 NavigationRail Theme
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colorScheme.surface,
        indicatorColor: colorScheme.secondaryContainer,
        selectedIconTheme: IconThemeData(
          color: colorScheme.onSecondaryContainer,
        ),
        unselectedIconTheme: IconThemeData(color: colorScheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          color: colorScheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      // M3 NavigationDrawer Theme（大屏永久侧边导航栏：胶囊同时包裹图标和文字）
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        tileHeight: 52,
        indicatorColor: colorScheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 14,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          );
        }),
      ),
      // M3 2024+ Slider 样式：垂直手柄 + 轨道间隙 + 拖动数值气泡
      sliderTheme: SliderThemeData(
        trackHeight: 16,
        trackGap: 6,
        trackShape: const GappedSliderTrackShape(),
        thumbShape: const HandleThumbShape(),
        thumbSize: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed) ||
              states.contains(WidgetState.focused)) {
            return const Size(2, 44);
          }
          return const Size(4, 44);
        }),
        tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 2.0),
        activeTickMarkColor: colorScheme.onPrimary,
        inactiveTickMarkColor: colorScheme.onSecondaryContainer,
        disabledActiveTickMarkColor: colorScheme.onSurface.withValues(
          alpha: 0.38,
        ),
        disabledInactiveTickMarkColor: colorScheme.onSurface.withValues(
          alpha: 0.38,
        ),
        disabledThumbColor: colorScheme.onSurface.withValues(alpha: 0.38),
        disabledActiveTrackColor: colorScheme.onSurface.withValues(alpha: 0.38),
        disabledInactiveTrackColor: colorScheme.onSurface.withValues(
          alpha: 0.12,
        ),
        overlayColor: colorScheme.primary.withValues(alpha: 0.12),
        valueIndicatorShape: const RoundedRectSliderValueIndicatorShape(),
        showValueIndicator: ShowValueIndicator.onDrag,
        activeTrackColor: colorScheme.primary,
        inactiveTrackColor: colorScheme.secondaryContainer,
        thumbColor: colorScheme.primary,
        valueIndicatorColor: colorScheme.inverseSurface,
        valueIndicatorTextStyle: TextStyle(
          fontSize: Dimen.labelLarge,
          color: colorScheme.onInverseSurface,
          fontWeight: FontWeight.w500,
        ),
      ),
      // M3 2024+ 进度条样式：圆角端点、轨道间隙与停顿点
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.secondaryContainer,
        circularTrackColor: colorScheme.secondaryContainer,
        stopIndicatorColor: colorScheme.primary,
        strokeCap: StrokeCap.round,
        trackGap: 4,
        borderRadius: BorderRadius.circular(4),
      ),
      // M3 Switch：选中/未选中滑块图标，提升辨识度与色弱友好度
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const Icon(Icons.check);
          }
          return const Icon(Icons.close);
        }),
      ),
      // M3 SnackBar：悬浮圆角 + inverseSurface 色阶
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: TextStyle(color: colorScheme.onInverseSurface),
        actionTextColor: colorScheme.inversePrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static ColorScheme _withRefinedSecondary(
    ColorScheme base,
    Color secondarySeed, {
    double contrastLevel = 0.0,
  }) {
    final accent = ColorScheme.fromSeed(
      seedColor: secondarySeed,
      brightness: base.brightness,
      contrastLevel: contrastLevel,
    );
    return base.copyWith(
      secondary: accent.primary,
      onSecondary: accent.onPrimary,
      secondaryContainer: accent.primaryContainer,
      onSecondaryContainer: accent.onPrimaryContainer,
      secondaryFixed: accent.primaryFixed,
      secondaryFixedDim: accent.primaryFixedDim,
      onSecondaryFixed: accent.onPrimaryFixed,
      onSecondaryFixedVariant: accent.onPrimaryFixedVariant,
    );
  }

  /// 从种子色构建亮色主题（Material 3 莫兰迪柔和色阶）
  static ThemeData buildLightTheme(
    Color seedColor, {
    bool isDynamic = false,
    double contrastLevel = 0.0,
  }) {
    final colorScheme = buildMaterialColorScheme(
      seedColor,
      brightness: Brightness.light,
      isDynamic: isDynamic,
      contrastLevel: contrastLevel,
    );
    return buildTheme(colorScheme, null, contrastLevel);
  }

  /// 从种子色构建暗色主题（Material 3 莫兰迪柔和色阶）
  static ThemeData buildDarkTheme(
    Color seedColor, {
    bool isDynamic = false,
    double contrastLevel = 0.0,
  }) {
    final colorScheme = buildMaterialColorScheme(
      seedColor,
      brightness: Brightness.dark,
      isDynamic: isDynamic,
      contrastLevel: contrastLevel,
    );
    return buildTheme(colorScheme, null, contrastLevel);
  }

  /// 高对比度亮色主题（响应系统高对比度无障碍设置）
  static ThemeData buildHighContrastLightTheme(
    Color seedColor, {
    bool isDynamic = false,
  }) {
    return buildLightTheme(seedColor, isDynamic: isDynamic, contrastLevel: 1.0);
  }

  /// 根据当前生效的设计风格调整 [ThemeData]：
  /// Apple 风格下关闭水波纹、采用 Apple HIG 高饱和系统强调色、精校 macOS / iOS 系统色阶、
  /// 紧凑桌面密度与细分割线，并同步 [CupertinoThemeData]；高对比度无障碍模式下启用高对比色阶与实色边界。
  static ThemeData applyDesignStyle(
    ThemeData base, {
    required bool isAppleStyle,
    bool isMacDesktop = false,
    bool isHighContrast = false,
    Color? seedColor,
  }) {
    if (!isAppleStyle) {
      final cupertinoTheme = buildCupertinoTheme(
        base.colorScheme,
        isMacDesktop: isMacDesktop,
        isHighContrast: isHighContrast,
      );
      final colorScheme = base.colorScheme;
      final isDark = base.brightness == Brightness.dark;
      final expressiveTypography = Typography.material2025(
        platform: base.platform,
        colorScheme: colorScheme,
      );
      final expressiveTextTheme = isDark
          ? expressiveTypography.white
          : expressiveTypography.black;
      // expressiveTextTheme 仅提供字体族与颜色，不含 locale 几何属性；
      // ThemeData.localize 只合并 textTheme/primaryTextTheme，不会合并导航与顶栏主题的 TextStyle，
      // 因此此处先合并 material2025 几何字阶（AppBar 用 titleLargeEmphasized 22sp/w500，
      // 导航标签用 labelMedium/labelMediumEmphasized 12sp w500/w700），
      // 并显式保持 inherit: true 以便与 Apple 主题平滑 lerp。
      final navTextTheme = expressiveTypography.englishLike.merge(
        expressiveTextTheme,
      );
      final appBarTitleStyle =
          (navTextTheme.titleLargeEmphasized ?? navTextTheme.titleLarge)
              ?.copyWith(inherit: true, color: colorScheme.onSurface);
      final navSelectedLabelStyle =
          (navTextTheme.labelMediumEmphasized ?? navTextTheme.labelMedium)
              ?.copyWith(inherit: true, color: colorScheme.secondary);
      final navUnselectedLabelStyle = navTextTheme.labelMedium?.copyWith(
        inherit: true,
        color: colorScheme.onSurfaceVariant,
      );
      final navDisabledLabelStyle = navTextTheme.labelMedium?.copyWith(
        inherit: true,
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
      );
      final drawerSelectedLabelStyle =
          (navTextTheme.labelLargeEmphasized ?? navTextTheme.labelLarge)
              ?.copyWith(
                inherit: true,
                color: colorScheme.onSecondaryContainer,
              );
      final drawerUnselectedLabelStyle = navTextTheme.labelLarge?.copyWith(
        inherit: true,
        color: colorScheme.onSurfaceVariant,
      );
      OutlineInputBorder outlineBorder(Color color, [double width = 1]) =>
          OutlineInputBorder(
            borderRadius: BorderRadius.circular(Dimen.radiusXS),
            borderSide: BorderSide(color: color, width: width),
          );
      final defaultInputBorder = outlineBorder(colorScheme.outline);
      return base.copyWith(
        typography: expressiveTypography,
        textTheme: expressiveTextTheme,
        primaryTextTheme: expressiveTextTheme,
        // M3 纯 tonal 滚动变色（常规 surface → 滚动态 surfaceContainer），关闭旧版 elevation tint 叠色
        appBarTheme: AppBarTheme(
          centerTitle: true,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          backgroundColor: WidgetStateColor.resolveWith((states) {
            if (states.contains(WidgetState.scrolledUnder)) {
              return colorScheme.surfaceContainer;
            }
            return colorScheme.surface;
          }),
          foregroundColor: colorScheme.onSurface,
          titleTextStyle: appBarTitleStyle,
        ),
        // 收敛为标准 M3 Outlined TextField（4dp 圆角 + outline 描边 + 聚焦 2dp primary 描边）
        inputDecorationTheme: InputDecorationTheme(
          filled: false,
          border: defaultInputBorder,
          enabledBorder: defaultInputBorder,
          focusedBorder: outlineBorder(colorScheme.primary, 2),
          errorBorder: outlineBorder(colorScheme.error),
          focusedErrorBorder: outlineBorder(colorScheme.error, 2),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
        // Material 分支不覆写 circularTrackColor，交由 M3 原生规则处理：
        // 不定态加载圈无闭合底轨，定态加载环自动回落 secondaryContainer 轨道。
        progressIndicatorTheme: ProgressIndicatorThemeData(
          color: base.progressIndicatorTheme.color,
          linearTrackColor: base.progressIndicatorTheme.linearTrackColor,
          stopIndicatorColor: base.progressIndicatorTheme.stopIndicatorColor,
          strokeCap: base.progressIndicatorTheme.strokeCap,
          trackGap: base.progressIndicatorTheme.trackGap,
          borderRadius: base.progressIndicatorTheme.borderRadius,
        ),
        filledButtonTheme: const FilledButtonThemeData(
          variant: StyleVariant.material3Expressive,
        ),
        outlinedButtonTheme: const OutlinedButtonThemeData(
          variant: StyleVariant.material3Expressive,
        ),
        textButtonTheme: const TextButtonThemeData(
          variant: StyleVariant.material3Expressive,
        ),
        elevatedButtonTheme: const ElevatedButtonThemeData(
          variant: StyleVariant.material3Expressive,
        ),
        iconButtonTheme: const IconButtonThemeData(
          variant: StyleVariant.material3Expressive,
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
          variant: StyleVariant.material3Expressive,
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Dimen.radiusL),
          ),
        ),
        menuTheme: MenuThemeData(
          style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(
              colorScheme.surfaceContainer,
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Dimen.radiusL),
              ),
            ),
          ),
        ),
        bottomAppBarTheme: base.bottomAppBarTheme.copyWith(height: 64),
        navigationBarTheme: base.navigationBarTheme.copyWith(
          height: 64,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return navDisabledLabelStyle;
            }
            return states.contains(WidgetState.selected)
                ? navSelectedLabelStyle
                : navUnselectedLabelStyle;
          }),
        ),
        navigationRailTheme: base.navigationRailTheme.copyWith(
          backgroundColor: colorScheme.surfaceContainer,
          selectedLabelTextStyle: navSelectedLabelStyle,
          unselectedLabelTextStyle: navUnselectedLabelStyle,
        ),
        navigationDrawerTheme: base.navigationDrawerTheme.copyWith(
          backgroundColor: colorScheme.surfaceContainer,
          tileHeight: 56,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? drawerSelectedLabelStyle
                : drawerUnselectedLabelStyle;
          }),
        ),
        cupertinoOverrideTheme: cupertinoTheme,
      );
    }

    final isDark = base.brightness == Brightness.dark;
    final useNativeCupertinoColors = AppleNativeService.isRealApplePlatform;
    // macOS：内容区纯白/深炭灰 + 柔和浅灰侧边栏；iOS：标准系统分组灰底 + 卡片白底；
    // 真实 Apple 平台优先解析 CupertinoColors 动态语义色；高对比度模式下保留 contrastLevel: 1.0 高对比色阶。
    final canvasBg = _appleCanvasBackground(
      base.colorScheme,
      isMacDesktop: isMacDesktop,
      isHighContrast: isHighContrast,
    );
    final sidebarOrCardBg = isHighContrast
        ? base.colorScheme.surfaceContainerLow
        : (isMacDesktop
              ? (isDark ? const Color(0xFF232326) : const Color(0xFFF4F4F6))
              : (useNativeCupertinoColors
                    ? _resolveCupertinoColor(
                        CupertinoColors.secondarySystemGroupedBackground,
                        isDark: isDark,
                      )
                    : (isDark
                          ? const Color(0xFF1C1C1E)
                          : const Color(0xFFFFFFFF))));
    final elevatedBg = isHighContrast
        ? base.colorScheme.surfaceContainerHigh
        : (isMacDesktop
              ? (isDark ? const Color(0xFF2B2B2E) : const Color(0xFFF7F7F9))
              : (useNativeCupertinoColors
                    ? _resolveCupertinoColor(
                        isDark
                            ? CupertinoColors.tertiarySystemBackground
                            : CupertinoColors.systemBackground,
                        isDark: isDark,
                      )
                    : (isDark
                          ? const Color(0xFF2C2C2E)
                          : const Color(0xFFFFFFFF))));
    final separatorColor = isHighContrast
        ? base.colorScheme.outline
        : (useNativeCupertinoColors
              ? _resolveCupertinoColor(
                  CupertinoColors.separator,
                  isDark: isDark,
                )
              : (isDark
                    ? Colors.white.withValues(alpha: 0.11)
                    : Colors.black.withValues(alpha: 0.09)));
    final borderWidth = isHighContrast ? 1.0 : 0.5;
    final appleAccent = seedColor != null
        ? resolveAppleAccentColor(
            seedColor,
            brightness: base.brightness,
            isHighContrast: isHighContrast,
          )
        : null;
    final appleOnAccent = appleAccent != null
        ? appleOnAccentColor(
            appleAccent,
            brightness: base.brightness,
            isHighContrast: isHighContrast,
          )
        : null;
    final applePrimaryContainer = appleAccent != null
        ? Color.alphaBlend(
            appleAccent.withValues(
              alpha: isHighContrast
                  ? (isDark ? 0.32 : 0.20)
                  : (isDark ? 0.24 : 0.14),
            ),
            sidebarOrCardBg,
          )
        : null;
    final appleOnPrimaryContainer = appleAccent != null
        ? (isHighContrast ? base.colorScheme.onSurface : appleAccent)
        : null;

    final colorScheme = isHighContrast
        ? base.colorScheme.copyWith(
            primary: appleAccent,
            onPrimary: appleOnAccent,
            primaryContainer: applePrimaryContainer,
            onPrimaryContainer: appleOnPrimaryContainer,
            outlineVariant: separatorColor,
          )
        : base.colorScheme.copyWith(
            primary: appleAccent,
            onPrimary: appleOnAccent,
            primaryContainer: applePrimaryContainer,
            onPrimaryContainer: appleOnPrimaryContainer,
            surface: canvasBg,
            surfaceContainerLow: sidebarOrCardBg,
            surfaceContainer: isDark
                ? const Color(0xFF222225)
                : const Color(0xFFF6F6F8),
            surfaceContainerHigh: elevatedBg,
            surfaceContainerHighest: isDark
                ? const Color(0xFF343438)
                : const Color(0xFFE8E8ED),
            outlineVariant: separatorColor,
          );

    final density = isMacDesktop
        ? const VisualDensity(horizontal: -2, vertical: -2)
        : VisualDensity.standard;

    final appleButtonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(isMacDesktop ? 8 : 10),
    );
    final shapeStyle = ButtonStyle(
      shape: WidgetStatePropertyAll(appleButtonShape),
    );

    final inputRadius = BorderRadius.circular(isMacDesktop ? 8 : 10);
    OutlineInputBorder appleInputBorder(Color color, double width) =>
        OutlineInputBorder(
          borderRadius: inputRadius,
          borderSide: BorderSide(color: color, width: width),
        );
    final inputFill = isHighContrast
        ? colorScheme.surfaceContainerLow
        : (useNativeCupertinoColors
              ? _resolveCupertinoColor(
                  CupertinoColors.tertiarySystemFill,
                  isDark: isDark,
                )
              : colorScheme.surfaceContainerHighest.withValues(
                  alpha: isDark ? 0.55 : 0.65,
                ));
    final appleTextTheme = _buildAppleTextTheme(
      base.textTheme,
      isMacDesktop: isMacDesktop,
    );

    return base.copyWith(
      colorScheme: colorScheme,
      textTheme: appleTextTheme,
      visualDensity: density,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        isDense: isMacDesktop,
        border: appleInputBorder(separatorColor, borderWidth),
        enabledBorder: appleInputBorder(separatorColor, borderWidth),
        focusedBorder: appleInputBorder(colorScheme.primary, 1.5),
        errorBorder: appleInputBorder(colorScheme.error, borderWidth),
        focusedErrorBorder: appleInputBorder(colorScheme.error, 1.5),
        contentPadding: isMacDesktop
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: shapeStyle.merge(base.filledButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: shapeStyle.merge(base.outlinedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: shapeStyle.merge(base.textButtonTheme.style),
      ),
      cupertinoOverrideTheme: buildCupertinoTheme(
        colorScheme,
        isMacDesktop: isMacDesktop,
        isHighContrast: isHighContrast,
      ),
      scaffoldBackgroundColor: canvasBg,
      splashFactory: NoSplash.splashFactory,
      highlightColor: colorScheme.onSurface.withValues(alpha: 0.05),
      hoverColor: colorScheme.onSurface.withValues(alpha: 0.045),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.fuchsia: CupertinoPageTransitionsBuilder(),
        },
      ),
      dividerTheme: DividerThemeData(
        color: separatorColor,
        thickness: borderWidth,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(isMacDesktop ? 10 : 12),
          side: BorderSide(color: separatorColor, width: borderWidth),
        ),
        color: sidebarOrCardBg,
      ),
      iconButtonTheme: isMacDesktop
          ? IconButtonThemeData(
              style: IconButton.styleFrom(
                minimumSize: const Size(30, 30),
                padding: const EdgeInsets.all(6),
                iconSize: 17,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            )
          : null,
      popupMenuTheme: PopupMenuThemeData(
        elevation: 6,
        color: isHighContrast
            ? colorScheme.surfaceContainerHigh
            : (isDark ? const Color(0xFF2A2A2D) : const Color(0xFFFBFBFD)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: separatorColor, width: borderWidth),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 4,
        backgroundColor: isHighContrast
            ? colorScheme.surfaceContainerHigh
            : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFFDFDFF)),
        contentTextStyle: TextStyle(
          fontSize: isMacDesktop ? 13 : 14,
          color: colorScheme.onSurface,
        ),
        actionTextColor: colorScheme.primary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: separatorColor, width: borderWidth),
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: !isMacDesktop,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: canvasBg,
        foregroundColor: colorScheme.onSurface,
      ),
    );
  }

  static Color _resolveCupertinoColor(
    CupertinoDynamicColor dynamic, {
    required bool isDark,
  }) => isDark ? dynamic.darkColor : dynamic.color;

  static Color _appleCanvasBackground(
    ColorScheme colorScheme, {
    required bool isMacDesktop,
    required bool isHighContrast,
  }) {
    if (isHighContrast) return colorScheme.surface;
    final isDark = colorScheme.brightness == Brightness.dark;
    if (isMacDesktop) {
      return isDark ? const Color(0xFF1A1A1C) : const Color(0xFFFFFFFF);
    }
    if (AppleNativeService.isRealApplePlatform) {
      return _resolveCupertinoColor(
        CupertinoColors.systemGroupedBackground,
        isDark: isDark,
      );
    }
    return isDark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
  }

  /// 按 Apple HIG 分平台构建字阶（iOS/iPadOS 17/15/13 pt；macOS 13/12/11 pt），
  /// 显式保持 `inherit: true` 且不引入任何 M3E Emphasized 字阶字段。
  static TextTheme _buildAppleTextTheme(
    TextTheme base, {
    required bool isMacDesktop,
  }) {
    TextStyle scale(
      TextStyle? style,
      double fontSize, {
      FontWeight? fontWeight,
    }) {
      return (style ?? const TextStyle()).copyWith(
        inherit: true,
        fontSize: fontSize,
        fontWeight: fontWeight ?? style?.fontWeight,
      );
    }

    if (isMacDesktop) {
      return base.copyWith(
        titleLarge: scale(base.titleLarge, 17, fontWeight: FontWeight.w600),
        titleMedium: scale(base.titleMedium, 14, fontWeight: FontWeight.w600),
        titleSmall: scale(base.titleSmall, 13, fontWeight: FontWeight.w600),
        bodyLarge: scale(base.bodyLarge, 13),
        bodyMedium: scale(base.bodyMedium, 12),
        bodySmall: scale(base.bodySmall, 11),
        labelLarge: scale(base.labelLarge, 13, fontWeight: FontWeight.w500),
        labelMedium: scale(base.labelMedium, 11, fontWeight: FontWeight.w500),
        labelSmall: scale(base.labelSmall, 10),
      );
    }

    return base.copyWith(
      titleLarge: scale(base.titleLarge, 22, fontWeight: FontWeight.w600),
      titleMedium: scale(base.titleMedium, 17, fontWeight: FontWeight.w600),
      titleSmall: scale(base.titleSmall, 15, fontWeight: FontWeight.w600),
      bodyLarge: scale(base.bodyLarge, 17),
      bodyMedium: scale(base.bodyMedium, 15),
      bodySmall: scale(base.bodySmall, 13),
      labelLarge: scale(base.labelLarge, 15, fontWeight: FontWeight.w500),
      labelMedium: scale(base.labelMedium, 13, fontWeight: FontWeight.w500),
      labelSmall: scale(base.labelSmall, 11),
    );
  }

  /// 构建与当前配色方案同步的 [CupertinoThemeData]。
  static CupertinoThemeData buildCupertinoTheme(
    ColorScheme colorScheme, {
    bool isMacDesktop = false,
    bool isHighContrast = false,
  }) {
    final isDark = colorScheme.brightness == Brightness.dark;
    return CupertinoThemeData(
      brightness: colorScheme.brightness,
      primaryColor: colorScheme.primary,
      primaryContrastingColor: colorScheme.onPrimary,
      scaffoldBackgroundColor: _appleCanvasBackground(
        colorScheme,
        isMacDesktop: isMacDesktop,
        isHighContrast: isHighContrast,
      ),
      barBackgroundColor: isHighContrast
          ? colorScheme.surfaceContainerHigh
          : (isDark ? const Color(0xCC1E1E20) : const Color(0xDDF9F9FB)),
    );
  }

  /// 高对比度暗色主题（响应系统高对比度无障碍设置）
  static ThemeData buildHighContrastDarkTheme(
    Color seedColor, {
    bool isDynamic = false,
  }) {
    return buildDarkTheme(seedColor, isDynamic: isDynamic, contrastLevel: 1.0);
  }
}
