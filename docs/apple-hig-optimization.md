# Apple HIG (iOS / iPadOS / macOS) UI/UX 优化方案与推进清单

> 基于项目当前代码现状（Flutter 3.50 / `cupertino_ui` + `AppDesignStyle.apple` + iOS/macOS 原生桥接），对照 Apple Human Interface Guidelines（见 `.agents/skills/apple-design/`）梳理出的优化项与分步落地计划。每完成一项提交一个独立 commit。

## 零侵入 Material 3 Expressive 边界守则

本次优化面向 iOS / iPadOS / macOS 体验提升，必须保证 `AppDesignStyle.material`（Material 3 Expressive）**零回归、零视觉侵入**：

1. **主题边界**：所有字阶、输入框、圆角、分割线与语义色调整仅作用于 `ThemeBuilder.applyDesignStyle(isAppleStyle: true)` 与 `buildCupertinoTheme()`，不改动 `buildTheme()` 基础层与 `!isAppleStyle` 分支。
2. **组件边界**：所有布局与交互改动限定在 `lib/ui/widget/adaptive/`、`lib/ui/page/home/apple_workspace_shell.dart`、`ios/Runner/`、`macos/Runner/` 或显式 `if (context.isAppleStyle)` / `if (context.isMacDesktopAppleStyle)` 条件内；不改动 `M3SegmentedCard*`、`M3Expressive*` 及 Material 导航栏 / `AppBar` 行为。
3. **回归锁死**：关键改造同步补充 `AppDesignStyle.material` 与 `AppDesignStyle.apple` 双分支 Widget 测试，确保 Material 端表现与改造前完全一致。

## 推进清单

### P0：无障碍底线与核心规范修正

- [x] **P0-1 接入系统「降低透明度（Reduce Transparency）」与修正原生 `isInteractive` 玻璃交互**
  - *依据*：`liquid-glass.md › Review checklist`（第 5 项）、`code-audit.md › Liquid Glass in code`、`liquid-glass.md › Which variant`。
  - 在 `ios/Runner/AppDelegate.swift`（`UIAccessibility.isReduceTransparencyEnabled` + `reduceTransparencyStatusDidChangeNotification`）与 `macos/Runner/MainFlutterWindow.swift`（`NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency` + `accessibilityDisplayOptionsDidChangeNotification`）通过 `apple_native` 通道查询并实时推送系统降低透明度状态。
  - 在 `AppleNativeService`、`DesignStyleNotifier` 与 `AppDesignStyleScope` 透传 `reduceTransparency`；`LiquidGlassSurface` 在开启降低透明度时回退为清晰不透明表面（保持 0.5pt 细描边，高对比度模式保留 1.0pt 高对比边框）。
  - 清理 `_AppleFloatingTabBar` 传入底层 `IgnorePointer` + `isUserInteractionEnabled = false` 原生玻璃视图的无效 `interactive: true` 配置，避免行为与参数预期不一致。

- [x] **P0-2 补齐 iOS / iPadOS 44×44 pt 触控目标、iPad 侧边栏分级与 Dynamic Type 大字号防溢出**
  - *依据*：`accessibility.md › Mobility`（iOS/iPadOS 默认 44×44 pt、macOS 默认 28×28 pt）、`typography.md › Ensuring legibility`（iOS/iPadOS 默认 17 pt、macOS 默认 13 pt）、`typography.md › Conveying hierarchy`。
  - 将 `AppTopBar` 中 iOS 返回按钮 `minimumSize`（现 `34×34`）与 `AppScaffold` 顶栏文字主操作 `minimumSize`（现 `44×36`）统一提升至 `Size(44, 44)`。
  - `TopicDetailPage` 的阅读恢复提示条关闭按钮仅在 `isMacDesktopAppleStyle` 下保持 `32×32`，iOS / iPadOS 保持 `44×44`。
  - `AppleWorkspaceShell` 区分 iPadOS 触控侧边栏（`!isMacDesktopAppleStyle`）与 macOS 桌面侧边栏：iPadOS 侧边栏行最小高度 `44 pt`、字号 `15–17 pt`、搜索框高度 `44 pt`；macOS 保持 `13 pt` 与紧凑密度。
  - `_AppleTabBarButton` 标签增加 `maxLines: 1`、`overflow: TextOverflow.ellipsis`，并对底部 Tab 栏局部应用 `MediaQuery.withClampedTextScaling(maxScaleFactor: 1.35)`，防止 AX3–AX5 超大辅助字体撑破悬浮胶囊（正文内容仍完整响应系统缩放）。

### P1：平台导航直觉、光学层次与主题完整性

