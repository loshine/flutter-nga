import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';

enum CustomLineHeight { NORMAL, MEDIUM, LARGE, XLARGE, XXLARGE }

extension LineHeightExtension on CustomLineHeight {
  double get size {
    switch (this) {
      case CustomLineHeight.NORMAL:
        return 1.2;
      case CustomLineHeight.LARGE:
        return 1.6;
      case CustomLineHeight.XLARGE:
        return 1.8;
      case CustomLineHeight.XXLARGE:
        return 2.0;
      case CustomLineHeight.MEDIUM:
        return 1.4;
    }
  }

  String get name {
    switch (this) {
      case CustomLineHeight.NORMAL:
        return "紧凑";
      case CustomLineHeight.LARGE:
        return "大杯";
      case CustomLineHeight.XLARGE:
        return "加大杯";
      case CustomLineHeight.XXLARGE:
        return "超级加倍";
      case CustomLineHeight.MEDIUM:
        return "Material Design";
    }
  }

  String get nameWithSize => "$name(x $size)";
}

/// 帖子列表卡片行数模式：两行（标题 + 1 行元信息，默认）或三行（标题 + 2 行元信息）。
enum TopicMetaRowCount {
  twoLines(storageValue: 2, label: '两行'),
  threeLines(storageValue: 3, label: '三行');

  const TopicMetaRowCount({required this.storageValue, required this.label});

  final int storageValue;
  final String label;

  static TopicMetaRowCount fromStorage(int? value) {
    if (value == threeLines.storageValue) return threeLines;
    return twoLines;
  }
}

/// 帖子列表卡片元信息槽位标识（第 2 行左/右、第 3 行左/右）。
enum TopicMetaSlot {
  row1Left(label: '第 2 行左侧', twoLineLabel: '元信息左侧'),
  row1Right(label: '第 2 行右侧', twoLineLabel: '元信息右侧'),
  row2Left(label: '第 3 行左侧', twoLineLabel: '第 3 行左侧'),
  row2Right(label: '第 3 行右侧', twoLineLabel: '第 3 行右侧');

  const TopicMetaSlot({required this.label, required this.twoLineLabel});

  final String label;
  final String twoLineLabel;

  String labelFor(TopicMetaRowCount rowCount) =>
      rowCount == TopicMetaRowCount.twoLines ? twoLineLabel : label;
}

/// 每个元信息槽位可选的基础信息控件（每槽支持按序多选，最多 3 个）。
enum TopicMetaField {
  author(storageValue: 'author', label: '发帖作者'),
  lastPoster(storageValue: 'last_poster', label: '最新回复人'),
  replies(storageValue: 'replies', label: '回复数'),
  lastPostTime(storageValue: 'last_post_time', label: '最新回复时间'),
  postDate(storageValue: 'post_date', label: '发帖时间');

  const TopicMetaField({required this.storageValue, required this.label});

  final String storageValue;
  final String label;

  /// 是否为可变长用户名文本（窄屏时优先省略截断）。
  bool get isFlexible => this == author || this == lastPoster;

  static TopicMetaField? fromStorageToken(String token) {
    for (final field in TopicMetaField.values) {
      if (field.storageValue == token) return field;
    }
    return null;
  }

  /// 将槽位有序列表编码为逗号分隔字符串（空列表编码为空串）。
  static String encodeList(List<TopicMetaField> fields) =>
      fields.map((f) => f.storageValue).join(',');

  /// 从持久化字符串解码有序槽位列表；`null` 表示未配置使用 [fallback]，空串表示留空。
  static List<TopicMetaField> decodeList(
    String? raw, {
    required List<TopicMetaField> fallback,
    int maxCount = TopicCardMetaLayout.maxFieldsPerSlot,
  }) {
    if (raw == null) return fallback;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final result = <TopicMetaField>[];
    for (final token in trimmed.split(',')) {
      final field = fromStorageToken(token.trim());
      if (field != null && !result.contains(field)) {
        result.add(field);
        if (result.length >= maxCount) break;
      }
    }
    return List.unmodifiable(result);
  }
}

