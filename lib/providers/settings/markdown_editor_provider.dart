import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';

/// 发帖、回帖时是否按 Markdown 书写，默认关闭并记住上次的选择。
class MarkdownEditorNotifier extends Notifier<bool> {
  bool _changed = false;

  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await AppPreferences.instance();
      final enabled = prefs.getBool(PrefsKeys.publishMarkdownEnabled) ?? false;
      // 读取完成前用户已经切换过，以用户的选择为准。
      if (ref.mounted && !_changed) state = enabled;
    } catch (e) {
      debugPrint('MarkdownEditorNotifier: 读取设置失败 $e');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _changed = true;
    state = enabled;
    try {
      final prefs = await AppPreferences.instance();
      await prefs.setBool(PrefsKeys.publishMarkdownEnabled, enabled);
    } catch (e) {
      debugPrint('MarkdownEditorNotifier: 保存设置失败 $e');
    }
  }
}

final markdownEditorProvider = NotifierProvider<MarkdownEditorNotifier, bool>(
  MarkdownEditorNotifier.new,
);
