import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/theme_provider.dart';
import 'package:flutter_nga/utils/app_toast.dart';
import 'package:flutter_nga/utils/native_theme_service.dart';
import 'package:flutter_nga/utils/native_video_player_platform.dart';

import 'my_app.dart';

void main() async {
  // 在 Flutter 自动收录的 MPL 正文前展示源码地址和上游 BSD 声明，仅打开许可页时读取。
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'enough_convert',
    ], await rootBundle.loadString('licenses/enough_convert.txt'));
  });
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS)) {
    VideoPlayerPlatform.instance = NgaNativeVideoPlayerPlatform.instance;
  }
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  // 必须在读取任何设置（含 adaptive_theme 的亮/暗模式）之前完成旧数据迁移。
  await AppPreferences.ensureMigrated();
  // AdaptiveTheme 只在首次构建时读取 light/dark，必须在 runApp 前读出已保存的
  // 主题色与界面风格并注入 Provider，否则冷启动会先闪烁默认样式。
  final (savedTheme, savedDesignStyle) = await (
    ThemeNotifier.loadSaved(),
    DesignStyleNotifier.loadSaved(),
  ).wait;
  unawaited(NativeThemeService.setNightMode(savedTheme.mode));

  runApp(
    ToastificationWrapper(
      config: const ToastificationConfig(
        themeMode: ToastificationThemeMode.followAppTheme,
        animationDuration: AppToast.defaultAnimationDuration,
        animationBuilder: AppToast.toastAnimationBuilder,
      ),
      child: ProviderScope(
        overrides: [
          themeProvider.overrideWith(() => ThemeNotifier(savedTheme)),
          designStyleProvider.overrideWith(
            () => DesignStyleNotifier(savedDesignStyle),
          ),
        ],
        child: MyApp(savedThemeMode: savedTheme.mode),
      ),
    ),
  );
}