/// 帖子列表卡片元信息布局配置。
///
/// 默认值 [defaultTwoLine] 保持本分支之前的经典两行样式：
/// 第 2 行左为 `[发帖作者]`，右为 `[回复数, 最新回复时间]`。
class TopicCardMetaLayout {
  const TopicCardMetaLayout({
    this.rowCount = TopicMetaRowCount.twoLines,
    this.row1Left = const [TopicMetaField.author],
    this.row1Right = const [
      TopicMetaField.replies,
      TopicMetaField.lastPostTime,
    ],
    this.row2Left = const [TopicMetaField.lastPoster],
    this.row2Right = const [TopicMetaField.lastPostTime],
  });

  static const int maxFieldsPerSlot = 3;

  static const defaultTwoLine = TopicCardMetaLayout();

  static const defaultThreeLine = TopicCardMetaLayout(
    rowCount: TopicMetaRowCount.threeLines,
    row1Left: [TopicMetaField.author],
    row1Right: [TopicMetaField.replies],
    row2Left: [TopicMetaField.lastPoster],
    row2Right: [TopicMetaField.lastPostTime],
  );

  final TopicMetaRowCount rowCount;
  final List<TopicMetaField> row1Left;
  final List<TopicMetaField> row1Right;
  final List<TopicMetaField> row2Left;
  final List<TopicMetaField> row2Right;

  bool get isThreeLines => rowCount == TopicMetaRowCount.threeLines;

  bool get isDefault => this == defaultTwoLine;

  List<TopicMetaSlot> get activeSlots => isThreeLines
      ? TopicMetaSlot.values
      : const [TopicMetaSlot.row1Left, TopicMetaSlot.row1Right];

  List<TopicMetaField> fieldsFor(TopicMetaSlot slot) {
    switch (slot) {
      case TopicMetaSlot.row1Left:
        return row1Left;
      case TopicMetaSlot.row1Right:
        return row1Right;
      case TopicMetaSlot.row2Left:
        return row2Left;
      case TopicMetaSlot.row2Right:
        return row2Right;
    }
  }

  /// 生成用于设置列表展示的槽位摘要文案。
  String summaryFor(TopicMetaSlot slot) {
    final fields = fieldsFor(slot);
    if (fields.isEmpty) return '留空';
    return fields.map((f) => f.label).join(' · ');
  }

  TopicCardMetaLayout copyWith({
    TopicMetaRowCount? rowCount,
    List<TopicMetaField>? row1Left,
    List<TopicMetaField>? row1Right,
    List<TopicMetaField>? row2Left,
    List<TopicMetaField>? row2Right,
  }) {
    return TopicCardMetaLayout(
      rowCount: rowCount ?? this.rowCount,
      row1Left: row1Left != null ? _normalize(row1Left) : this.row1Left,
      row1Right: row1Right != null ? _normalize(row1Right) : this.row1Right,
      row2Left: row2Left != null ? _normalize(row2Left) : this.row2Left,
      row2Right: row2Right != null ? _normalize(row2Right) : this.row2Right,
    );
  }

  TopicCardMetaLayout withSlot(
    TopicMetaSlot slot,
    List<TopicMetaField> fields,
  ) {
    final normalized = _normalize(fields);
    switch (slot) {
      case TopicMetaSlot.row1Left:
        return copyWith(row1Left: normalized);
      case TopicMetaSlot.row1Right:
        return copyWith(row1Right: normalized);
      case TopicMetaSlot.row2Left:
        return copyWith(row2Left: normalized);
      case TopicMetaSlot.row2Right:
        return copyWith(row2Right: normalized);
    }
  }

  /// 切换两行/三行模式：若当前仍是对应模式的默认槽位，则自动切至目标模式的无重复默认预设；
  /// 若用户已自定义过槽位，则保留原槽位配置。
  TopicCardMetaLayout switchRowCount(TopicMetaRowCount target) {
    if (target == rowCount) return this;
    if (target == TopicMetaRowCount.threeLines && this == defaultTwoLine) {
      return defaultThreeLine;
    }
    if (target == TopicMetaRowCount.twoLines && this == defaultThreeLine) {
      return defaultTwoLine;
    }
    return copyWith(rowCount: target);
  }

