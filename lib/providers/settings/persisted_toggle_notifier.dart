import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';

/// 保存在本地设置 [_key] 中的开关，默认关闭。
abstract class PersistedToggleNotifier extends Notifier<bool> {
  PersistedToggleNotifier(this._key);

  final String _key;
  bool _changed = false;
  late Future<void> _loaded;

  @override
  bool build() {
    _loaded = _load();
    return false;
  }

  /// 等本地设置读取完成后返回开关状态。
  Future<bool> isEnabled() async {
    await _loaded;
    return ref.mounted && state;
  }

  Future<void> _load() async {
    try {
      final prefs = await AppPreferences.instance();
      final enabled = prefs.getBool(_key) ?? false;
      // 读取完成前用户已经切换过，以用户的选择为准。
      if (ref.mounted && !_changed) state = enabled;
    } catch (e) {
      debugPrint('读取设置 $_key 失败: $e');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _changed = true;
    state = enabled;
    try {
      final prefs = await AppPreferences.instance();
      await prefs.setBool(_key, enabled);
    } catch (e) {
      debugPrint('保存设置 $_key 失败: $e');
    }
  }
}
