import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// M3 Expressive Motion 常量与弹簧物理工具
class Motion {
  // ============ M3 Expressive Spring 物理常量 ============
  // 空间弹簧（位置、尺寸、缩放、圆角形变）：允许弹性过冲。
  static const SpringDescription expressiveFastSpatial =
      Springs.expressiveFastSpatial;
  static const SpringDescription expressiveDefaultSpatial =
      Springs.expressiveDefaultSpatial;
  static const SpringDescription expressiveSlowSpatial =
      Springs.expressiveSlowSpatial;

  // 效果弹簧（颜色、透明度）：damping ratio = 1.0，禁止过冲。
  static const SpringDescription expressiveFastEffects =
      Springs.expressiveFastEffects;
  static const SpringDescription expressiveDefaultEffects =
      Springs.expressiveDefaultEffects;
  static const SpringDescription expressiveSlowEffects =
      Springs.expressiveSlowEffects;

  // Standard 方案弹簧（偏工具型克制场景）
  static const SpringDescription standardFastSpatial =
      Springs.standardFastSpatial;
  static const SpringDescription standardDefaultSpatial =
      Springs.standardDefaultSpatial;
  static const SpringDescription standardSlowSpatial =
      Springs.standardSlowSpatial;
  static const SpringDescription standardFastEffects =
      Springs.standardFastEffects;
  static const SpringDescription standardDefaultEffects =
      Springs.standardDefaultEffects;
  static const SpringDescription standardSlowEffects =
      Springs.standardSlowEffects;

  // 官方 Spring → cubic-bezier 近似曲线（适用于无法直接挂 SpringSimulation 的隐式动画；
  // Effects 曲线 y1 <= 1.0 确保无过冲）。
  static const Curve expressiveFastEffectsCurve = Cubic(0.31, 0.94, 0.34, 1.00);
  static const Duration expressiveFastEffectsDuration = Duration(
    milliseconds: 150,
  );
  static const Curve expressiveDefaultEffectsCurve = Cubic(
    0.34,
    0.80,
    0.34,
    1.00,
  );
  static const Duration expressiveDefaultEffectsDuration = Duration(
    milliseconds: 200,
  );

  // ============ Duration 常量（旧版过渡 / 回退体系）============

  /// 短动画: 50ms (微交互)
  static const Duration durationShort1 = Duration(milliseconds: 50);

  /// 短动画: 100ms (微交互)
  static const Duration durationShort2 = Duration(milliseconds: 100);

  /// 短动画: 150ms (微交互)
  static const Duration durationShort3 = Duration(milliseconds: 150);

  /// 短动画: 200ms (微交互)
  static const Duration durationShort4 = Duration(milliseconds: 200);

  /// 中等动画: 250ms (页面内过渡)
  static const Duration durationMedium1 = Duration(milliseconds: 250);

  /// 中等动画: 300ms (页面内过渡)
  static const Duration durationMedium2 = Duration(milliseconds: 300);

  /// 中等动画: 350ms (页面内过渡)
  static const Duration durationMedium3 = Duration(milliseconds: 350);

  /// 中等动画: 400ms (页面内过渡)
  static const Duration durationMedium4 = Duration(milliseconds: 400);

  /// 长动画: 450ms (页面间过渡)
  static const Duration durationLong1 = Duration(milliseconds: 450);

  /// 长动画: 500ms (页面间过渡)
  static const Duration durationLong2 = Duration(milliseconds: 500);

  /// 长动画: 550ms (页面间过渡)
  static const Duration durationLong3 = Duration(milliseconds: 550);

  /// 长动画: 600ms (页面间过渡)
  static const Duration durationLong4 = Duration(milliseconds: 600);

  /// 超长动画: 700ms+ (复杂动画)
  static const Duration durationExtraLong1 = Duration(milliseconds: 700);
  static const Duration durationExtraLong2 = Duration(milliseconds: 800);
  static const Duration durationExtraLong3 = Duration(milliseconds: 900);
  static const Duration durationExtraLong4 = Duration(milliseconds: 1000);

  // ============ Easing 曲线 ============

  /// 标准 Emphasized 曲线 (最常用，对应 M3 规范 `Curves.easeInOutCubicEmphasized`)
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;

  /// Emphasized 加速 (退出动画)
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);

  /// Emphasized 减速 (进入动画)
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

  /// Standard 曲线 (次要动画)
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Standard 加速
  static const Curve standardAccelerate = Cubic(0.3, 0.0, 1.0, 1.0);

  /// Standard 减速
  static const Curve standardDecelerate = Cubic(0.0, 0.0, 0.0, 1.0);

  /// 线性 (进度条等)
  static const Curve linear = Curves.linear;

  // ============ 常用动画预设 ============

  /// 淡入动画
  static const fadeIn = (
    duration: durationMedium2,
    curve: emphasizedDecelerate,
  );

  /// 淡出动画
  static const fadeOut = (
    duration: durationShort4,
    curve: emphasizedAccelerate,
  );

  /// 展开动画
  static const expand = (duration: durationMedium2, curve: emphasized);

  /// 收起动画
  static const collapse = (duration: durationShort4, curve: emphasized);

  /// 页面进入
  static const pageEnter = (
    duration: durationMedium4,
    curve: emphasizedDecelerate,
  );

  /// 页面退出
  static const pageExit = (
    duration: durationShort4,
    curve: emphasizedAccelerate,
  );

  /// 构造一个用于 [AnimationController.animateWith] 的标准弹簧模拟。
  ///
  /// 弹簧默认停在 [tolerance] 范围内；[snapToEnd] 为 true 时准确停在 [end]。
  static SpringSimulation createSpringSimulation(
    SpringDescription spring, {
    required double start,
    required double end,
    double velocity = 0.0,
    Tolerance tolerance = Tolerance.defaultTolerance,
    bool snapToEnd = false,
  }) {
    return SpringSimulation(
      spring,
      start,
      end,
      velocity,
      tolerance: tolerance,
      snapToEnd: snapToEnd,
    );
  }

  /// 检测系统是否开启「减弱动态效果（Reduced Motion）」。
  /// 同时兼容 Android (`disableAnimations`) 与 iOS (`accessibilityFeatures.reduceMotion`)。
  static bool isReducedMotion(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return true;
    final view = View.maybeOf(context);
    return view?.platformDispatcher.accessibilityFeatures.reduceMotion ?? false;
  }

  /// 尊重系统「减弱动态效果（Reduced Motion）」设置：开启时返回 [Duration.zero]。
  static Duration resolveDuration(BuildContext context, Duration duration) {
    return isReducedMotion(context) ? Duration.zero : duration;
  }
}
