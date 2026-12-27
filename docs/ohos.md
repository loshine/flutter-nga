# 鸿蒙适配

本文只适用于 `feature/ohos` 分支。

## SDK

使用 [CPF-Flutter/flutter_flutter](https://gitcode.com/CPF-Flutter/flutter_flutter) 的 `3.50.0+ohos-0.0.1-pre`，mise 无法直接安装，需要克隆后挂载：

```bash
git clone --depth 1 --branch 3.50.0+ohos-0.0.1-pre https://gitcode.com/CPF-Flutter/flutter_flutter.git ~/.local/share/flutter-sdks/3.50.0+ohos-0.0.1-pre
mise link flutter@3.50.0+ohos-0.0.1-pre ~/.local/share/flutter-sdks/3.50.0+ohos-0.0.1-pre
```

拉取依赖时设置 `GIT_LFS_SKIP_SMUDGE=1`，跳过插件示例的 LFS 资源。升级 SDK 时同步修改 `.tool-versions` 和本文。

## 构建

需要 DevEco Studio。先设置环境变量（macOS 默认安装路径）：

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export HOS_SDK_HOME="$DEVECO_SDK_HOME"
export PATH="/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:$PATH"
```

```bash
mise exec -- flutter build hap --debug --no-codesign   # 未签名
mise exec -- flutter build hap --release               # 需配置本地签名（见下）
```

- 签名配置不写入 `ohos/build-profile.json5`。复制 `ohos/.sign/sign-config.example.json5` 为 `ohos/.sign/sign-config.json5` 并填入签名材料（也可在 DevEco Studio 自动签名后把 `signingConfigs` 挪入该文件），`ohos/hvigorfile.ts` 会在构建时自动加载，同时被 `flutter_tools` 识别。`ohos/.sign/sign-config.json5` 已被 Git 忽略。
- `ohos/build-profile.json5` 不写 `compileSdkVersion`，使用 DevEco Studio 内置 SDK。
- 只跑宿主测试、没有安装 DevEco Studio 时，执行 `flutter config --no-enable-ohos`，CI 也是这样做的。

## 依赖

- 插件来自 `CPF-Flutter` 的 GitCode 仓库，`flutter_packages` 内的统一用 `oh-3.47.7-dev` 分支。
- 鸿蒙版 `audioplayers` 用到了仓库内新增、但没有升版本号的平台接口，因此 `audioplayers_platform_interface` 也要覆盖为同一仓库，否则编译失败。
- `material_ui`、`cupertino_ui`、`easy_refresh`、`chewie` 使用 [`third_party/`](../third_party/README.md) 的补丁副本。新增依赖后若报 `TargetPlatform` 的 `switch` 不完整，也用同样的方式处理。
- 没有鸿蒙实现的插件：`gal`、`wakelock_plus`、`desktop_webview_window`、`flutter_native_splash`。调用前先判断平台。

## Dart 代码

- 判断鸿蒙统一用 `Platform.operatingSystem == 'ohos'`（可能在 Web 运行时加 `!kIsWeb`）。不要用 `Platform.isOhos`：宿主 `flutter_tester` 的预编译 dill 没有该 getter，单测会抛 `NoSuchMethodError`。
- `lib/`、`test/` 里也不要引用 `TargetPlatform.ohos`，避免与 `main` 的代码分叉。
- 保存图片走 `lib/plugins/gallery_saver.dart` → `FlutterGallerySaverPlugin.ets`，由系统弹窗让用户确认。不要改回 `applyChanges()` 直接写相册：它需要普通应用申请不到的 `WRITE_IMAGEVIDEO` 权限，缺少时只报 `14000011`。
- 登录页默认使用 `webview_flutter`，AppBar 另有「原生登录」入口，走 `lib/plugins/login.dart` → `FlutterLoginPlugin.ets`，回传的 JSON 与网页登录一致。
- 引擎在系统字体粗细大于 1 时会开启 `boldText`，把全部文字变成粗体。`EntryAbility.ets` 在启动和系统配置变化后将其关闭，升级 SDK 后需确认是否仍有必要。