- [x] **P1-1 修正 iOS 底部 TabBar 交互与视觉一致性，优化一级页标题**
  - *依据*：`tab-bars.md › Best practices`、`toolbars.md › Titles`、`toolbars.md › Phone (iOS)`。
  - 修复 `HomePage._buildDestinations` 中「收藏」「消息」的 `filled: !isApple`，使 Apple 底部 4 个 Tab 选中态全部统一使用实心符号（`filled: true`）。
  - Apple 移动端改为**单击已选中 Tab 立即回顶**（与 iOS 原生习惯一致），并使用懒加载保活 `IndexedStack` 保留各 Tab 滚动位置与状态，移除 Apple 分支切 Tab 时的 Material 垂直滑入（`SlideTransition`）动画。
  - Apple 端首页第 0 个 Tab 标题由应用名 `FNGA` 改为「版块」；经评估，前 3 个一级页（版块 / 收藏 / 消息）顶部紧接二级标签/分段栏并嵌套 `EasyRefresh`，保留统一的内联居中标题避免三层堆叠与下拉刷新冲突。

- [x] **P1-2 `AppTopBar` 滚动内容穿透（`extendBodyBehindAppBar`）与 Scroll Edge 过渡**
  - *依据*：`layout.md › Visual hierarchy`、`liquid-glass.md › Where the material belongs`、`toolbars.md › Best practices`。
  - 为 `AppScaffold` Apple 分支补齐渐进式 `extendBodyBehindAppBar` 支持（通过 `MediaQuery.padding.top` 向滚动列表安全注入顶栏高度，避免遮挡首行），让核心列表页（首页、版块帖子流、帖子详情、收藏/历史/消息/设置）的内容真正从液态玻璃顶栏下方滚过。
  - 列表位于顶部静止态时隐藏 `AppTopBar` 底部 0.5pt 硬边框，内容滚动经过顶栏下方时柔和淡入顶栏边界（Scroll Edge 效果），消除「有模糊开销却无透出效果」的问题。

- [x] **P1-3 补齐 macOS 原生菜单栏命令体系并统一桌面快捷键**
  - *依据*：`toolbars.md › Desktop (macOS)`、`the-menu-bar.md › Anatomy / Best practices / View menu / App-specific menus / Window menu`。
  - 在 `macos/Runner/MainFlutterWindow.swift` 与 `AppleNativeService` 中按 macOS 标准菜单顺序补齐 `FNGA → 文件 → 编辑 → 显示 → 前往 → 窗口`：
    - `文件`：新建主题/回复（`⌘N`）、关闭当前阅读栏（`⌘W`）；
    - `编辑`：继续完整保留原生 Edit 菜单以保障 WKWebView 粘贴与系统自动填充；
    - `显示`：动态切换标题的「隐藏/显示侧边栏（`⌃⌘S`）」、刷新当前视图（`⌘R`）、进入/退出全屏（`⌃⌘F`）；
    - `前往`：搜索（统一以 `⌘F` 为主展示，保留 `⌘K` 兼容）、帖子收藏 / 书签 / 浏览历史 / 短消息 / 提醒信息（`⌘1`–`⌘5`）、上一页（`⌘[`）、下一页（`⌘]`）、跳转页码（`⇧⌘G`）；
    - `窗口`：最小化、缩放、前置全部窗口。
  - 根据当前上下文同步菜单项可用状态：不可执行时置灰（disabled）而非隐藏。

- [x] **P1-4 完善 Apple 主题层（输入框、分平台字阶、语义色），收口残留 `AlertDialog` 与长文玻璃弹窗**
  - *依据*：`typography.md › Specifications`、`color.md › System colors`、`liquid-glass.md › Review checklist`（第 1–3 项）。
  - 在 `ThemeBuilder.applyDesignStyle(isAppleStyle: true)` 显式配置 Apple 风格 `inputDecorationTheme`（圆角 `isMacDesktop ? 8 : 10`、0.5pt 柔和细边框与浅填充、聚焦态 1.5pt 主色焦点环），消除继承自基础主题的 4dp 方角 Material 输入框。
  - 在 Apple 分支补齐按平台分级的 `textTheme`（iOS/iPadOS 对齐 17/15/13 pt、macOS 对齐 13/12/11 pt），同步调整 `M3SettingsTile` 在 macOS 使用 `13 pt`、iOS 使用 `16–17 pt`；在真实 Apple 平台优先解析 `CupertinoColors` 动态语义色，非 Apple 平台手动切 Apple 风格时保留色值兜底。
  - 将 `BaseUrlSelectionDialog` 与 `UserAgentSelectionDialog` 独立弹窗路径中的裸 `AlertDialog` 收口至 `M3SelectionDialogFrame` / `M3Dialog`。
  - `ReplyDetailDialog` 等长文富文本预览弹窗在 Apple 端改用高不透明度原生 Sheet 表面（`surface` + 0.5pt 描边 + 柔和阴影），避免内容密集型阅读窗叠加 `LiquidGlassSurface` 影响对比度。

### P2：跨端交互精雕与原生资产补齐

