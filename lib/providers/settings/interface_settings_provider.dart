import 'dart:convert';
import 'dart:ui' show FontWeight;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/utils/time_display.dart';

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

/// 帖子列表标题粗细：常规（Normal，默认）或 Medium（w500）。
enum TopicTitleFontWeight {
  normal(storageValue: 'normal', label: '常规', fontWeight: FontWeight.normal),
  medium(storageValue: 'medium', label: 'Medium', fontWeight: FontWeight.w500);

  const TopicTitleFontWeight({
    required this.storageValue,
    required this.label,
    required this.fontWeight,
  });

  final String storageValue;
  final String label;
  final FontWeight fontWeight;

  static TopicTitleFontWeight fromStorage(String? value) {
    if (value == medium.storageValue) return medium;
    return normal;
  }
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
  row2Left(label: '第 3 行左侧'),
  row2Right(label: '第 3 行右侧');

  const TopicMetaSlot({required this.label, this.twoLineLabel});

  final String label;
  final String? twoLineLabel;

  String labelFor(TopicMetaRowCount rowCount) =>
      rowCount == TopicMetaRowCount.twoLines ? (twoLineLabel ?? label) : label;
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

  /// 按插入顺序去重、截断至 [maxCount] 并冻结为不可变列表。
  static List<TopicMetaField> normalizeList(
    Iterable<TopicMetaField> fields, {
    int maxCount = TopicCardMetaLayout.maxFieldsPerSlot,
  }) => List.unmodifiable({...fields}.take(maxCount));

