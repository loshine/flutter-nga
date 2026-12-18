import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/motion.dart';

enum AppToastType { success, error, warning, info }

abstract final class AppToast {
  static const Duration defaultDuration = Duration(seconds: 3);
  static const Duration _resumeDuration = Duration(seconds: 2);
  static const int _maxVisible = 5;

  static final List<_AppToastOverlayState> _hosts = [];
  static int _nextId = 0;

  /// 供 `MaterialApp.builder` 直接复用的快捷挂载器。
  static Widget builder(BuildContext context, Widget? child) {
    return AppToastOverlay(child: child ?? const SizedBox.shrink());
  }

  static void success(Object? message) {
    _show(message, AppToastType.success);
  }

  /// Accepts either a display string or an arbitrary error object.
  ///
  /// Error objects are normalized via [errorMessage] so Dio/server text
  /// is preferred over noisy [Object.toString] dumps.
  static void error(Object? message) {
    _show(errorMessage(message), AppToastType.error);
  }

  static void warning(Object? message) {
    _show(message, AppToastType.warning);
  }

  static void info(Object? message) {
    _show(message, AppToastType.info);
  }

  static void _show(Object? message, AppToastType type) {
    final host = _hosts.isEmpty ? null : _hosts.last;
    if (host == null || !host.mounted) return;
    host._enqueue(
      _ToastEntry(
        id: ++_nextId,
        message: message?.toString() ?? '',
        type: type,
      ),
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

/// 全局轻提示宿主，应位于 `MaterialApp.builder` 内以继承 `material_ui` 主题与安全区。
class AppToastOverlay extends StatefulWidget {
  const AppToastOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<AppToastOverlay> createState() => _AppToastOverlayState();
}

class _AppToastOverlayState extends State<AppToastOverlay> {
  final List<_ToastEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    AppToast._hosts.add(this);
  }

  @override
  void dispose() {
    for (final entry in _entries) {
      entry.cancelTimer();
    }
    _entries.clear();
    AppToast._hosts.remove(this);
    super.dispose();
  }

  void _enqueue(_ToastEntry entry) {
    void apply() {
      if (!mounted) return;
      setState(() {
        while (_entries.length >= AppToast._maxVisible) {
          _entries.removeAt(0).cancelTimer();
        }
        _entries.add(entry);
        _startTimer(entry, AppToast.defaultDuration);
      });
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  void _startTimer(_ToastEntry entry, Duration duration) {
    entry.cancelTimer();
    entry.timer = Timer(duration, () => _beginDismiss(entry));
  }

  void _pauseTimer(_ToastEntry entry) {
    if (entry.dismissing) return;
    entry.cancelTimer();
  }

  void _resumeTimer(_ToastEntry entry) {
    if (entry.dismissing || !_entries.contains(entry)) return;
    _startTimer(entry, AppToast._resumeDuration);
  }

  void _beginDismiss(_ToastEntry entry) {
    if (!mounted || entry.dismissing || !_entries.contains(entry)) return;
    final baseExitDuration = context.isAppleStyle
        ? Motion.durationShort3
        : Motion.expressiveFastEffectsDuration;
    if (Motion.resolveDuration(context, baseExitDuration) == Duration.zero) {
      _removeEntry(entry);
      return;
    }
    entry.cancelTimer();
    setState(() {
      entry.dismissing = true;
    });
  }

  void _removeEntry(_ToastEntry entry) {
    entry.cancelTimer();
    if (!mounted || !_entries.contains(entry)) return;
    setState(() {
      _entries.remove(entry);
    });
  }

  @override
  Widget build(BuildContext context) {
    final alignment = AppToast.alignmentForPlatform(defaultTargetPlatform);
    final isTopRight = alignment == Alignment.topRight;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_entries.isNotEmpty)
          Align(
            alignment: alignment,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, isTopRight ? 16 : 12, 16, 0),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: SingleChildScrollView(
                    reverse: true,
                    primary: false,
                    hitTestBehavior: HitTestBehavior.deferToChild,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: isTopRight
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.center,
                      children: [
                        for (final entry in _entries)
                          Padding(
                            key: ValueKey<int>(entry.id),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ToastCard(
                              entry: entry,
                              isTopRight: isTopRight,
                              onDismissRequest: () => _beginDismiss(entry),
                              onRemoved: () => _removeEntry(entry),
                              onHoverChanged: (hovering) {
                                if (hovering) {
                                  _pauseTimer(entry);
                                } else {
                                  _resumeTimer(entry);
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ToastEntry {
  _ToastEntry({required this.id, required this.message, required this.type});

  final int id;
  final String message;
  final AppToastType type;
  bool dismissing = false;
  Timer? timer;

  void cancelTimer() {
    timer?.cancel();
    timer = null;
  }
}

class _ToastPalette {
  const _ToastPalette({
    required this.background,
    required this.border,
    required this.iconColor,
    required this.foreground,
    required this.icon,
  });

  final Color background;
  final Color border;
  final Color iconColor;
  final Color foreground;
  final IconData icon;

  static _ToastPalette resolve(
    ThemeData theme, {
    required bool isApple,
    required AppToastType type,
    bool isHighContrast = false,
  }) {
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return switch (type) {
      AppToastType.success =>
        !isApple && isHighContrast
            ? _ToastPalette(
                background: colorScheme.surfaceContainerHighest,
                border: colorScheme.outline,
                iconColor: isDark
                    ? const Color(0xFF81E69F)
                    : const Color(0xFF0B5D1E),
                foreground: colorScheme.onSurface,
                icon: Icons.check_circle_outline,
              )
            : _ToastPalette(
                background: isDark
                    ? const Color(0xFF142B18)
                    : const Color(0xFFEDF7ED),
                border: isDark
                    ? const Color(0xFF2B6334)
                    : const Color(0xFFB7DFB9),
                iconColor: isDark
                    ? const Color(0xFF6DD58C)
                    : const Color(0xFF1E7E34),
                foreground: isDark
                    ? const Color(0xFFD7F5DF)
                    : const Color(0xFF134E21),
                icon: isApple
                    ? CupertinoIcons.check_mark_circled_solid
                    : Icons.check_circle_outline,
              ),
      AppToastType.error => _ToastPalette(
        background: colorScheme.errorContainer,
        border: !isApple && isHighContrast
            ? colorScheme.onErrorContainer
            : colorScheme.error.withValues(alpha: isDark ? 0.55 : 0.35),
        iconColor: !isApple
            ? colorScheme.onErrorContainer
            : (isDark ? colorScheme.onErrorContainer : colorScheme.error),
        foreground: colorScheme.onErrorContainer,
        icon: isApple
            ? CupertinoIcons.exclamationmark_circle_fill
            : Icons.error_outline,
      ),
      AppToastType.warning =>
        !isApple && isHighContrast
            ? _ToastPalette(
                background: colorScheme.surfaceContainerHighest,
                border: colorScheme.outline,
                iconColor: isDark
                    ? const Color(0xFFFFCA6B)
                    : const Color(0xFF7A4400),
                foreground: colorScheme.onSurface,
                icon: Icons.warning_amber_rounded,
              )
            : _ToastPalette(
                background: isDark
                    ? const Color(0xFF2E220D)
                    : const Color(0xFFFFF8E5),
                border: isDark
                    ? const Color(0xFF6B4F19)
                    : const Color(0xFFF2D08B),
                iconColor: isDark
                    ? const Color(0xFFFFB74D)
                    : const Color(0xFFB26A00),
                foreground: isDark
                    ? const Color(0xFFFFECB3)
                    : const Color(0xFF5C3800),
                icon: isApple
                    ? CupertinoIcons.exclamationmark_triangle_fill
                    : Icons.warning_amber_rounded,
              ),
      AppToastType.info => _ToastPalette(
        background: colorScheme.primaryContainer,
        border: !isApple && isHighContrast
            ? colorScheme.onPrimaryContainer
            : colorScheme.primary.withValues(alpha: isDark ? 0.5 : 0.3),
        iconColor: !isApple
            ? colorScheme.onPrimaryContainer
            : (isDark ? colorScheme.onPrimaryContainer : colorScheme.primary),
        foreground: colorScheme.onPrimaryContainer,
        icon: isApple ? CupertinoIcons.info_circle_fill : Icons.info_outline,
      ),
    };
  }
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({
    required this.entry,
    required this.isTopRight,
    required this.onDismissRequest,
    required this.onRemoved,
    required this.onHoverChanged,
  });

  final _ToastEntry entry;
  final bool isTopRight;
  final VoidCallback onDismissRequest;
  final VoidCallback onRemoved;
  final ValueChanged<bool> onHoverChanged;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  static final Animatable<Offset> _topRightSlide = Tween<Offset>(
    begin: const Offset(0.12, 0),
    end: Offset.zero,
  );
  static final Animatable<Offset> _topCenterSlide = Tween<Offset>(
    begin: const Offset(0, -0.25),
    end: Offset.zero,
  );

  late final AnimationController _controller;
  late final CurvedAnimation _fadeAnimation;
  late Animation<Offset> _slideAnimation;
  bool _exitStarted = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Motion.emphasizedDecelerate,
      reverseCurve: Motion.emphasizedAccelerate,
    );
    _slideAnimation = _createSlideAnimation(widget.isTopRight);
  }

  Animation<Offset> _createSlideAnimation(bool isTopRight) {
    return (isTopRight ? _topRightSlide : _topCenterSlide).animate(
      _fadeAnimation,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isApple = context.isAppleStyle;
    _fadeAnimation.curve = isApple
        ? Motion.emphasizedDecelerate
        : Motion.expressiveDefaultEffectsCurve;
    _fadeAnimation.reverseCurve = isApple
        ? Motion.emphasizedAccelerate
        : Motion.expressiveFastEffectsCurve;
    final enterDuration = Motion.resolveDuration(
      context,
      isApple ? Motion.durationShort4 : Motion.expressiveDefaultEffectsDuration,
    );
    _controller.duration = enterDuration;
    _controller.reverseDuration = Motion.resolveDuration(
      context,
      isApple ? Motion.durationShort3 : Motion.expressiveFastEffectsDuration,
    );
    if (!_exitStarted && _controller.status == AnimationStatus.dismissed) {
      if (enterDuration == Duration.zero) {
        _controller.value = 1.0;
      } else {
        _controller.forward();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _ToastCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isTopRight != oldWidget.isTopRight) {
      _slideAnimation = _createSlideAnimation(widget.isTopRight);
    }
    if (widget.entry.dismissing && !_exitStarted) {
      _startExit();
    }
  }

  void _startExit() {
    _exitStarted = true;
    _controller.reverse().whenComplete(() {
      if (mounted) widget.onRemoved();
    });
  }

  @override
  void dispose() {
    _fadeAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Dismissible(
          key: ValueKey<String>('toast-dismiss-${widget.entry.id}'),
          direction: widget.isTopRight
              ? DismissDirection.startToEnd
              : DismissDirection.up,
          onDismissed: (_) => widget.onRemoved(),
          child: MouseRegion(
            onEnter: (_) => widget.onHoverChanged(true),
            onExit: (_) => widget.onHoverChanged(false),
            child: Semantics(
              liveRegion: true,
              child: _ToastCardSurface(
                entry: widget.entry,
                onDismissRequest: widget.onDismissRequest,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastCardSurface extends StatelessWidget {
  const _ToastCardSurface({
    required this.entry,
    required this.onDismissRequest,
  });

  final _ToastEntry entry;
  final VoidCallback onDismissRequest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isApple = context.isAppleStyle;
    final isDark = theme.brightness == Brightness.dark;
    final isHighContrast = MediaQuery.highContrastOf(context);
    final palette = _ToastPalette.resolve(
      theme,
      isApple: isApple,
      type: entry.type,
      isHighContrast: isHighContrast,
    );
    final radius = BorderRadius.circular(isApple ? 14 : 12);

    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: radius,
          border: Border.all(
            color: palette.border,
            width: !isApple && isHighContrast ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.10),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: isApple
              ? const EdgeInsets.fromLTRB(14, 11, 8, 11)
              : const EdgeInsets.fromLTRB(14, 2, 4, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Padding(
                padding: isApple
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(vertical: 10),
                child: Icon(palette.icon, size: 20, color: palette.iconColor),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Padding(
                  padding: isApple
                      ? EdgeInsets.zero
                      : const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    entry.message,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.foreground,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Semantics(
                container: true,
                button: true,
                label: '关闭提示',
                onTap: onDismissRequest,
                excludeSemantics: true,
                child: isApple
                    ? InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: onDismissRequest,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 16,
                            color: palette.foreground.withValues(alpha: 0.72),
                          ),
                        ),
                      )
                    : InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onDismissRequest,
                        child: SizedBox.square(
                          dimension: 44,
                          child: Center(
                            child: Icon(
                              Icons.close,
                              size: 18,
                              color: isHighContrast
                                  ? palette.foreground
                                  : palette.foreground.withValues(alpha: 0.78),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