- [x] **P2-1 对齐 iOS Sheet 顶栏动作布局、iPadOS 锚定菜单与 ActionSheet 排序**
  - *依据*：`sheets.md › Mobile (iOS, iPadOS)`、`action-sheets.md › Best practices`。
  - 表单与页码跳转类 iOS Sheet（如 `TopicPageSelectDialog`）改为顶栏 Leading「取消」+ Trailing 强调态「跳转/确认」按钮，纯单选列表 Sheet 用右上角标准关闭按钮替代底部右对齐「关闭」行，并保持下滑关闭手势。
  - `showAppActionMenu` 在 iPad 宽屏（`width >= 600`）且存在 `globalPosition` 锚点时改用锚定位置弹出菜单，避免全宽底部 `CupertinoActionSheet` 远离操作点；iPhone 端 `CupertinoActionSheet` 将 destructive 操作置于顶部醒目位置。

- [x] **P2-2 改善 macOS 楼层操作键盘/触控可达性、侧边栏响应与去重冗余入口**
  - *依据*：`pointing-devices.md › Touch support for hidden controls`、`accessibility.md › Speech`、`sidebars.md › Desktop (macOS)`、`layout.md › Desktop (macOS)`、`toolbars.md › Best practices`。
  - `TopicReplyItemWidget` 的 macOS 楼层快捷操作保留悬停淡入视觉，同时在楼层获得键盘焦点或轻触楼层头部空白区时短暂显露，保证全键盘导航与 Mac 触控/Sidecar 同样可达。
  - `AppleWorkspaceShell` 侧边栏：在窄窗口（如宽度 `< 920 pt`）时自动收起侧边栏释放阅读区（保留顶部展开按钮并尊重用户手动展开）；在侧边栏展开时隐藏 `全部版块` 中栏顶栏重复的「高级搜索」图标；收拢侧边栏底部的关键入口（设置以菜单栏 `⌘,` 为主，签到与账号操作移至不易被窗口底边裁切的位置）。

- [x] **P2-3 macOS 设置面板状态记忆、动态标题与设置图标配色克制化**
  - *依据*：`settings.md › Desktop (macOS)`、`color.md › Liquid Glass color`。
  - 将 `SettingsPage` 的 `selectedPane` 提升为轻量内存级 Riverpod 状态，记住上次查看的分栏；在 macOS 嵌入设置窗顶栏随当前选中面板动态更新标题（如「设置 — 界面设置」）。
  - 优化 `M3SettingsTile` 在 Apple 端的图标着色策略：按功能分组使用克制的语义色调或中性图标，避免满屏统一主题色块稀释主操作焦点。

- [x] **P2-4 重构 Apple 搜索页历史记录列表与 iOS 搜索顶栏动作**
  - *依据*：`cross-platform.md › Conventions to check`、`designing-for-ios.md › Best practices`。
  - `SearchPage` 在 Apple 端将搜索历史由 Material `InputChip` 替换为 Inset Grouped 列表行（时钟图标 + 关键词 + 行尾轻删），贴合 Safari / App Store / Spotlight 交互直觉。
  - iOS 搜索页顶栏右侧将冗余「搜索」文字按钮改为标准「取消」关闭动作（由键盘搜索键提交查询）。

- [x] **P2-5 补齐 iOS / macOS App Icon 深色、着色与分层变体**
  - *依据*：`app-icons.md › Icon formats / Appearances`。
  - 基于现有单一爪印 SVG 与 `tool/generate_launcher_icons.dart`，将 `ios/Runner/Assets.xcassets/AppIcon.appiconset/` 升级为 Xcode 16+ 单尺寸 1024×1024 通用图标，补齐 Default / Dark（暖炭深底 + 暖奶油色爪印）/ Tinted（纯灰度高对比）三套无 Alpha 变体并清理 14 个冗余旧尺寸 PNG；macOS 经 `actool` 验证 `AppIcon.appiconset` 不支持 `luminosity` 变体，且 CI 当前使用 `macos-latest`，保留兼容 macOS 12+ 的 HIG 超椭圆位图图标（macOS 26 自动完成前后景分层与深色/着色适配）。

## 收尾验证与实机复测清单

以下项目无法仅靠源码静态审查确认，需在每阶段落地后补充验证：

- [x] **自动化测试**：执行 `mise exec -- dart format lib test tool`、`mise exec -- flutter analyze` 与 `mise exec -- flutter test`，新增测试覆盖 `AppDesignStyle.material` 与 `AppDesignStyle.apple`（iPhone / iPad / macOS）关键分支，确认 Material 3 Expressive 行为零变化。
- [x] **iOS / iPadOS 实机与模拟器**：已在 `iPhone 18 Pro` 与 `iPad Pro 13-inch (M5)`（iOS 27.2 / Xcode Device Hub）验证 AX5 超大辅助字体、降低透明度、增强对比度、减弱动态效果、亮暗液态玻璃实时回退、编译后 `Assets.car` 三套 1024×1024 图标变体，以及 iPad 宽屏锚定菜单、三栏工作区与窗口动态缩窄至紧凑底栏形态。
- [ ] **macOS 实机**：验证全屏进出红绿灯对齐、窄窗口侧边栏自动收起、全键盘访问（Full Keyboard Access）菜单与楼层操作、iPad Sidecar 触控操作，以及当前 `FLTEnableImpeller=false` 下液态玻璃与滚动列表帧率表现。
