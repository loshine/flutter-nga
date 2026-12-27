<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/launcher/logo_dark.svg">
  <img src="images/launcher/logo.svg" width="112" alt="FNGA icon">
</picture>

# FNGA

An unofficial client for the [NGA](https://bbs.nga.cn) forum, built with Flutter

[![Google Play](https://img.shields.io/badge/Google_Play-download-414141?logo=googleplay&logoColor=white)](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga)
[![Release](https://img.shields.io/github/v/release/loshine/flutter-nga)](https://github.com/loshine/flutter-nga/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/loshine/flutter-nga/total)](https://github.com/loshine/flutter-nga/releases)
[![Flutter](https://img.shields.io/badge/dynamic/regex?url=https%3A%2F%2Fraw.githubusercontent.com%2Floshine%2Fflutter-nga%2Fmain%2F.tool-versions&search=flutter%20(%5B%5Cd.%5D%2B)&replace=%241&label=Flutter&logo=flutter&color=02569B)](https://flutter.dev)
[![License](https://img.shields.io/github/license/loshine/flutter-nga)](LICENSE)

[简体中文](README.md) | **English**

</div>

NGA (艾泽拉斯国家地理, "National Geographic of Azeroth") is a large Chinese gaming forum. The app's interface is in Simplified Chinese.

## Download

Install the Android app from [Google Play](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga), or get builds from [Releases](https://github.com/loshine/flutter-nga/releases/latest):

| Platform | Requires | How to get it |
| --- | --- | --- |
| Android | 7.0+ | [Google Play](https://play.google.com/store/apps/details?id=io.github.loshine.flutternga), or an APK: `arm64-v8a.apk` for most phones, `universal.apk` if unsure |
| macOS | 12.0+ | `macos.dmg` or `macos.zip` |
| iOS | 15.0+ | No prebuilt package; [build it yourself](#development) |
| Windows / Linux | x64 | No prebuilt package; [build it yourself](#development) |

- The macOS app is not notarized by Apple. If it is blocked on first launch, go to System Settings → Privacy & Security and click Open Anyway.
- The web version is only a build preview and does not work properly yet.
- This is the HarmonyOS branch, `feature/ohos`. There is no prebuilt package; [build it yourself](docs/ohos.md). For other platforms, use the [`main`](https://github.com/loshine/flutter-nga/tree/main) branch.

## Features

- **Browsing**: boards, sub-boards and featured topics; topic and board search; history; resume where you left off; bookmarks for individual replies
- **Post rendering**: BBCode that matches the website, including tables, albums, code blocks, dice, audio and video, and game character and deck cards
- **Posting**: the website editor's formatting buttons, a Markdown mode with preview, image, audio and file uploads, and options such as anonymous posting
- **Favorites**: favorite boards, plus multiple topic folders you can create, manage and move topics between
- **Accounts**: password or QR code login, multiple accounts, manual or automatic daily check-in
- **Messages**: reply notifications and private messages, with optional background notifications on Android
- **Blocking**: by user or keyword
- **Interface**: Material You and Apple styles, dark mode, theme colors, font size and line spacing, two-pane layout on large screens

## Development

You need [mise](https://mise.jdx.dev/installing-mise.html) and the toolchain for your target platform (DevEco Studio, Android SDK, Xcode, etc.). The Flutter version is pinned in `.tool-versions`. This branch uses the HarmonyOS build of the SDK, which you need to link first as described in the [HarmonyOS guide](docs/ohos.md) (in Chinese).

```bash
git clone -b feature/ohos https://github.com/loshine/flutter-nga.git
cd flutter-nga
mise exec -- flutter pub get
mise exec -- flutter run
```

Checks and tests:

```bash
mise exec -- dart format lib test tool
mise exec -- flutter analyze
mise exec -- flutter test
```

Builds:

```bash
mise exec -- flutter build hap --debug --no-codesign   # HarmonyOS, unsigned
mise exec -- flutter build apk                 # Android; add --split-per-abi for one APK per architecture
mise exec -- flutter build ios --no-codesign   # iOS, unsigned
mise exec -- flutter build macos               # or windows, linux
```

### Platform notes

- **Android**: starting Gradle requires Java 17+; the JBR bundled with Android Studio works. Java 21, used for the build itself, is downloaded automatically, so the first build needs a network connection. Release builds use the debug key if signing is not configured.
- **Windows**: the login window requires the WebView2 Runtime.
- **Linux**: on Ubuntu, install the build dependencies first:

  ```bash
  sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
  ```

### Tech stack

Riverpod + flutter_hooks (state management), go_router (routing), Dio (networking), Sembast (local storage), flutter_widget_from_html_core (post rendering).

### More documentation

These documents are in Chinese:

- [AGENTS.md](AGENTS.md): architecture and code conventions, with an index of per-module docs
- [docs/ohos.md](docs/ohos.md): HarmonyOS SDK, build and dependency notes
- [docs/release.md](docs/release.md): signing setup and release steps

## Contributing

Please report bugs and suggestions in [Issues](https://github.com/loshine/flutter-nga/issues). Pull requests are welcome; run the checks and tests above before submitting.

## License

[Apache License 2.0](LICENSE). Third-party licenses are listed in the app under 设置 → 关于 → 开源协议与许可 (Settings → About → Open-source licenses). [enough_convert](https://pub.dev/packages/enough_convert), used for GBK encoding, is licensed under MPL-2.0; see the [additional notice](licenses/enough_convert.txt).

This project is not affiliated with NGA.
