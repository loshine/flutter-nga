import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';

/// 用户在设置中选择的界面设计风格偏好。
enum DesignStylePreference {
  /// 跟随当前平台：iOS / iPadOS / macOS 默认 Apple 规范，其余平台默认 Material You。
  auto('auto', '跟随平台', 'Apple 设备使用 Apple 规范，其余平台使用 Material You'),

  /// 强制使用 Material You (M3) 规范。
  material('material', 'Material You', '始终使用 Material 3 设计规范'),

  /// 强制使用 Apple HIG（含 Liquid Glass 视觉风格）。
  apple('apple', 'Apple 风格', '始终使用 Apple 人机界面规范（支持 Liquid Glass）');

  const DesignStylePreference(this.storageValue, this.label, this.subtitle);

  final String storageValue;
  final String label;
  final String subtitle;

  static DesignStylePreference fromStorage(String? value) {
    for (final item in values) {
      if (item.storageValue == value) return item;
    }
    return DesignStylePreference.auto;
  }
}

/// 实际生效的设计语言。
enum AppDesignStyle { material, apple }

class DesignStyleState {
  const DesignStyleState({
    this.preference = DesignStylePreference.auto,
    this.nativeLiquidGlassSupported = false,
    this.macTitlebarInset = 0,
    this.reduceTransparency = false,
  });

  final DesignStylePreference preference;

  /// 当前运行宿主是否支持原生 Liquid Glass（iOS 26+ / macOS 26+）。
  final bool nativeLiquidGlassSupported;

  /// macOS 启用融合标题栏时左上角红绿灯预留的水平安全区宽度（全屏、非 macOS 或 Material 模式为 0）。
  final double macTitlebarInset;

  /// 系统是否开启「降低透明度（Reduce Transparency）」无障碍偏好。
  final bool reduceTransparency;

  /// 按指定平台解析生效的设计风格。
  AppDesignStyle resolveFor(TargetPlatform platform) {
    return switch (preference) {
      DesignStylePreference.material => AppDesignStyle.material,
      DesignStylePreference.apple => AppDesignStyle.apple,
      DesignStylePreference.auto =>
        platform == TargetPlatform.iOS || platform == TargetPlatform.macOS
            ? AppDesignStyle.apple
            : AppDesignStyle.material,
    };
  }

  /// 当前宿主平台的生效风格。
  AppDesignStyle get effectiveStyle => resolveFor(defaultTargetPlatform);

  bool get isAppleStyle => effectiveStyle == AppDesignStyle.apple;

  /// 设置页副标题展示文本。
  String displaySummary(TargetPlatform platform) {
    final resolved = resolveFor(platform);
    final resolvedName = resolved == AppDesignStyle.apple
        ? 'Apple 风格'
        : 'Material You';
    if (preference == DesignStylePreference.auto) {
      return '跟随平台 · $resolvedName';
    }
    return resolvedName;
  }

  DesignStyleState copyWith({
    DesignStylePreference? preference,
    bool? nativeLiquidGlassSupported,
    double? macTitlebarInset,
    bool? reduceTransparency,
  }) {
    return DesignStyleState(
      preference: preference ?? this.preference,
      nativeLiquidGlassSupported:
          nativeLiquidGlassSupported ?? this.nativeLiquidGlassSupported,
      macTitlebarInset: macTitlebarInset ?? this.macTitlebarInset,
      reduceTransparency: reduceTransparency ?? this.reduceTransparency,
    );
  }
}

class DesignStyleNotifier extends Notifier<DesignStyleState> {
  DesignStyleNotifier([this._initialState]);

  final DesignStyleState? _initialState;

  @override
  DesignStyleState build() {
    AppleNativeService.setTrafficLightInsetListener((inset) {
      if (state.macTitlebarInset != inset) {
        state = state.copyWith(macTitlebarInset: inset);
      }
    });
    AppleNativeService.setReduceTransparencyListener((enabled) {
      if (state.reduceTransparency != enabled) {
        state = state.copyWith(reduceTransparency: enabled);
      }
    });
    ref.onDispose(() {
      AppleNativeService.setTrafficLightInsetListener(null);
      AppleNativeService.setReduceTransparencyListener(null);
    });
    return _initialState ?? const DesignStyleState();
  }

  /// 启动前预读已保存的界面风格和原生能力，并同步 macOS 窗口标题栏形态。
  static Future<DesignStyleState> loadSaved() async {
    final liquidGlassFuture = AppleNativeService.isLiquidGlassSupported();
    final reduceTransparencyFuture =
        AppleNativeService.isReduceTransparencyEnabled();
    final prefs = await AppPreferences.instance();
    final preference = DesignStylePreference.fromStorage(
      prefs.getString(PrefsKeys.designStyle),
    );
    final isAppleStyle = DesignStyleState(preference: preference).isAppleStyle;
    final (nativeLiquidGlassSupported, reduceTransparency, macInset) = await (
      liquidGlassFuture,
      reduceTransparencyFuture,
      AppleNativeService.setMacWindowStyle(appleStyle: isAppleStyle),
    ).wait;
    return DesignStyleState(
      preference: preference,
      nativeLiquidGlassSupported: nativeLiquidGlassSupported,
      macTitlebarInset: macInset,
      reduceTransparency: reduceTransparency,
    );
  }

