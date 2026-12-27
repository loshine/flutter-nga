# AGENTS.md

Flutter 开发的 NGA（艾泽拉斯国家地理）论坛客户端。默认分支 `main`；当前是鸿蒙适配分支 `feature/ohos`，比 `main` 多出 `ohos/`、`third_party/`、原生登录与相册插件，并改用鸿蒙版 Flutter SDK 和插件，见 [docs/ohos.md](docs/ohos.md)。

## 常用命令

Flutter SDK 由 [mise](https://mise.jdx.dev) 按 `.tool-versions` 选择，所有命令都加 `mise exec --`。鸿蒙版 SDK 不能用 `mise install` 安装，需先按 [docs/ohos.md](docs/ohos.md) 克隆并 `mise link`：

```bash
mise exec -- flutter pub get
mise exec -- flutter run
mise exec -- flutter build apk
mise exec -- flutter build hap --debug --no-codesign         # 未签名 HAP，需 DevEco Studio
mise exec -- dart format lib test tool
mise exec -- flutter analyze
mise exec -- flutter test                                    # 全部测试
mise exec -- flutter test test/utils/json_cast_test.dart     # 单个文件
mise exec -- flutter test --name "Substring test"            # 按名称匹配
```

提交前格式化，并保持 analyze 0 条问题（info 也会让 CI 失败）、测试通过。新增存放 Dart 源码的目录时，同步加入 `.github/workflows/check.yml` 的格式检查路径。各平台的构建说明见 [README](README.md)，签名和发版见 [docs/release.md](docs/release.md)。README 有中英两版，改动时同步更新 `README.en.md`。

## 专题文档

改动对应模块前先读，里面是与网页版的差异、服务端的特殊行为和踩过的坑：

| 改动范围 | 文档 |
| --- | --- |
| 收藏夹、签到、未读消息与后台通知、`topic_misc`、图床域名 | [docs/nga-api.md](docs/nga-api.md) |
| `lib/utils/parser/`，BBCode 标签 | [docs/content-parser.md](docs/content-parser.md) |
| `NgaHtml`、图文环绕、表格、代码块、相册、签名 | [docs/html-rendering.md](docs/html-rendering.md) |
| 游戏人物卡片、卡组 | [docs/game-cards.md](docs/game-cards.md) |
| 发帖编辑器、发帖选项、Markdown 转换 | [docs/publish-editor.md](docs/publish-editor.md) |
| `ohos/`、`third_party/`、鸿蒙 SDK 与插件依赖 | [docs/ohos.md](docs/ohos.md) |

新增的实现细节写在代码注释或专题文档里，本文件只放跨模块的约定。

## 架构

### 数据与网络

- `Data()`（`lib/data/data.dart`）是全局数据入口，持有 Dio、Sembast 和所有 Repository（由 `data_repositories.dart` 装配）。访问前必须 `await Data().init()`，否则抛 `StateError`。
- Dio 拦截器（`lib/data/core/nga_dio_configurator.dart`）负责注入 Cookie、把 GBK 解码为字符串、解包 JSON 的 `data` 字段，并把服务端错误转为 `DioException`，调用方不要重复处理。
- 域名用 `Data().baseUrl` / `Data().domain` 动态获取，不要写死。图床地址用 `nga_domains.dart` 的常量，新增图片入口时要经过 `normalizeNgaImageUrl()`。
- 本地设置用 `AppPreferences.instance()`，不要用 `SharedPreferences.getInstance()`。新增 key 必须加入 `PrefsKeys.all`，否则读写抛 `ArgumentError`；迁移完成标记 `flutter_nga_legacy_prefs_migrated` 不能改名。账号数据在 Sembast 的 `users` store。
- 测试用 `test/test_utils/preferences.dart` 的 `setUpTestPreferences()` 准备内存存储。

### 帖子内容

`NgaContentParser.parse()` 把 BBCode 转为 HTML，再由 `NgaHtml` 渲染。标签规则以 NGA 网页版 JS 为准，对照用例在 `test/utils/parser/web_parity_test.dart`。

新增标签时检查：

1. 解析器输出的自定义标签在 `NgaHtmlWidgetFactory.parse()` 注册，块级标签还要加入 `float_groups.dart` 的 `ngaBlockTags`。
2. 影响输出的新参数加入解析缓存的 key。
3. `markdown_to_bbcode.dart` 的受保护标签表同步更新。
4. 正文不可信，正则不能每个开始标签都扫到正文末尾，也不要以 `\s*` 开头。
5. 内容可能放在表格里，此时组件不能用 `LayoutBuilder` / `GridView` / `AnimatedSize`，原因见 [html-rendering.md](docs/html-rendering.md)。

### 状态管理

- Riverpod 3.x + flutter_hooks，用 `Notifier` / `NotifierProvider` 和少量 `FutureProvider`，不使用 legacy 的 `StateProvider`。页面优先 `HookConsumerWidget` / `ConsumerWidget`。
- 按用户区分的数据用以 uid 为参数的 family provider，避免串用旧缓存；切换登录账号后调用相关 Notifier 的 `onAccountChanged()`。

### 路由

- 基于 go_router，`Routes`（`lib/utils/route.dart`）定义路由常量（SCREAMING_SNAKE_CASE）和 `navigateTo()` / `navigateToWithParams()` / `pop()`。
- 帖子内链接走 `Routes.onLinkTap()`，由 `lib/utils/linkroute/` 的 `LinkRoute` 子类匹配站内链接，未匹配的用 url_launcher 打开。

## 代码风格

- Material / Cupertino 组件从 `package:material_ui/material_ui.dart`、`package:cupertino_ui/cupertino_ui.dart` 导入，不要用 `package:flutter/material.dart` 或 `MaterialUiCompatibilityBridge`。
- 导入顺序：`dart:` → 第三方包（含 `material_ui`）→ `package:flutter_nga/`。
- 不用 `// ignore` 压制 lint；`State` 子类私有时，`createState()` 返回类型写 `State<Xxx>`。
- 路由常量、通知类型、主题掩码、设置枚举值沿用 SCREAMING_SNAKE_CASE。
- Provider 命名：小驼峰 + `Provider` 后缀。
- Repository：抽象类定义接口，实现类 `XxxDataRepository`，通过 `Data()` 访问。
- Entity：`factory fromJson()` + `toJson()`，字段 `final`；服务端字段类型不稳定时用 `utils/json_cast.dart` 转换。

## 平台工程

以下配置看似多余，不要删除：

- `android/gradle.properties` 的 `android.newDsl=false`：当前 Flutter 版本需要。
- `android/settings.gradle.kts` 的 `org.jetbrains.kotlin.android` 声明：app 用 AGP 内置 Kotlin、不 apply 该插件，但声明用于锁定 KGP 版本。
- `AndroidManifest.xml` 的 `flutterEmbedding=2`：Flutter 工具据此识别 v2 embedding。
- `macos/Runner/Info.plist` 的 `FLTEnableImpeller=false`：规避拖动、缩放窗口时的崩溃（`flutter/flutter#185394`），升级到包含 `#192522` 的 Flutter 版本后可移除。

其他：

- Release 的 R8 混淆由 Flutter Gradle 插件开启，工程没有 `proguard-rules.pro`。新增需要反射 / JNI 按名访问的原生代码时再创建 `android/app/proguard-rules.pro`（会自动引用），并在设备上实测 release 包。
- iOS 最低 15.0，插件依赖由 Swift Package Manager 管理，生成的 `ios/Flutter/ephemeral/` 不入库。
- iOS 原生测试在 `ios/RunnerTests/`：先 `mise exec -- flutter build ios --simulator --debug`，再 `xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,name=<机型>'`。
