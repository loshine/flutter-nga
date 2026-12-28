import 'dart:async';

import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/utils/dynamic_color_service.dart';
import 'package:flutter_nga/utils/native_theme_service.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

const String _keySeedColorValue = PrefsKeys.seedColorValue;
const String _keyUseDynamicColor = PrefsKeys.useDynamicColor;
const String _keyDarkModeMediaDimEnabled = PrefsKeys.darkModeMediaDimEnabled;
const String _keyDarkModeMediaDimOpacity = PrefsKeys.darkModeMediaDimOpacity;

/// 深色模式媒体遮罩默认不透明度（20%），可将纯白截图压暗至柔和灰白。
const double kDefaultDarkMediaDimOpacity = 0.20;

/// 深色模式媒体遮罩最小 / 最大不透明度及滑块分段数（5% ~ 60%，步进 5%）。
const double kMinDarkMediaDimOpacity = 0.05;
const double kMaxDarkMediaDimOpacity = 0.60;
const int kDarkMediaDimDivisions = 11;

/// 将存储或输入的遮罩系数钳位到合法范围；非法或为空时回退默认值。
double clampDarkMediaDimOpacity(double? value) {
  if (value == null || !value.isFinite) {
    return kDefaultDarkMediaDimOpacity;
  }
  return value.clamp(kMinDarkMediaDimOpacity, kMaxDarkMediaDimOpacity);
}

/// 预设主题色列表（10 个色相均匀分布、在 M3E 莫兰迪与 Apple HIG 系统色下均高辨识度）
class ThemeColors {
  static const List<Color> presets = [
    Colors.brown, // 默认 - 棕色
    Colors.red, // 红色
    Colors.orange, // 橙色
    Colors.amber, // 金黄
    Colors.green, // 绿色
    Colors.teal, // 青色
    Colors.blue, // 蓝色
    Colors.purple, // 紫色
    Colors.pink, // 粉色
    Colors.blueGrey, // 石墨灰
  ];

  static const List<String> names = [
    "棕色",
    "红色",
    "橙色",
    "金黄",
    "绿色",
    "青色",
    "蓝色",
    "紫色",
    "粉色",
    "石墨灰",
  ];

  static Color get defaultColor => presets.first;
}

class ThemeState {
  final AdaptiveThemeMode? mode;
  final Color seedColor;
  final bool useDynamicColor;
  final Color? dynamicSeedColor;

  /// 深色模式下是否为图片和视频叠加暗化遮罩（默认开启）。
  final bool darkMediaDimEnabled;

  /// 深色模式下图片和视频暗化遮罩不透明度（范围 0.05 ~ 0.60，默认 0.20）。
  final double darkMediaDimOpacity;

  ThemeState({
    this.mode,
    Color? seedColor,
    this.useDynamicColor = false,
    this.dynamicSeedColor,
    this.darkMediaDimEnabled = true,
    double? darkMediaDimOpacity,
  }) : seedColor = seedColor ?? ThemeColors.defaultColor,
       darkMediaDimOpacity = clampDarkMediaDimOpacity(darkMediaDimOpacity);

  /// 当前平台是否提供系统动态强调色
  bool get isDynamicColorAvailable => dynamicSeedColor != null;

  /// 动态配色已开启且平台返回了有效强调色
  bool get isDynamicColorActive => useDynamicColor && dynamicSeedColor != null;

  /// 实际生效的主题种子色
  Color get effectiveSeedColor =>
      isDynamicColorActive ? dynamicSeedColor! : seedColor;

  /// 按当前界面风格判断是否启用动态配色（Apple 风格下动态取色失效，同时保留存储偏好供切回 Material 时恢复）。
  bool isDynamicColorActiveFor({required bool isAppleStyle}) =>
      !isAppleStyle && isDynamicColorActive;

  /// 按当前界面风格解析实际生效的主题种子色。
  Color effectiveSeedColorFor({required bool isAppleStyle}) =>
      isDynamicColorActiveFor(isAppleStyle: isAppleStyle)
      ? dynamicSeedColor!
      : seedColor;

  String get modeName {
    switch (mode) {
      case AdaptiveThemeMode.light:
        return "亮色主题";
      case AdaptiveThemeMode.dark:
        return "暗色主题";
      case AdaptiveThemeMode.system:
      case null:
        return "跟随系统";
    }
  }

  String get seedColorName {
    final target = seedColor.toARGB32();
    for (var i = 0; i < ThemeColors.presets.length; i++) {
      if (ThemeColors.presets[i].toARGB32() == target) {
        return ThemeColors.names[i];
      }
    }
    return "自定义";
  }

  /// 当前颜色方案展示名（动态配色优先）
  String get colorDisplayName => isDynamicColorActive ? "动态配色" : seedColorName;

  /// 按当前界面风格返回颜色方案展示名（Apple 风格不展示「动态配色」）。
  String colorDisplayNameFor({required bool isAppleStyle}) =>
      isDynamicColorActiveFor(isAppleStyle: isAppleStyle)
      ? "动态配色"
      : seedColorName;

