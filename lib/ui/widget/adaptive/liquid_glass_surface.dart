import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/apple_native_service.dart';

/// Liquid Glass 表面形态，对应 Apple HIG 不同层级的悬浮材质。
enum LiquidGlassVariant {
  /// 常规悬浮控件（工具栏按钮组、底部浮动 TabBar、弹窗卡片）。
  regular,

  /// 透明感更强的浮层（覆盖在图片或富媒体上方）。
  clear,

  /// 侧边栏材质（iPadOS / macOS Sidebar）。
  sidebar,

  /// 顶栏 / 底栏通栏材质。
  bar,
}

/// 跨平台分级 Liquid Glass 材质容器：
/// 1. 高对比度或系统「降低透明度」无障碍模式 → 清晰不透明表面；
/// 2. 非 Apple 平台（Android / Windows / Linux）手动切 Apple 风格 →
///    降级为经典 Apple 层级质感（清晰不透明表面 + 0.5pt 细描边 + 柔和投影，
///    避免跨平台 `BackdropFilter` 模糊脏边与额外 GPU 读回开销）；
/// 3. iOS 26+ / macOS 26+ 原生宿主且允许原生视图 → 底层嵌入 `UIGlassEffect` / `NSGlassEffectView`；
/// 4. iOS 15–18 / macOS 12–15 及 Apple 通栏材质 →
///    通过 `BackdropFilter` + `BlurStyle.outer` 外阴影 + 0.5pt 描边模拟磨砂玻璃。
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.variant = LiquidGlassVariant.regular,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.tintColor,
    this.useNativeView = true,
    this.showShadow = true,
  });

  final Widget child;
  final LiquidGlassVariant variant;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;

  /// 是否在支持原生 Liquid Glass 的设备上启用 PlatformView 底层渲染。
  /// 频繁滚动的列表项内建议设为 false，仅在导航栏、TabBar、Sidebar 等壳层开启。
  final bool useNativeView;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final reduceTransparency = context.reduceTransparency;
    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;

    // 高对比度或降低透明度无障碍模式下退回清晰不透明表面，确保可读性。
    // bar / sidebar 变体由外层容器绘制单侧分割线，避免四边描边叠加出双底边。
    if (highContrast || reduceTransparency) {
      final isFullBleed =
          variant == LiquidGlassVariant.bar ||
          variant == LiquidGlassVariant.sidebar;
      final fillColor = highContrast
          ? theme.colorScheme.surfaceContainerHigh
          : switch (variant) {
              LiquidGlassVariant.sidebar =>
                isDark ? const Color(0xFF232326) : const Color(0xFFF4F4F6),
              LiquidGlassVariant.bar =>
                isDark ? const Color(0xFF1D1D20) : const Color(0xFFFAFAFC),
              LiquidGlassVariant.regular || LiquidGlassVariant.clear =>
                theme.colorScheme.surfaceContainerHigh,
            };
      final borderColor = highContrast
          ? theme.colorScheme.outline
          : theme.colorScheme.outlineVariant;
      final borderWidth = highContrast ? 1.0 : 0.5;
      final clipped = borderRadius != BorderRadius.zero
          ? ClipRRect(borderRadius: borderRadius, child: content)
          : content;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: fillColor,
          borderRadius: borderRadius,
          border: isFullBleed
              ? null
              : Border.all(color: borderColor, width: borderWidth),
          boxShadow: showShadow && !highContrast && !isFullBleed
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.10),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: clipped,
      );
    }

    // 非 Apple 平台（Android / Windows / Linux）缺少原生液态玻璃光学折射，
    // 直接降级为经典 Apple 层级质感（无 BackdropFilter 脏影与模糊开销）。
    if (!AppleNativeService.isRealApplePlatform) {
      return _ClassicAppleSurfaceContainer(
        borderRadius: borderRadius,
        variant: variant,
        isDark: isDark,
        tintColor: tintColor,
        showShadow: showShadow,
        child: content,
      );
    }

    // 仅在真正悬浮于滚动内容或底层视图之上的容器（regular / clear）启用原生
    // PlatformView，避免把 AppKitView/UiKitView 铺满在纯色背景的通栏顶栏/侧边栏上
    // 产生发灰割裂感。
    final supportsNativeVariant =
        variant == LiquidGlassVariant.regular ||
        variant == LiquidGlassVariant.clear;
    final useNative =
        useNativeView &&
        supportsNativeVariant &&
        context.supportsNativeLiquidGlass;

    if (useNative) {
      return _NativeLiquidGlassContainer(
        borderRadius: borderRadius,
        variant: variant,
        isDark: isDark,
        tintColor: tintColor,
        child: content,
      );
    }

    return _FlutterLiquidGlassContainer(
      borderRadius: borderRadius,
      variant: variant,
      isDark: isDark,
      tintColor: tintColor,
      showShadow: showShadow,
      child: content,
    );
  }
}

/// 非 Apple 平台（Android / Windows / Linux）使用 Apple 风格时的经典质感降级容器：
/// 跳过 `BackdropFilter`，以 Apple 系统纯净表面色阶 + 0.5pt 细描边 + 柔和投影呈现层级。
class _ClassicAppleSurfaceContainer extends StatelessWidget {
  const _ClassicAppleSurfaceContainer({
    required this.borderRadius,
    required this.variant,
    required this.isDark,
    required this.tintColor,
    required this.showShadow,
    required this.child,
  });

  final BorderRadius borderRadius;
  final LiquidGlassVariant variant;
  final bool isDark;
  final Color? tintColor;
  final bool showShadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isFullBleed =
        variant == LiquidGlassVariant.bar ||
        variant == LiquidGlassVariant.sidebar;
    final isClear = variant == LiquidGlassVariant.clear;