  static List<TopicMetaField> _fromStorageJsonList(
    Object? raw, {
    required List<TopicMetaField> fallback,
  }) {
    if (raw is! List) return fallback;
    return normalizeList(
      raw
          .whereType<String>()
          .map((token) => fromStorageToken(token.trim()))
          .whereType<TopicMetaField>(),
    );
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
      row1Left: row1Left != null
          ? TopicMetaField.normalizeList(row1Left)
          : this.row1Left,
      row1Right: row1Right != null
          ? TopicMetaField.normalizeList(row1Right)
          : this.row1Right,
      row2Left: row2Left != null
          ? TopicMetaField.normalizeList(row2Left)
          : this.row2Left,
      row2Right: row2Right != null
          ? TopicMetaField.normalizeList(row2Right)
          : this.row2Right,
    );
  }

  TopicCardMetaLayout withSlot(
    TopicMetaSlot slot,
    List<TopicMetaField> fields,
  ) {
    switch (slot) {
      case TopicMetaSlot.row1Left:
        return copyWith(row1Left: fields);
      case TopicMetaSlot.row1Right:
        return copyWith(row1Right: fields);
      case TopicMetaSlot.row2Left:
        return copyWith(row2Left: fields);
      case TopicMetaSlot.row2Right:
        return copyWith(row2Right: fields);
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

  String toStorageString() => jsonEncode({
    'rowCount': rowCount.storageValue,
    'row1Left': [for (final f in row1Left) f.storageValue],
    'row1Right': [for (final f in row1Right) f.storageValue],
    'row2Left': [for (final f in row2Left) f.storageValue],
    'row2Right': [for (final f in row2Right) f.storageValue],
  });

  static TopicCardMetaLayout fromStorageString(String? raw) {
    if (raw == null || raw.isEmpty) return defaultTwoLine;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return defaultTwoLine;
      final rawRowCount = decoded['rowCount'];
      return TopicCardMetaLayout(
        rowCount: TopicMetaRowCount.fromStorage(
          rawRowCount is int ? rawRowCount : null,
        ),
        row1Left: TopicMetaField._fromStorageJsonList(
          decoded['row1Left'],
          fallback: defaultTwoLine.row1Left,
        ),
        row1Right: TopicMetaField._fromStorageJsonList(
          decoded['row1Right'],
          fallback: defaultTwoLine.row1Right,
        ),
        row2Left: TopicMetaField._fromStorageJsonList(
          decoded['row2Left'],
          fallback: defaultTwoLine.row2Left,
        ),
        row2Right: TopicMetaField._fromStorageJsonList(
          decoded['row2Right'],
          fallback: defaultTwoLine.row2Right,
        ),
      );
    } on FormatException {
      return defaultTwoLine;
    }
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

/// 点击回复（发布的回复 / `read.php?tid=...&pid=...` 链接）时的打开方式。
enum ReplyOpenMode {
  /// 默认：直接打开完整帖子并自动定位、滚动高亮目标楼层。
  locateInTopic(storageValue: 'locate_in_topic', label: '定位原帖'),

  /// 对齐官方网页与 MNGA：先以独立单条回复页打开，再按需点击「进入主题」。
  singleReply(storageValue: 'single_reply', label: '单条回复');

  const ReplyOpenMode({required this.storageValue, required this.label});

  final String storageValue;
  final String label;

  static ReplyOpenMode fromStorage(
    String? value, {
    ReplyOpenMode fallback = ReplyOpenMode.locateInTopic,
  }) {
    if (value == singleReply.storageValue) return singleReply;
    if (value == locateInTopic.storageValue) return locateInTopic;
    return fallback;
  }
}

/// 重新进入已读主题时的断点续读策略。
enum ReadingResumeMode {
  /// 默认：先打开第 1 页，在底部工具栏上方展示轻量「继续阅读」提示条。
  prompt(storageValue: 'prompt', label: '提示跳转'),

  /// 直接定位并加载上次阅读页码与楼层。
  auto(storageValue: 'auto', label: '自动跳转'),

  /// 不自动跳转也不弹提示（仍保留阅读进度记录）。
  off(storageValue: 'off', label: '关闭');

  const ReadingResumeMode({required this.storageValue, required this.label});

  final String storageValue;
  final String label;

  static ReadingResumeMode fromStorage(String? value) {
    for (final mode in ReadingResumeMode.values) {
      if (mode.storageValue == value) return mode;
    }
    return prompt;
  }
}

class InterfaceSettingsState {
  final double contentSizeMultiple;
  final double titleSizeMultiple;
  final TopicTitleFontWeight titleFontWeight;
  final CustomLineHeight lineHeight;
  final TopicCardMetaLayout topicCardMetaLayout;

  /// 帖子详情页是否启用左右滑动翻页（默认关闭，macOS 桌面端不生效）。
  final bool swipePageTurnEnabled;

  /// 帖子详情页底部上拉加载更多时是否自动翻到下一页（默认开启；关闭后仅刷新当前页）。
  final bool pullUpAutoNextPage;

  /// 帖子楼层是否采用底栏快捷操作样式（默认开启：发帖时间显示在楼层号旁，
  /// 底栏展示回复与更多操作；关闭后恢复经典样式）。
  final bool replyBottomActionsEnabled;

  /// 用户名首字（UID 账号为末四位）是否显示彩色背景（默认开启；关闭后以纯文本显示）。
  final bool usernameInitialBackgroundEnabled;

  /// 帖子楼层是否显示用户签名（默认关闭）。
  final bool showSignature;

  /// 点击「发布的回复」或 `read.php?tid=...&pid=...` 链接时的打开方式。
  final ReplyOpenMode replyOpenMode;

  /// 点击「书签」列表项时的打开方式（默认单条回复页）。
  final ReplyOpenMode bookmarkOpenMode;

  /// 重新进入已读主题时的断点续读策略（默认提示跳转）。
  final ReadingResumeMode readingResumeMode;

  /// 帖子列表与帖子详情共用的时间显示配置。
  final TimeDisplayConfig timeDisplayConfig;

  const InterfaceSettingsState({
    this.contentSizeMultiple = 1.0,
    this.titleSizeMultiple = 1.0,
    this.titleFontWeight = TopicTitleFontWeight.normal,
    this.lineHeight = CustomLineHeight.MEDIUM,
    this.topicCardMetaLayout = TopicCardMetaLayout.defaultTwoLine,
    this.swipePageTurnEnabled = false,
    this.pullUpAutoNextPage = true,
    this.replyBottomActionsEnabled = true,
    this.usernameInitialBackgroundEnabled = true,
    this.showSignature = false,
    this.replyOpenMode = ReplyOpenMode.locateInTopic,
    this.bookmarkOpenMode = ReplyOpenMode.singleReply,
    this.readingResumeMode = ReadingResumeMode.prompt,
    this.timeDisplayConfig = TimeDisplayConfig.defaults,
  });

  InterfaceSettingsState copyWith({
    double? contentSizeMultiple,
    double? titleSizeMultiple,
    TopicTitleFontWeight? titleFontWeight,
    CustomLineHeight? lineHeight,
    TopicCardMetaLayout? topicCardMetaLayout,
    bool? swipePageTurnEnabled,
    bool? pullUpAutoNextPage,
    bool? replyBottomActionsEnabled,
    bool? usernameInitialBackgroundEnabled,
    bool? showSignature,
    ReplyOpenMode? replyOpenMode,
    ReplyOpenMode? bookmarkOpenMode,
    ReadingResumeMode? readingResumeMode,
    TimeDisplayConfig? timeDisplayConfig,
  }) {
    return InterfaceSettingsState(
      contentSizeMultiple: contentSizeMultiple ?? this.contentSizeMultiple,
      titleSizeMultiple: titleSizeMultiple ?? this.titleSizeMultiple,
      titleFontWeight: titleFontWeight ?? this.titleFontWeight,
      lineHeight: lineHeight ?? this.lineHeight,
      topicCardMetaLayout: topicCardMetaLayout ?? this.topicCardMetaLayout,
      swipePageTurnEnabled: swipePageTurnEnabled ?? this.swipePageTurnEnabled,
      pullUpAutoNextPage: pullUpAutoNextPage ?? this.pullUpAutoNextPage,
      replyBottomActionsEnabled:
          replyBottomActionsEnabled ?? this.replyBottomActionsEnabled,
      usernameInitialBackgroundEnabled:
          usernameInitialBackgroundEnabled ??
          this.usernameInitialBackgroundEnabled,
      showSignature: showSignature ?? this.showSignature,
      replyOpenMode: replyOpenMode ?? this.replyOpenMode,
      bookmarkOpenMode: bookmarkOpenMode ?? this.bookmarkOpenMode,
      readingResumeMode: readingResumeMode ?? this.readingResumeMode,
      timeDisplayConfig: timeDisplayConfig ?? this.timeDisplayConfig,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InterfaceSettingsState &&
          other.contentSizeMultiple == contentSizeMultiple &&
          other.titleSizeMultiple == titleSizeMultiple &&
          other.titleFontWeight == titleFontWeight &&
          other.lineHeight == lineHeight &&
          other.topicCardMetaLayout == topicCardMetaLayout &&
          other.swipePageTurnEnabled == swipePageTurnEnabled &&
          other.pullUpAutoNextPage == pullUpAutoNextPage &&
          other.replyBottomActionsEnabled == replyBottomActionsEnabled &&
          other.usernameInitialBackgroundEnabled ==
              usernameInitialBackgroundEnabled &&
          other.showSignature == showSignature &&
          other.replyOpenMode == replyOpenMode &&
          other.bookmarkOpenMode == bookmarkOpenMode &&
          other.readingResumeMode == readingResumeMode &&
          other.timeDisplayConfig == timeDisplayConfig;

  @override
  int get hashCode => Object.hash(
    contentSizeMultiple,
    titleSizeMultiple,
    titleFontWeight,
    lineHeight,
    topicCardMetaLayout,
    swipePageTurnEnabled,
    pullUpAutoNextPage,
    replyBottomActionsEnabled,
    usernameInitialBackgroundEnabled,
    showSignature,
    replyOpenMode,
    bookmarkOpenMode,
    readingResumeMode,
    timeDisplayConfig,
  );
}

class InterfaceSettingsNotifier extends Notifier<InterfaceSettingsState> {
  SharedPreferencesWithCache? _prefs;
  bool _initialized = false;
  Future<void>? _initFuture;

  @override
  InterfaceSettingsState build() => const InterfaceSettingsState();

  Future<SharedPreferencesWithCache> get _settings async {
    _prefs ??= await AppPreferences.instance();
    return _prefs!;
  }

  /// 确保已从本地存储完成至少一次初始化（冷启动深链等场景可安全重复调用）。
  Future<void> ensureInitialized() {
    if (_initialized) return Future.value();
    return _initFuture ??= init().whenComplete(() => _initFuture = null);
  }

  Future<void> init() async {
    final settings = await _settings;
    final contentSize =
        settings.getDouble(PrefsKeys.uiContentSizeMultiple) ?? 1.0;
    final titleSize = settings.getDouble(PrefsKeys.uiTitleSizeMultiple) ?? 1.0;
    final titleFontWeight = TopicTitleFontWeight.fromStorage(
      settings.getString(PrefsKeys.uiTitleFontWeight),
    );
    final lineHeightIndex =
        settings.getInt(PrefsKeys.uiLineHeight) ??
        CustomLineHeight.MEDIUM.index;
    final metaLayout = TopicCardMetaLayout.fromStorageString(
      settings.getString(PrefsKeys.uiTopicCardMetaLayout),
    );
    final swipePageTurnEnabled =
        settings.getBool(PrefsKeys.uiSwipePageTurnEnabled) ?? false;
    final pullUpAutoNextPage =
        settings.getBool(PrefsKeys.uiPullUpAutoNextPage) ?? true;
    final replyBottomActionsEnabled =
        settings.getBool(PrefsKeys.uiReplyBottomActionsEnabled) ?? true;
    final usernameInitialBackgroundEnabled =
        settings.getBool(PrefsKeys.uiUsernameInitialBackgroundEnabled) ?? true;
    final showSignature = settings.getBool(PrefsKeys.uiShowSignature) ?? false;
    final replyOpenMode = ReplyOpenMode.fromStorage(
      settings.getString(PrefsKeys.uiReplyOpenMode),
    );
    final bookmarkOpenMode = ReplyOpenMode.fromStorage(
      settings.getString(PrefsKeys.uiBookmarkOpenMode),
      fallback: ReplyOpenMode.singleReply,
    );
    final readingResumeMode = ReadingResumeMode.fromStorage(
      settings.getString(PrefsKeys.uiReadingResumeMode),
    );
    final timeDisplayConfig = TimeDisplayConfig(
      mode: TimeDisplayMode.fromStorage(
        settings.getString(PrefsKeys.uiTimeDisplayMode),
      ),
      pattern: TimeDisplayPattern.fromStorage(
        settings.getString(PrefsKeys.uiTimeDisplayPattern),
      ),
      showCurrentYear:
          settings.getBool(PrefsKeys.uiTimeShowCurrentYear) ?? false,
    );

    _initialized = true;
    state = InterfaceSettingsState(
      contentSizeMultiple: contentSize,
      titleSizeMultiple: titleSize,
      titleFontWeight: titleFontWeight,
      lineHeight: _getLineHeightByIndex(lineHeightIndex),
      topicCardMetaLayout: metaLayout,
      swipePageTurnEnabled: swipePageTurnEnabled,
      pullUpAutoNextPage: pullUpAutoNextPage,
      replyBottomActionsEnabled: replyBottomActionsEnabled,
      usernameInitialBackgroundEnabled: usernameInitialBackgroundEnabled,
      showSignature: showSignature,
      replyOpenMode: replyOpenMode,
      bookmarkOpenMode: bookmarkOpenMode,
      readingResumeMode: readingResumeMode,
      timeDisplayConfig: timeDisplayConfig,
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

  Future<void> setTitleFontWeight(TopicTitleFontWeight weight) async {
    if (weight == state.titleFontWeight) return;
    state = state.copyWith(titleFontWeight: weight);
    final settings = await _settings;
    await settings.setString(PrefsKeys.uiTitleFontWeight, weight.storageValue);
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

  Future<void> setSwipePageTurnEnabled(bool enabled) async {
    if (enabled == state.swipePageTurnEnabled) return;
    state = state.copyWith(swipePageTurnEnabled: enabled);
    final settings = await _settings;
    await settings.setBool(PrefsKeys.uiSwipePageTurnEnabled, enabled);
  }

  Future<void> setPullUpAutoNextPage(bool enabled) async {
    if (enabled == state.pullUpAutoNextPage) return;
    state = state.copyWith(pullUpAutoNextPage: enabled);
    final settings = await _settings;
    await settings.setBool(PrefsKeys.uiPullUpAutoNextPage, enabled);
  }

  Future<void> setReplyBottomActionsEnabled(bool enabled) async {
    if (enabled == state.replyBottomActionsEnabled) return;
    state = state.copyWith(replyBottomActionsEnabled: enabled);
    final settings = await _settings;
    await settings.setBool(PrefsKeys.uiReplyBottomActionsEnabled, enabled);
  }

  Future<void> setUsernameInitialBackgroundEnabled(bool enabled) async {
    if (enabled == state.usernameInitialBackgroundEnabled) return;
    state = state.copyWith(usernameInitialBackgroundEnabled: enabled);
    final settings = await _settings;
    await settings.setBool(
      PrefsKeys.uiUsernameInitialBackgroundEnabled,
      enabled,
    );
  }

  Future<void> setShowSignature(bool enabled) async {
    if (enabled == state.showSignature) return;
    state = state.copyWith(showSignature: enabled);
    final settings = await _settings;
    await settings.setBool(PrefsKeys.uiShowSignature, enabled);
  }

  Future<void> setReplyOpenMode(ReplyOpenMode mode) async {
    if (mode == state.replyOpenMode) return;
    state = state.copyWith(replyOpenMode: mode);
    final settings = await _settings;
    await settings.setString(PrefsKeys.uiReplyOpenMode, mode.storageValue);
  }

  Future<void> setBookmarkOpenMode(ReplyOpenMode mode) async {
    if (mode == state.bookmarkOpenMode) return;
    state = state.copyWith(bookmarkOpenMode: mode);
    final settings = await _settings;
    await settings.setString(PrefsKeys.uiBookmarkOpenMode, mode.storageValue);
  }

  Future<void> setReadingResumeMode(ReadingResumeMode mode) async {
    if (mode == state.readingResumeMode) return;
    state = state.copyWith(readingResumeMode: mode);
    final settings = await _settings;
    await settings.setString(PrefsKeys.uiReadingResumeMode, mode.storageValue);
  }

  Future<void> setTimeDisplayMode(TimeDisplayMode mode) async {
    if (mode == state.timeDisplayConfig.mode) return;
    state = state.copyWith(
      timeDisplayConfig: state.timeDisplayConfig.copyWith(mode: mode),
    );
    final settings = await _settings;
    await settings.setString(PrefsKeys.uiTimeDisplayMode, mode.storageValue);
  }

  Future<void> setTimeDisplayPattern(TimeDisplayPattern pattern) async {
    if (pattern == state.timeDisplayConfig.pattern) return;
    state = state.copyWith(
      timeDisplayConfig: state.timeDisplayConfig.copyWith(pattern: pattern),
    );
    final settings = await _settings;
    await settings.setString(
      PrefsKeys.uiTimeDisplayPattern,
      pattern.storageValue,
    );
  }

  Future<void> setTimeShowCurrentYear(bool show) async {
    if (show == state.timeDisplayConfig.showCurrentYear) return;
    state = state.copyWith(
      timeDisplayConfig: state.timeDisplayConfig.copyWith(
        showCurrentYear: show,
      ),
    );
    final settings = await _settings;
    await settings.setBool(PrefsKeys.uiTimeShowCurrentYear, show);
  }

  Future<void> _saveMetaLayout(TopicCardMetaLayout layout) async {
    state = state.copyWith(topicCardMetaLayout: layout);
    final settings = await _settings;
    await settings.setString(
      PrefsKeys.uiTopicCardMetaLayout,
      layout.toStorageString(),
    );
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
