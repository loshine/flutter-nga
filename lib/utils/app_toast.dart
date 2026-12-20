import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/motion.dart';

abstract final class AppToast {
  static const Duration defaultDuration = Duration(seconds: 3);
  static const Duration defaultAnimationDuration = Duration(milliseconds: 280);

  @visibleForTesting
  static const Key springTransitionKey = ValueKey<String>(
    'app_toast_spring_transition',
  );

  static void success(Object? message) {
    _show(message, ToastificationType.success);
  }

  /// Accepts either a display string or an arbitrary error object.
  ///
  /// Error objects are normalized via [errorMessage] so Dio/server text
  /// is preferred over noisy [Object.toString] dumps.
  static void error(Object? message) {
    _show(errorMessage(message), ToastificationType.error);
  }

  static void warning(Object? message) {
    _show(message, ToastificationType.warning);
  }

  static void info(Object? message) {
    _show(message, ToastificationType.info);
  }

  static void _show(Object? message, ToastificationType type) {
    toastification.show(
      title: Text(message?.toString() ?? ''),
      type: type,
      style: ToastificationStyle.flatColored,
      alignment: alignmentForPlatform(defaultTargetPlatform),
      autoCloseDuration: defaultDuration,
      animationDuration: defaultAnimationDuration,
      animationBuilder: toastAnimationBuilder,
    );
  }

  /// 按当前设计风格选择进场/退场动效：
  /// - M3E（Material）风格使用 Material 3 Expressive 物理弹簧（[Motion.expressiveFastSpatial]
  ///   驱动进场位移与微缩放，[Motion.expressiveFastEffects] 驱动透明度与退场）；
  /// - Apple 风格保持无过冲的平滑过渡（[DefaultToastificationTransition]）。
  static Widget toastAnimationBuilder(
    BuildContext context,
    Animation<double> animation,
    Alignment alignment,
    Widget child,
  ) {
    if (context.isAppleStyle) {
      if (Motion.isReducedMotion(context)) {
        return child;
      }
      return DefaultToastificationTransition(
        animation: animation,
        alignment: alignment,
        child: child,
      );
    }
    return _ToastSpringTransition(
      key: springTransitionKey,
      animation: animation,
      alignment: alignment,
      child: child,
    );
  }

  @visibleForTesting
  static AlignmentGeometry alignmentForPlatform(TargetPlatform platform) {
    return switch (platform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => Alignment.topRight,
      _ => Alignment.topCenter,
    };
  }
}

class _ToastSpringTransition extends StatefulWidget {
  const _ToastSpringTransition({
    super.key,
    required this.animation,
    required this.alignment,
    required this.child,
  });

  final Animation<double> animation;
  final Alignment alignment;
  final Widget child;

  @override
  State<_ToastSpringTransition> createState() => _ToastSpringTransitionState();
}

class _ToastSpringTransitionState extends State<_ToastSpringTransition>
    with TickerProviderStateMixin {
  static const _springTolerance = Tolerance(distance: 0.002, velocity: 0.02);

  late final AnimationController _spatialController;
  late final AnimationController _opacityController;
  bool _initialized = false;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    final isExitMount =
        widget.animation.status == AnimationStatus.reverse ||
        widget.animation.status == AnimationStatus.dismissed;
    final initialValue =
        isExitMount || widget.animation.status == AnimationStatus.completed
        ? 1.0
        : 0.0;
    _spatialController = AnimationController.unbounded(
      vsync: this,
      value: initialValue,
    );
    _opacityController = AnimationController.unbounded(
      vsync: this,
      value: initialValue,
    );
    widget.animation.addStatusListener(_onParentStatusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final status = widget.animation.status;
    if (status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed) {
      _startExit();
    } else if (status == AnimationStatus.forward) {
      _startEnter();
    }
  }

  @override
  void didUpdateWidget(covariant _ToastSpringTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onParentStatusChanged);
      widget.animation.addStatusListener(_onParentStatusChanged);
      if (widget.animation.status == AnimationStatus.reverse) {
        _startExit();
      }
    }
  }

  void _onParentStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse) {
      _startExit();
    }
  }

  void _startEnter() {
    if (Motion.isReducedMotion(context)) {
      _spatialController.value = 1.0;
      _opacityController.value = 1.0;
      return;
    }
    _spatialController.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastSpatial,
        start: _spatialController.value,
        end: 1.0,
        velocity: _spatialController.velocity,
        tolerance: _springTolerance,
      ),
    );
    _opacityController.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastEffects,
        start: _opacityController.value,
        end: 1.0,
        velocity: _opacityController.velocity,
        tolerance: _springTolerance,
      ),
    );
  }

  void _startExit() {
    if (_exiting) return;
    _exiting = true;
    if (Motion.isReducedMotion(context)) {
      _spatialController.value = 0.0;
      _opacityController.value = 0.0;
      return;
    }
    _spatialController.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastEffects,
        start: _spatialController.value,
        end: 0.0,
        velocity: _spatialController.velocity,
        tolerance: _springTolerance,
      ),
    );
    _opacityController.animateWith(
      Motion.createSpringSimulation(
        Motion.expressiveFastEffects,
        start: _opacityController.value,
        end: 0.0,
        velocity: _opacityController.velocity,
        tolerance: _springTolerance,
      ),
    );
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onParentStatusChanged);
    _spatialController.dispose();
    _opacityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCenter = widget.alignment.x == 0;
    final slideBegin = isCenter
        ? (widget.alignment.y >= 0
              ? const Offset(0, 0.45)
              : const Offset(0, -0.45))
        : (widget.alignment.x >= 0
              ? const Offset(0.25, 0)
              : const Offset(-0.25, 0));

    return AnimatedBuilder(
      animation: Listenable.merge([_spatialController, _opacityController]),
      child: widget.child,
      builder: (context, child) {
        final spatial = _spatialController.value;
        final opacity = _opacityController.value.clamp(0.0, 1.0);
        final offset = Offset(
          lerpDouble(slideBegin.dx, 0.0, spatial)!,
          lerpDouble(slideBegin.dy, 0.0, spatial)!,
        );
        final scale = lerpDouble(0.94, 1.0, spatial)!;

        return Opacity(
          opacity: opacity,
          child: FractionalTranslation(
            translation: offset,
            child: Transform.scale(
              scale: scale,
              alignment: widget.alignment,
              child: child,
            ),
          ),
        );
      },
    );
  }
}
