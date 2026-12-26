import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/data.dart';
import 'package:flutter_nga/data/entity/base_url_config.dart';
import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/utils/unread_notification_service.dart';

typedef BackgroundNotificationSettings = ({bool enabled, int intervalMinutes});

/// 后台未读通知的设置，默认关闭；负责把当前账号和网络配置同步给原生端。
class BackgroundNotificationNotifier
    extends Notifier<BackgroundNotificationSettings> {
  /// 可选的检查间隔（分钟），15 是 WorkManager 允许的最小值。
  static const intervalOptions = [15, 30, 60];
  static const defaultIntervalMinutes = 30;

  bool _changed = false;
  int _syncSeq = 0;
  late Future<void> _loaded;

  @override
  BackgroundNotificationSettings build() {
    void onBaseUrlChanged(BaseUrlConfig _) => unawaited(sync());
    void onUserAgentChanged(UserAgentConfig _, String _) => unawaited(sync());
    Data().addBaseUrlChangeListener(onBaseUrlChanged);
    Data().addUserAgentChangeListener(onUserAgentChanged);
    ref.onDispose(() {
      Data().removeBaseUrlChangeListener(onBaseUrlChanged);
      Data().removeUserAgentChangeListener(onUserAgentChanged);
    });
    _loaded = _load();
    return (enabled: false, intervalMinutes: defaultIntervalMinutes);
  }

  Future<void> _load() async {
    try {
      final prefs = await AppPreferences.instance();
      final enabled =
          prefs.getBool(PrefsKeys.backgroundNotificationEnabled) ?? false;
      final interval = prefs.getInt(PrefsKeys.backgroundNotificationInterval);
      // 读取完成前用户已经修改过，以用户的选择为准。
      if (!ref.mounted || _changed) return;
      state = (
        enabled: enabled,
        intervalMinutes: intervalOptions.contains(interval)
            ? interval!
            : defaultIntervalMinutes,
      );
    } catch (err) {
      debugPrint('读取后台通知设置失败: $err');
    }
  }

  /// 申请通知权限并开启，未获得权限时返回 false 且保持关闭。
  Future<bool> enable() async {
    if (!await UnreadNotificationService.requestPermission()) return false;
    if (!ref.mounted) return false;
    await _update((enabled: true, intervalMinutes: state.intervalMinutes));
    return true;
  }

  Future<void> disable() =>
      _update((enabled: false, intervalMinutes: state.intervalMinutes));

  Future<void> setInterval(int minutes) =>
      _update((enabled: state.enabled, intervalMinutes: minutes));

  Future<void> _update(BackgroundNotificationSettings settings) async {
    _changed = true;
    state = settings;
    try {
      final prefs = await AppPreferences.instance();
      await prefs.setBool(
        PrefsKeys.backgroundNotificationEnabled,
        settings.enabled,
      );
      await prefs.setInt(
        PrefsKeys.backgroundNotificationInterval,
        settings.intervalMinutes,
      );
    } catch (err) {
      debugPrint('保存后台通知设置失败: $err');
    }
    await sync();
  }

  /// 把设置、当前账号和网络配置同步给原生端。启动、账号变化和设置变化后调用；
  /// 未登录或已关闭时停止检查并清除原生端的登录信息。
  Future<void> sync() async {
    if (!UnreadNotificationService.isSupported) return;
    final seq = ++_syncSeq;
    try {
      await _loaded;
      if (!ref.mounted || seq != _syncSeq) return;
      final user = state.enabled
          ? await ref.read(userRepositoryProvider).getDefaultUser()
          : null;
      // 等待期间又发起了新的同步，以最后一次为准。
      if (!ref.mounted || seq != _syncSeq) return;
      if (user == null) return await UnreadNotificationService.disable();
      await UnreadNotificationService.enable(
        uid: user.uid,
        cookie: user.loginCookie,
        baseUrl: Data().baseUrl,
        userAgent: Data().currentUserAgent,
        intervalMinutes: state.intervalMinutes,
      );
    } catch (err) {
      debugPrint('同步后台通知失败: $err');
    }
  }
}

final backgroundNotificationProvider =
    NotifierProvider<
      BackgroundNotificationNotifier,
      BackgroundNotificationSettings
    >(BackgroundNotificationNotifier.new);
