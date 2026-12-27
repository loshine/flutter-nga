<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/launcher/logo_dark.svg">
  <img src="images/launcher/logo.svg" width="112" alt="FNGA 图标">
</picture>

# FNGA

使用 Flutter 开发的 [NGA](https://bbs.nga.cn)（艾泽拉斯国家地理）论坛第三方客户端

[![Google Play](https://img.shields.io/badge/Google_Play-%E4%B8%8B%E8%BD%BD-414141?logo=googleplay&logoColor=white)](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga)
[![Release](https://img.shields.io/github/v/release/loshine/flutter-nga)](https://github.com/loshine/flutter-nga/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/loshine/flutter-nga/total)](https://github.com/loshine/flutter-nga/releases)
[![Flutter](https://img.shields.io/badge/dynamic/regex?url=https%3A%2F%2Fraw.githubusercontent.com%2Floshine%2Fflutter-nga%2Fmain%2F.tool-versions&search=flutter%20(%5B%5Cd.%5D%2B)&replace=%241&label=Flutter&logo=flutter&color=02569B)](https://flutter.dev)
[![License](https://img.shields.io/github/license/loshine/flutter-nga)](LICENSE)

**简体中文** | [English](README.en.md)

</div>

## 下载

Android 版可从 [Google Play](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga) 安装，各平台安装包在 [Releases](https://github.com/loshine/flutter-nga/releases/latest) 页面：

| 平台 | 系统要求 | 获取方式 |
| --- | --- | --- |
| Android | 7.0+ | [Google Play](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga)，或下载 APK：多数手机选 `arm64-v8a.apk`，不确定就选 `universal.apk` |
| macOS | 12.0+ | `macos.dmg` 或 `macos.zip` |
| iOS | 15.0+ | 暂无安装包，需[自行构建](#开发) |
| Windows / Linux | x64 | 暂无安装包，需[自行构建](#开发) |

- macOS 版没有经过 Apple 公证，首次打开被拦截时，到「系统设置 → 隐私与安全性」中点「仍要打开」。
- Web 版目前只有构建预览，还不能正常使用。
- 当前是鸿蒙（HarmonyOS）适配分支 `feature/ohos`，暂无安装包，需[自行构建](docs/ohos.md)。其他平台请使用 [`main`](https://github.com/loshine/flutter-nga/tree/main) 分支。

## 功能

- **浏览**：版块、子版块与精华区，主题与版块搜索，浏览历史，断点续读，楼层书签
- **正文显示**：对齐网页版的 BBCode，包括表格、相册、代码块、骰子、音视频，以及游戏人物与卡组卡片
- **发帖**：网页版编辑器的格式按钮，Markdown 模式与预览，图片、音频和附件上传，匿名等发帖选项
- **收藏**：版块收藏，多个帖子收藏夹的新建、移动与管理
- **账号**：密码或扫码登录，多账号切换，手动或自动签到
- **消息**：回复提醒与短消息，Android 可开启后台通知
- **屏蔽**：按用户或关键词屏蔽
- **界面**：Material You 与 Apple 两种风格，深色模式，主题色，字号与行距，大屏双栏布局

## 开发

需要 [mise](https://mise.jdx.dev/installing-mise.html)，以及目标平台的工具链（DevEco Studio、Android SDK、Xcode 等）。Flutter 版本由 `.tool-versions` 固定，本分支使用鸿蒙版 SDK，需先按[鸿蒙适配文档](docs/ohos.md)挂载。

```bash
git clone -b feature/ohos https://github.com/loshine/flutter-nga.git
cd flutter-nga
mise exec -- flutter pub get
mise exec -- flutter run
```

检查与测试：

```bash
mise exec -- dart format lib test tool
mise exec -- flutter analyze
mise exec -- flutter test
```

构建：

```bash
mise exec -- flutter build hap --debug --no-codesign   # 鸿蒙，未签名
mise exec -- flutter build apk                 # Android，加 --split-per-abi 按架构拆分
mise exec -- flutter build ios --no-codesign   # iOS，未签名
mise exec -- flutter build macos               # 或 windows、linux
```

### 平台说明

- **Android**：启动 Gradle 需要 Java 17+，可用 Android Studio 自带的 JBR。构建用的 Java 21 会自动下载，首次构建需要联网。没有配置签名时，Release 包使用 debug 签名。
- **Windows**：登录窗口需要 WebView2 Runtime。
- **Linux**：Ubuntu 上先安装构建依赖：

  ```bash
  sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
  ```

### 技术栈

Riverpod + flutter_hooks（状态管理）、go_router（路由）、Dio（网络）、Sembast（本地存储）、flutter_widget_from_html_core（正文渲染）。

### 更多文档

- [AGENTS.md](AGENTS.md)：架构与代码约定，附各模块专题文档的索引
- [docs/ohos.md](docs/ohos.md)：鸿蒙 SDK、构建与依赖说明
- [docs/release.md](docs/release.md)：签名配置与发版步骤

## 参与贡献

问题和建议请提 [Issue](https://github.com/loshine/flutter-nga/issues)，也欢迎提交 PR。提交前请先运行上面的检查与测试。

## 许可

[Apache License 2.0](LICENSE)。第三方依赖的许可见应用内「设置 → 关于 → 开源协议与许可」，其中 GBK 编解码使用的 [enough_convert](https://pub.dev/packages/enough_convert) 为 MPL-2.0，见[补充说明](licenses/enough_convert.txt)。

本项目与 NGA 官方无关。