  static List<TopicMetaField> _normalize(List<TopicMetaField> fields) {
    final result = <TopicMetaField>[];
    for (final field in fields) {
      if (!result.contains(field)) {
        result.add(field);
        if (result.length >= maxFieldsPerSlot) break;
      }
    }
    return List.unmodifiable(result);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicCardMetaLayout &&
          other.rowCount == rowCount &&
          listEquals(other.row1Left, row1Left) &&
          listEquals(other.row1Right, row1Right) &&
          listEquals(other.row2Left, row2Left) &&
          listEquals(other.row2Right, row2Right);

  @override
  int get hashCode => Object.hash(
    rowCount,
    Object.hashAll(row1Left),
    Object.hashAll(row1Right),
    Object.hashAll(row2Left),
    Object.hashAll(row2Right),
  );
}

class InterfaceSettingsState {
  final double contentSizeMultiple;
  final double titleSizeMultiple;
  final CustomLineHeight lineHeight;
  final TopicCardMetaLayout topicCardMetaLayout;

  const InterfaceSettingsState({
    this.contentSizeMultiple = 1.0,
    this.titleSizeMultiple = 1.0,
    this.lineHeight = CustomLineHeight.MEDIUM,
    this.topicCardMetaLayout = TopicCardMetaLayout.defaultTwoLine,
  });

