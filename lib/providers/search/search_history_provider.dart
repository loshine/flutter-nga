import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/search/search_options_provider.dart';

/// 搜索记录的分类，各类记录互不影响。
///
/// 用户名和用户 ID 分开保存：两者的搜索方式不同，混在一起点击时会搜错。
enum SearchHistoryType {
  topic('主题', PrefsKeys.searchHistoryTopic),
  forum('版块', PrefsKeys.searchHistoryForum),
  userName('用户名', PrefsKeys.searchHistoryUserName),
  userId('用户ID', PrefsKeys.searchHistoryUserId);

  const SearchHistoryType(this.label, this.prefsKey);

  /// 当前搜索选项对应的分类。
  factory SearchHistoryType.of(SearchOptionsState options) =>
      switch (options.firstRadio) {
        FIRST_RADIO_FORUM => forum,
        FIRST_RADIO_USER =>
          options.userRadio == USER_RADIO_UID ? userId : userName,
        _ => topic,
      };

  final String label;
  final String prefsKey;
}

/// 某一分类的搜索记录，最近搜索的在最前。保存在本机，不区分账号。
class SearchHistoryNotifier extends Notifier<List<String>> {
  SearchHistoryNotifier(this.type);

  /// 每个分类最多保留的条数。
  static const maxCount = 20;

  final SearchHistoryType type;
  late Future<void> _loaded;

  @override
  List<String> build() {
    _loaded = _load();
    return const [];
  }

  Future<void> _load() async {
    try {
      final prefs = await AppPreferences.instance();
      final history = prefs.getStringList(type.prefsKey);
      if (ref.mounted && history != null) state = List.unmodifiable(history);
    } catch (e) {
      debugPrint('读取搜索记录 ${type.prefsKey} 失败: $e');
    }
  }

  /// 记录一次搜索，已有的关键词移到最前。
  Future<void> add(String keyword) async {
    final text = keyword.trim();
    if (text.isEmpty) return;
    await _update(
      (history) =>
          [text, ...history.where((item) => item != text)].take(maxCount),
    );
  }

  Future<void> remove(String keyword) =>
      _update((history) => history.where((item) => item != keyword));

  Future<void> clear() => _update((_) => const []);

  Future<void> _update(
    Iterable<String> Function(List<String> history) change,
  ) async {
    // 等读取完成再修改，避免覆盖尚未读出的记录。
    await _loaded;
    if (!ref.mounted) return;
    final history = List<String>.unmodifiable(change(state));
    state = history;
    try {
      final prefs = await AppPreferences.instance();
      await prefs.setStringList(type.prefsKey, history);
    } catch (e) {
      debugPrint('保存搜索记录 ${type.prefsKey} 失败: $e');
    }
  }
}

final searchHistoryProvider =
    NotifierProvider.family<
      SearchHistoryNotifier,
      List<String>,
      SearchHistoryType
    >(SearchHistoryNotifier.new);