    final baseColor = switch (variant) {
      LiquidGlassVariant.sidebar =>
        tintColor ??
            (isDark ? const Color(0xFF232326) : const Color(0xFFF4F4F6)),
      LiquidGlassVariant.bar =>
        tintColor ??
            (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFAFAFC)),
      LiquidGlassVariant.clear =>
        (tintColor ??
                (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF)))
            .withValues(alpha: isDark ? 0.84 : 0.90),
      LiquidGlassVariant.regular =>
        tintColor ??
            (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF)),
    };

    final borderColor = isDark
        ? Colors.white.withValues(alpha: isClear ? 0.14 : 0.12)
        : Colors.black.withValues(alpha: 0.08);

    final shadows = showShadow && !isFullBleed
        ? (isClear
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
                    blurRadius: 12,
                    blurStyle: BlurStyle.outer,
                  ),
                ]
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.40 : 0.09),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                  if (!isDark)
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                ])
        : null;

    final clipped = borderRadius != BorderRadius.zero
        ? ClipRRect(borderRadius: borderRadius, child: child)
        : child;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: borderRadius,
        border: isFullBleed ? null : Border.all(color: borderColor, width: 0.5),
        boxShadow: shadows,
      ),
      child: clipped,
    );
  }
}

class _NativeLiquidGlassContainer extends StatelessWidget {
  const _NativeLiquidGlassContainer({
    required this.borderRadius,
    required this.variant,
    required this.isDark,
    required this.tintColor,
    required this.child,
  });

  final BorderRadius borderRadius;
  final LiquidGlassVariant variant;
  final bool isDark;
  final Color? tintColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius.topLeft.x;
    final tintArgb = tintColor?.toARGB32();
    final creationParams = <String, Object?>{
      'cornerRadius': radius,
      'variant': variant.name,
      'isDark': isDark,
      'tintColor': ?tintArgb,
    };
    // 原生 PlatformView 仅在创建时读取 creationParams，明暗模式、材质或着色变化时
    // 通过 ValueKey 强制重建以同步原生外观。
    final viewKey = ValueKey((isDark, variant, tintArgb, radius));

    final platformView = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => UiKitView(
        key: viewKey,
        viewType: AppleNativeService.liquidGlassViewType,
        creationParams: creationParams,
        creationParamsCodec: const StandardMessageCodec(),
      ),
      TargetPlatform.macOS => AppKitView(
        key: viewKey,
        viewType: AppleNativeService.liquidGlassViewType,
        creationParams: creationParams,
        creationParamsCodec: const StandardMessageCodec(),
      ),
      _ => const SizedBox.shrink(),
    };

    return ClipRRect(
      borderRadius: borderRadius,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(child: IgnorePointer(child: platformView)),
          child,
        ],
      ),
    );
  }
}

class _FlutterLiquidGlassContainer extends StatelessWidget {
  const _FlutterLiquidGlassContainer({
    required this.borderRadius,
    required this.variant,
    required this.isDark,
    required this.tintColor,
    required this.showShadow,
    required this.child,
  });

  final BorderRadius borderRadius;
  final LiquidGlassVariant variant;
  final bool isDark;
  final Color? tintColor;
  final bool showShadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final (sigma, baseAlpha, defaultFill) = switch (variant) {
      LiquidGlassVariant.regular => (
        16.0,
        isDark ? 0.78 : 0.86,
        isDark ? const Color(0xFF242427) : const Color(0xFFFFFFFF),
      ),
      LiquidGlassVariant.clear => (
        12.0,
        isDark ? 0.52 : 0.64,
        isDark ? const Color(0xFF242427) : const Color(0xFFFFFFFF),
      ),
      // sidebar 本身接近不透明（0.94），跳过 BackdropFilter 避免整栏高斯模糊开销。
      LiquidGlassVariant.sidebar => (
        null,
        0.94,
        isDark ? const Color(0xFF232326) : const Color(0xFFF4F4F6),
      ),
      LiquidGlassVariant.bar => (
        12.0,
        isDark ? 0.86 : 0.88,
        isDark ? const Color(0xFF1D1D20) : const Color(0xFFFAFAFC),
      ),
    };

    final baseFill = tintColor ?? defaultFill;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.08);

    final isFullBleed =
        variant == LiquidGlassVariant.sidebar ||
        variant == LiquidGlassVariant.bar;

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: baseFill.withValues(alpha: baseAlpha),
        border: isFullBleed ? null : Border.all(color: borderColor, width: 0.5),
      ),
      child: child,
    );

    final blurred = sigma != null
        ? BackdropFilter.grouped(
            filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: surface,
          )
        : surface;

    final Widget glass;
    if (borderRadius != BorderRadius.zero) {
      glass = ClipRRect(borderRadius: borderRadius, child: blurred);
    } else if (sigma != null) {
      // 零圆角通栏使用 ClipRect（hardEdge）约束 BackdropFilter 范围，避免抗锯齿圆角裁剪层。
      glass = ClipRect(child: blurred);
    } else {
      glass = blurred;
    }

    if (!showShadow || sigma == null || isFullBleed) {
      return glass;
    }

    // 必须使用 BlurStyle.outer：普通 BoxShadow 会在 BackdropFilter 下方绘制实心暗底，
    // 导致高斯模糊把阴影本身糊进半透明玻璃内部、让浅色胶囊/弹窗发灰发脏。
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
            blurRadius: 14,
            offset: const Offset(0, 4),
            blurStyle: BlurStyle.outer,
          ),
        ],
      ),
      child: glass,
    );
  }
}
