import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/providers/media/inline_audio_player_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/utils/motion.dart';

/// 音频卡片所在的楼层；`page` 为空表示页码未知（如热评），需按 `lou` 推算。
typedef InlineAudioFloor = ({int? page, int? pid, int? lou});

/// 为子树中的音频卡片标注所在楼层，供底部控制条跳回。
class InlineAudioFloorScope extends InheritedWidget {
  const InlineAudioFloorScope({
    super.key,
    required this.floor,
    required super.child,
  });

  final InlineAudioFloor floor;

  /// 仅在播放和定位时读取，不注册依赖。
  static InlineAudioFloor? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InlineAudioFloorScope>()?.floor;

  @override
  bool updateShouldNotify(InlineAudioFloorScope oldWidget) => false;
}

/// 登记到 [InlineAudioDockController] 的音频卡片，由卡片的 `State` 实现。
abstract interface class InlineAudioDockEntry {
  String get audioUrl;
  BuildContext get context;
}

/// 决定帖子页底部显示操作栏还是音频控制条。
///
/// 播放中的卡片移出屏幕时切到控制条，移回屏幕或播放结束时恢复；用户手动切回
/// 操作栏后，本次播放不再自动切换。
class InlineAudioDockController extends ChangeNotifier {
  InlineAudioDockController(InlineAudioPlayerState playback) {
    updatePlayback(playback.activeUrl, playback.status);
  }

  /// 卡片露出的面积比例低于 [_hiddenRatio] 视为移出，高于 [_shownRatio] 视为移回；
  /// 两者留有间隔，避免卡片停在屏幕边缘时来回切换。
  static const _hiddenRatio = 0.25;
  static const _shownRatio = 0.6;

  /// 本页从未显示过该音频时是否也自动展开。没有音频按钮可点的 macOS 需要开启。
  bool expandUnseen = false;

  final Set<InlineAudioDockEntry> _entries = {};
  _InlineAudioDockScopeState? _viewport;

  String? _url;
  InlineAudioPlaybackStatus _status = InlineAudioPlaybackStatus.idle;
  ({String url, InlineAudioFloor? floor})? _origin;
  bool _cardVisible = true;
  bool _collapsedByUser = false;
  bool _expanded = false;
  bool _evaluationScheduled = false;
  bool _disposed = false;
  ({bool expanded, bool hasHiddenAudio}) _notified = (
    expanded: false,
    hasHiddenAudio: false,
  );

  /// 是否显示音频控制条。
  bool get expanded => _expanded;

  /// 有音频可控制，但它的卡片不在屏幕内。
  bool get hasHiddenAudio => _isActive && !_cardVisible;

  /// 本页是否知道当前音频在哪一层。
  bool get canLocate => _url != null && _origin?.url == _url;

  // 出错时只有已展开的控制条需要保留（展示原因并可重试），否则交给卡片自己展示。
  bool get _isActive => switch (_status) {
    InlineAudioPlaybackStatus.loading ||
    InlineAudioPlaybackStatus.playing ||
    InlineAudioPlaybackStatus.paused => true,
    InlineAudioPlaybackStatus.error => _expanded,
    InlineAudioPlaybackStatus.idle ||
    InlineAudioPlaybackStatus.completed => false,
  };

  void updatePlayback(String? url, InlineAudioPlaybackStatus status) {
    final wasActive = _isActive;
    final urlChanged = url != _url;
    _url = url;
    _status = status;
    if (_isActive && (!wasActive || urlChanged)) {
      _collapsedByUser = false;
      // 播放由点击卡片触发，先按可见处理，再由下一次测量修正。
      _cardVisible = true;
    }
    _settle();
    scheduleEvaluation();
  }

  /// 切换到音频控制条。
  void expand() {
    if (!hasHiddenAudio) return;
    _collapsedByUser = false;
    _expanded = true;
    _notifyIfChanged();
  }

  /// 切换回操作栏。
  void collapse() {
    if (!_expanded) return;
    _collapsedByUser = true;
    _expanded = false;
    _notifyIfChanged();
  }

  void register(InlineAudioDockEntry entry) {
    _entries.add(entry);
    scheduleEvaluation();
  }

  void unregister(InlineAudioDockEntry entry) {
    _entries.remove(entry);
    scheduleEvaluation();
  }

  /// 用户操作了 [entry]：同一音频出现在多个楼层时，以最后操作的楼层为准。
  void markOrigin(InlineAudioDockEntry entry) {
    _origin = (
      url: entry.audioUrl,
      floor: InlineAudioFloorScope.of(entry.context),
    );
  }

  /// 回到音频所在位置：卡片仍在列表中时直接滚动过去，否则用 [jumpToFloor] 跳转。
  void locate({void Function(InlineAudioFloor floor)? jumpToFloor}) {
    if (!canLocate) return;
    final floor = _origin!.floor;
    for (final entry in _entries) {
      if (entry.audioUrl != _url ||
          InlineAudioFloorScope.of(entry.context) != floor) {
        continue;
      }
      final rect = _rectInViewport(entry);
      final viewport = _viewportRect;
      if (rect == null || viewport == null) continue;
      // 跳过相邻页中的卡片，否则会带着 TabBarView 一起滚动。
      if (rect.center.dx < viewport.left || rect.center.dx > viewport.right) {
        continue;
      }
      unawaited(
        Scrollable.ensureVisible(
          entry.context,
          duration: Motion.resolveDuration(
            entry.context,
            Motion.durationMedium2,
          ),
          curve: Motion.emphasized,
          alignment: 0.1,
        ),
      );
      return;
    }
    if (floor != null) jumpToFloor?.call(floor);
  }