  ThemeState copyWith({
    AdaptiveThemeMode? mode,
    Color? seedColor,
    bool? useDynamicColor,
    Color? dynamicSeedColor,
    bool? darkMediaDimEnabled,
    double? darkMediaDimOpacity,
  }) {
    return ThemeState(
      mode: mode ?? this.mode,
      seedColor: seedColor ?? this.seedColor,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      dynamicSeedColor: dynamicSeedColor ?? this.dynamicSeedColor,
      darkMediaDimEnabled: darkMediaDimEnabled ?? this.darkMediaDimEnabled,
      darkMediaDimOpacity: darkMediaDimOpacity ?? this.darkMediaDimOpacity,
    );
  }
}

class ThemeNotifier extends Notifier<ThemeState> {
  /// [initialState] 通常由 `main()` 在 `runApp` 前通过 [loadSaved] 预读后注入，
  /// 保证首帧就使用已保存的主题色，而不是先用默认色。
  ThemeNotifier([this._initialState]);

  final ThemeState? _initialState;

  @override
  ThemeState build() => _initialState ?? ThemeState();

  /// 读取已保存的主题模式、主题色与系统动态配色，可在 `runApp` 前调用。
  static Future<ThemeState> loadSaved() async {
    // 先取 AppPreferences：它会等待旧版设置迁移完成（含 adaptive_theme 的
    // 亮/暗模式），再读主题模式才不会读到迁移前的空值。
    final prefs = await AppPreferences.instance();
    final mode = await AdaptiveTheme.getThemeMode();
    final seedColor = seedColorFromValue(prefs.getInt(_keySeedColorValue));
    final useDynamicColor = prefs.getBool(_keyUseDynamicColor) ?? false;
    final darkMediaDimEnabled =
        prefs.getBool(_keyDarkModeMediaDimEnabled) ?? true;
    final darkMediaDimOpacity = prefs.getDouble(_keyDarkModeMediaDimOpacity);
    final dynamicSeedColor = await DynamicColorService.getSystemAccentColor();
    return ThemeState(
      mode: mode,
      seedColor: seedColor,
      useDynamicColor: useDynamicColor,
      dynamicSeedColor: dynamicSeedColor,
      darkMediaDimEnabled: darkMediaDimEnabled,
      darkMediaDimOpacity: darkMediaDimOpacity,
    );
  }

  /// 把保存的 ARGB 值还原为颜色。
  ///
  /// 命中预设时返回预设里的 [MaterialColor] 实例：[Color] 的 `==` 会比较
  /// runtimeType，直接用 `Color(value)` 会导致预设匹配失败（主题色名称显示
  /// 为「自定义」、辅色回退为默认值）。
  @visibleForTesting
  static Color seedColorFromValue(int? value) {
    if (value == null) return ThemeColors.defaultColor;
    for (final preset in ThemeColors.presets) {
      if (preset.toARGB32() == value) return preset;
    }
    return Color(value);
  }

  Future<void> refresh() async {
    final saved = await loadSaved();
    state = saved;
  }

  void update(BuildContext context, AdaptiveThemeMode adaptiveThemeMode) {
    AdaptiveTheme.of(context).setThemeMode(adaptiveThemeMode);
    state = state.copyWith(mode: adaptiveThemeMode);
    unawaited(NativeThemeService.setNightMode(adaptiveThemeMode));
  }

  Future<void> setUseDynamicColor(BuildContext context, bool enabled) async {
    final adaptiveTheme = AdaptiveTheme.of(context);
    final prefs = await AppPreferences.instance();
    await prefs.setBool(_keyUseDynamicColor, enabled);
    state = state.copyWith(useDynamicColor: enabled);
    _applyThemeWithRef(adaptiveTheme, state);
  }

  Future<void> setDarkMediaDimEnabled(bool enabled) async {
    if (enabled == state.darkMediaDimEnabled) return;
    state = state.copyWith(darkMediaDimEnabled: enabled);
    final prefs = await AppPreferences.instance();
    await prefs.setBool(_keyDarkModeMediaDimEnabled, enabled);
  }

  Future<void> setDarkMediaDimOpacity(
    double opacity, {
    bool persist = true,
  }) async {
    final normalized = clampDarkMediaDimOpacity((opacity * 100).round() / 100);
    if (normalized != state.darkMediaDimOpacity) {
      state = state.copyWith(darkMediaDimOpacity: normalized);
    }
    if (!persist) return;
    final prefs = await AppPreferences.instance();
    await prefs.setDouble(_keyDarkModeMediaDimOpacity, normalized);
  }

  Future<void> setSeedColor(BuildContext context, Color color) async {
    // Get AdaptiveTheme reference before async gap
    final adaptiveTheme = AdaptiveTheme.of(context);

    final prefs = await AppPreferences.instance();
    await prefs.setInt(_keySeedColorValue, color.toARGB32());
    await prefs.setBool(_keyUseDynamicColor, false);
    state = state.copyWith(seedColor: color, useDynamicColor: false);

    // Apply theme using AdaptiveTheme API
    _applyThemeWithRef(adaptiveTheme, state);
  }

  void _applyThemeWithRef(
    AdaptiveThemeManager<ThemeData> adaptiveTheme,
    ThemeState next,
  ) {
    final seed = next.effectiveSeedColor;
    final isDynamic = next.isDynamicColorActive;
    adaptiveTheme.setTheme(
      light: ThemeBuilder.buildLightTheme(seed, isDynamic: isDynamic),
      dark: ThemeBuilder.buildDarkTheme(seed, isDynamic: isDynamic),
    );
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, ThemeState>(
  ThemeNotifier.new,
);
