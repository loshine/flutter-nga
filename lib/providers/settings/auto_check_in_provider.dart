import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/settings/persisted_toggle_notifier.dart';

/// 是否自动签到，默认关闭。
class AutoCheckInNotifier extends PersistedToggleNotifier {
  AutoCheckInNotifier() : super(PrefsKeys.autoCheckInEnabled);
}

final autoCheckInProvider = NotifierProvider<AutoCheckInNotifier, bool>(
  AutoCheckInNotifier.new,
);