  InterfaceSettingsState copyWith({
    double? contentSizeMultiple,
    double? titleSizeMultiple,
    CustomLineHeight? lineHeight,
    TopicCardMetaLayout? topicCardMetaLayout,
  }) {
    return InterfaceSettingsState(
      contentSizeMultiple: contentSizeMultiple ?? this.contentSizeMultiple,
      titleSizeMultiple: titleSizeMultiple ?? this.titleSizeMultiple,
      lineHeight: lineHeight ?? this.lineHeight,
      topicCardMetaLayout: topicCardMetaLayout ?? this.topicCardMetaLayout,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InterfaceSettingsState &&
          other.contentSizeMultiple == contentSizeMultiple &&
          other.titleSizeMultiple == titleSizeMultiple &&
          other.lineHeight == lineHeight &&
          other.topicCardMetaLayout == topicCardMetaLayout;

  @override
  int get hashCode => Object.hash(
    contentSizeMultiple,
    titleSizeMultiple,
    lineHeight,
    topicCardMetaLayout,
  );
}

class InterfaceSettingsNotifier extends Notifier<InterfaceSettingsState> {
  SharedPreferencesWithCache? _prefs;

  @override
  InterfaceSettingsState build() => const InterfaceSettingsState();

  Future<SharedPreferencesWithCache> get _settings async {
    _prefs ??= await AppPreferences.instance();
    return _prefs!;
  }

  Future<void> init() async {
    final settings = await _settings;
    final contentSize =
        settings.getDouble(PrefsKeys.uiContentSizeMultiple) ?? 1.0;
    final titleSize = settings.getDouble(PrefsKeys.uiTitleSizeMultiple) ?? 1.0;
    final lineHeightIndex =
        settings.getInt(PrefsKeys.uiLineHeight) ??
        CustomLineHeight.MEDIUM.index;
    final metaLayout = TopicCardMetaLayout(
      rowCount: TopicMetaRowCount.fromStorage(
        settings.getInt(PrefsKeys.uiTopicMetaRowCount),
      ),
      row1Left: TopicMetaField.decodeList(
        settings.getString(PrefsKeys.uiTopicMetaRow1Left),
        fallback: TopicCardMetaLayout.defaultTwoLine.row1Left,
      ),
      row1Right: TopicMetaField.decodeList(
        settings.getString(PrefsKeys.uiTopicMetaRow1Right),
        fallback: TopicCardMetaLayout.defaultTwoLine.row1Right,
      ),
      row2Left: TopicMetaField.decodeList(
        settings.getString(PrefsKeys.uiTopicMetaRow2Left),
        fallback: TopicCardMetaLayout.defaultTwoLine.row2Left,
      ),
      row2Right: TopicMetaField.decodeList(
        settings.getString(PrefsKeys.uiTopicMetaRow2Right),
        fallback: TopicCardMetaLayout.defaultTwoLine.row2Right,
      ),
    );

    state = InterfaceSettingsState(
      contentSizeMultiple: contentSize,
      titleSizeMultiple: titleSize,
      lineHeight: _getLineHeightByIndex(lineHeightIndex),
      topicCardMetaLayout: metaLayout,
    );
  }

  Future<void> setContentSizeMultiple(double multiple) async {
    if (multiple == state.contentSizeMultiple) return;
    state = state.copyWith(contentSizeMultiple: multiple);
    final settings = await _settings;
    await settings.setDouble(PrefsKeys.uiContentSizeMultiple, multiple);
  }

  Future<void> setTitleSizeMultiple(double multiple) async {
    if (multiple == state.titleSizeMultiple) return;
    state = state.copyWith(titleSizeMultiple: multiple);
    final settings = await _settings;
    await settings.setDouble(PrefsKeys.uiTitleSizeMultiple, multiple);
  }

  Future<void> setLineHeight(int index) async {
    final lineHeight = _getLineHeightByIndex(index);
    if (lineHeight == state.lineHeight) return;
    state = state.copyWith(lineHeight: lineHeight);
    final settings = await _settings;
    await settings.setInt(PrefsKeys.uiLineHeight, index);
  }

  Future<void> setTopicMetaRowCount(TopicMetaRowCount rowCount) async {
    final next = state.topicCardMetaLayout.switchRowCount(rowCount);
    if (next == state.topicCardMetaLayout) return;
    await _saveMetaLayout(next);
  }

  Future<void> setTopicMetaSlot(
    TopicMetaSlot slot,
    List<TopicMetaField> fields,
  ) async {
    final next = state.topicCardMetaLayout.withSlot(slot, fields);
    if (next == state.topicCardMetaLayout) return;
    await _saveMetaLayout(next);
  }

  Future<void> resetTopicCardMetaLayout() async {
    if (state.topicCardMetaLayout.isDefault) return;
    await _saveMetaLayout(TopicCardMetaLayout.defaultTwoLine);
  }

  Future<void> _saveMetaLayout(TopicCardMetaLayout layout) async {
    state = state.copyWith(topicCardMetaLayout: layout);
    final settings = await _settings;
    await Future.wait([
      settings.setInt(
        PrefsKeys.uiTopicMetaRowCount,
        layout.rowCount.storageValue,
      ),
      settings.setString(
        PrefsKeys.uiTopicMetaRow1Left,
        TopicMetaField.encodeList(layout.row1Left),
      ),
      settings.setString(
        PrefsKeys.uiTopicMetaRow1Right,
        TopicMetaField.encodeList(layout.row1Right),
      ),
      settings.setString(
        PrefsKeys.uiTopicMetaRow2Left,
        TopicMetaField.encodeList(layout.row2Left),
      ),
      settings.setString(
        PrefsKeys.uiTopicMetaRow2Right,
        TopicMetaField.encodeList(layout.row2Right),
      ),
    ]);
  }

  CustomLineHeight _getLineHeightByIndex(int index) {
    switch (index) {
      case 0:
        return CustomLineHeight.NORMAL;
      case 2:
        return CustomLineHeight.LARGE;
      case 3:
        return CustomLineHeight.XLARGE;
      case 4:
        return CustomLineHeight.XXLARGE;
      case 1:
      default:
        return CustomLineHeight.MEDIUM;
    }
  }
}

final interfaceSettingsProvider =
    NotifierProvider<InterfaceSettingsNotifier, InterfaceSettingsState>(
      InterfaceSettingsNotifier.new,
    );