  /// 在本帧布局完成后重新判断卡片是否可见，同一帧内多次调用只判断一次。
  void scheduleEvaluation() {
    if (_evaluationScheduled || _disposed || !_isActive) return;
    _evaluationScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _evaluationScheduled = false;
        if (!_disposed) _evaluate();
      })
      ..ensureVisualUpdate();
  }

  void _evaluate() {
    if (!_isActive) return;
    final viewport = _viewportRect;
    if (viewport == null) return;
    final threshold = _cardVisible ? _hiddenRatio : _shownRatio;
    InlineAudioDockEntry? visibleEntry;
    for (final entry in _entries) {
      if (entry.audioUrl != _url) continue;
      final rect = _rectInViewport(entry);
      if (rect == null || rect.isEmpty || !rect.overlaps(viewport)) continue;
      final shown = rect.intersect(viewport);
      final ratio = (shown.width * shown.height) / (rect.width * rect.height);
      if (ratio >= threshold) {
        visibleEntry = entry;
        break;
      }
    }
    _cardVisible = visibleEntry != null;
    if (visibleEntry != null && !canLocate) markOrigin(visibleEntry);
    _settle();
  }

  void _settle() {
    if (!hasHiddenAudio) {
      _expanded = false;
    } else if (!_collapsedByUser &&
        (expandUnseen || canLocate) &&
        (_status == InlineAudioPlaybackStatus.playing ||
            _status == InlineAudioPlaybackStatus.loading)) {
      _expanded = true;
    }
    _notifyIfChanged();
  }

  void _notifyIfChanged() {
    final next = (expanded: _expanded, hasHiddenAudio: hasHiddenAudio);
    if (next == _notified) return;
    _notified = next;
    notifyListeners();
  }

  /// 未被底部栏遮住的正文区域。
  Rect? get _viewportRect {
    final box = _viewport?.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final height = box.size.height - _viewport!._bottomInset;
    return height <= 0 ? null : Offset.zero & Size(box.size.width, height);
  }

  Rect? _rectInViewport(InlineAudioDockEntry entry) {
    final viewportBox = _viewport?.context.findRenderObject();
    if (viewportBox is! RenderBox || !entry.context.mounted) return null;
    final box = entry.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final offset = box.localToGlobal(Offset.zero, ancestor: viewportBox);
    // 被 keep-alive 保留但已移出列表的楼层没有有效坐标。
    return offset.isFinite ? offset & box.size : null;
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    _viewport = null;
    super.dispose();
  }
}

/// 创建随页面销毁的 [InlineAudioDockController]，并跟随全局播放状态更新。
InlineAudioDockController useInlineAudioDock(
  WidgetRef ref, {
  List<Object?> keys = const [],
}) {
  final dock = useMemoized(
    () => InlineAudioDockController(ref.read(inlineAudioPlayerProvider)),
    keys,
  );
  useEffect(() => dock.dispose, [dock]);
  dock.expandUnseen = useContext().isMacDesktopAppleStyle;
  ref.listen(
    inlineAudioPlayerProvider.select((s) => (s.activeUrl, s.status)),
    (_, next) => dock.updatePlayback(next.$1, next.$2),
  );
  return dock;
}

/// 包住帖子正文：以自身范围作为可见区域，并在滚动或内容高度变化时更新 [dock]。
class InlineAudioDockScope extends StatefulWidget {
  const InlineAudioDockScope({
    super.key,
    required this.dock,
    required this.child,
  });

  final InlineAudioDockController dock;
  final Widget child;

  static InlineAudioDockController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_InheritedInlineAudioDock>()
      ?.dock;

  @override
  State<InlineAudioDockScope> createState() => _InlineAudioDockScopeState();
}

class _InlineAudioDockScopeState extends State<InlineAudioDockScope> {
  double _bottomInset = 0;

  @override
  void initState() {
    super.initState();
    widget.dock._viewport = this;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bottomInset = MediaQuery.paddingOf(context).bottom;
    widget.dock.scheduleEvaluation();
  }

  @override
  void didUpdateWidget(covariant InlineAudioDockScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.dock, widget.dock)) {
      _detach(oldWidget.dock);
      widget.dock
        .._viewport = this
        ..scheduleEvaluation();
    }
  }

  @override
  void dispose() {
    _detach(widget.dock);
    super.dispose();
  }

  void _detach(InlineAudioDockController dock) {
    if (identical(dock._viewport, this)) dock._viewport = null;
  }

  bool _onNotification(Notification notification) {
    if (notification is ScrollNotification ||
        notification is ScrollMetricsNotification) {
      widget.dock.scheduleEvaluation();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => _InheritedInlineAudioDock(
    dock: widget.dock,
    child: NotificationListener<Notification>(
      onNotification: _onNotification,
      child: widget.child,
    ),
  );
}

class _InheritedInlineAudioDock extends InheritedWidget {
  const _InheritedInlineAudioDock({required this.dock, required super.child});

  final InlineAudioDockController dock;

  @override
  bool updateShouldNotify(_InheritedInlineAudioDock oldWidget) =>
      !identical(oldWidget.dock, dock);
}