  Future<void> setPreference(DesignStylePreference preference) async {
    if (state.preference == preference) return;
    final prefs = await AppPreferences.instance();
    await prefs.setString(PrefsKeys.designStyle, preference.storageValue);
    final next = state.copyWith(preference: preference);
    state = next;
    final macInset = await AppleNativeService.setMacWindowStyle(
      appleStyle: next.isAppleStyle,
    );
    if (state.macTitlebarInset != macInset) {
      state = state.copyWith(macTitlebarInset: macInset);
    }
  }
}

final designStyleProvider =
    NotifierProvider<DesignStyleNotifier, DesignStyleState>(
      DesignStyleNotifier.new,
    );

enum AppDesignStyleAspect {
  style,
  nativeLiquidGlass,
  macTitlebarInset,
  reduceTransparency,
}

/// 通过 InheritedModel 向整棵组件树按字段粒度透传当前生效的设计风格与原生能力，
/// 使普通 StatelessWidget 也能响应风格热切换，同时避免 `reduceTransparency` 或
/// `macTitlebarInset` 变动触发不相关子树重建。
class AppDesignStyleScope extends InheritedModel<AppDesignStyleAspect> {
  const AppDesignStyleScope({
    super.key,
    required this.style,
    required this.nativeLiquidGlassSupported,
    required this.macTitlebarInset,
    this.reduceTransparency = false,
    required super.child,
  });

  final AppDesignStyle style;
  final bool nativeLiquidGlassSupported;
  final double macTitlebarInset;
  final bool reduceTransparency;

  static AppDesignStyleScope? maybeOf(
    BuildContext context, [
    AppDesignStyleAspect? aspect,
  ]) {
    return InheritedModel.inheritFrom<AppDesignStyleScope>(
      context,
      aspect: aspect,
    );
  }

  /// 读取当前上下文生效的风格。测试中若未包裹 [AppDesignStyleScope]，
  /// 自动回退为按 `Theme.of(context).platform` 解析的默认平台风格。
  static AppDesignStyle styleOf(BuildContext context) {
    final scope = maybeOf(context, AppDesignStyleAspect.style);
    if (scope != null) return scope.style;
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS
        ? AppDesignStyle.apple
        : AppDesignStyle.material;
  }

  static bool nativeLiquidGlassOf(BuildContext context) {
    return maybeOf(
          context,
          AppDesignStyleAspect.nativeLiquidGlass,
        )?.nativeLiquidGlassSupported ??
        false;
  }

  static double macTitlebarInsetOf(BuildContext context) {
    return maybeOf(
          context,
          AppDesignStyleAspect.macTitlebarInset,
        )?.macTitlebarInset ??
        0;
  }

  static bool reduceTransparencyOf(BuildContext context) {
    return maybeOf(
          context,
          AppDesignStyleAspect.reduceTransparency,
        )?.reduceTransparency ??
        false;
  }

  @override
  bool updateShouldNotify(AppDesignStyleScope oldWidget) {
    return style != oldWidget.style ||
        nativeLiquidGlassSupported != oldWidget.nativeLiquidGlassSupported ||
        macTitlebarInset != oldWidget.macTitlebarInset ||
        reduceTransparency != oldWidget.reduceTransparency;
  }

  @override
  bool updateShouldNotifyDependent(
    AppDesignStyleScope oldWidget,
    Set<AppDesignStyleAspect> dependencies,
  ) {
    if (dependencies.contains(AppDesignStyleAspect.style) &&
        style != oldWidget.style) {
      return true;
    }
    if (dependencies.contains(AppDesignStyleAspect.nativeLiquidGlass) &&
        nativeLiquidGlassSupported != oldWidget.nativeLiquidGlassSupported) {
      return true;
    }
    if (dependencies.contains(AppDesignStyleAspect.macTitlebarInset) &&
        macTitlebarInset != oldWidget.macTitlebarInset) {
      return true;
    }
    if (dependencies.contains(AppDesignStyleAspect.reduceTransparency) &&
        reduceTransparency != oldWidget.reduceTransparency) {
      return true;
    }
    return false;
  }
}

extension AppDesignStyleContext on BuildContext {
  AppDesignStyle get designStyle => AppDesignStyleScope.styleOf(this);

  bool get isAppleStyle => designStyle == AppDesignStyle.apple;

  /// 是否处于桌面形态的 Apple 风格（macOS 真机，或在大屏桌面平台手动启用 Apple 风格）。
  bool get isMacDesktopAppleStyle {
    if (!isAppleStyle) return false;
    final platform = Theme.of(this).platform;
    return platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux;
  }

  bool get supportsNativeLiquidGlass =>
      AppDesignStyleScope.nativeLiquidGlassOf(this);

  /// macOS 融合标题栏顶部安全区高度（供侧边栏和顶栏避让红绿灯）。
  double get macTitlebarInset => AppDesignStyleScope.macTitlebarInsetOf(this);

  /// 系统是否开启「降低透明度（Reduce Transparency）」无障碍设置。
  bool get reduceTransparency => AppDesignStyleScope.reduceTransparencyOf(this);
}
