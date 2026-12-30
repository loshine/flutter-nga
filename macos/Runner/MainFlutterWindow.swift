import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private static let fileMenuItemTag = 9000
  private static let goMenuItemTag = 9001
  private static let toggleSidebarItemTag = 9101
  private static let unifiedToolbarIdentifier = NSToolbar.Identifier("FNGAUnifiedToolbar")
  private static let editMenuTitleMap: [String: String] = [
    "Undo": "撤销",
    "Redo": "重做",
    "Cut": "剪切",
    "Copy": "拷贝",
    "Paste": "粘贴",
    "Paste and Match Style": "粘贴并匹配样式",
    "Delete": "删除",
    "Select All": "全选",
    "Find": "查找",
    "Find…": "查找…",
    "Find and Replace…": "查找和替换…",
    "Find Next": "查找下一个",
    "Find Previous": "查找上一个",
    "Use Selection for Find": "使用所选内容查找",
    "Jump to Selection": "跳到所选内容",
    "Spelling and Grammar": "拼写和语法",
    "Spelling": "拼写和语法",
    "Show Spelling and Grammar": "显示拼写和语法",
    "Check Document Now": "立即检查文稿",
    "Check Spelling While Typing": "键入时检查拼写",
    "Check Grammar With Spelling": "检查拼写和语法",
    "Correct Spelling Automatically": "自动纠正拼写",
    "Substitutions": "替换",
    "Show Substitutions": "显示替换",
    "Smart Copy/Paste": "智能拷贝/粘贴",
    "Smart Quotes": "智能引号",
    "Smart Dashes": "智能破折号",
    "Smart Links": "智能链接",
    "Data Detectors": "数据检测器",
    "Text Replacement": "文本替换",
    "Transformations": "转换",
    "Make Upper Case": "变为大写",
    "Make Lower Case": "变为小写",
    "Capitalize": "首字母大写",
    "Speech": "语音",
    "Start Speaking": "开始朗读",
    "Stop Speaking": "停止朗读",
  ]

  private struct NativeMenuState {
    var canNewPost = false
    var newPostLabel = "新建主题/回复"
    var canCloseDetail = false
    var canToggleSidebar = false
    var sidebarCollapsed = false
    var canRefresh = false
    var canPrevPage = false
    var canNextPage = false
    var canJumpPage = false
  }

  private var appleNativeChannel: FlutterMethodChannel?
  private var playerPlugin: PlayerPlugin?
  private var ngaVideoPlayerPlugin: NgaVideoPlayerPlugin?
  private var ngaVideoPipController: NgaVideoPipController?
  private var isAppleWindowStyle = false
  private var menuState = NativeMenuState()
  private weak var newPostMenuItem: NSMenuItem?
  private weak var sidebarMenuItem: NSMenuItem?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 760, height: 520)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let dynamicColorChannel = FlutterMethodChannel(
      name: "io.github.loshine.flutternga/dynamic_color",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    dynamicColorChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getAccentColor":
        guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else {
          result(nil)
          return
        }
        let r = Int((color.redComponent * 255.0).rounded()) & 0xFF
        let g = Int((color.greenComponent * 255.0).rounded()) & 0xFF
        let b = Int((color.blueComponent * 255.0).rounded()) & 0xFF
        result(Int(0xFF000000 | (r << 16) | (g << 8) | b))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let channel = FlutterMethodChannel(
      name: "io.github.loshine.flutternga/apple_native",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.appleNativeChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "isLiquidGlassSupported":
        #if compiler(>=6.2)
          if #available(macOS 26.0, *) {
            result(true)
            return
          }
        #endif
        result(false)
      case "isReduceTransparencyEnabled":
        result(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
      case "setWindowStyle":
        let args = call.arguments as? [String: Any]
        let appleStyle = args?["appleStyle"] as? Bool ?? false
        DispatchQueue.main.async {
          let inset = self?.applyWindowStyle(appleStyle: appleStyle) ?? 0
          result(inset)
        }
      case "updateMenuState":
        let args = call.arguments as? [String: Any] ?? [:]
        DispatchQueue.main.async {
          self?.applyMenuState(args)
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let center = NotificationCenter.default
    center.addObserver(
      self,
      selector: #selector(handleFullScreenChange),
      name: NSWindow.willEnterFullScreenNotification,
      object: self
    )
    center.addObserver(
      self,
      selector: #selector(handleFullScreenChange),
      name: NSWindow.didEnterFullScreenNotification,
      object: self
    )
    center.addObserver(
      self,
      selector: #selector(handleFullScreenChange),
      name: NSWindow.willExitFullScreenNotification,
      object: self
    )
    center.addObserver(
      self,
      selector: #selector(handleFullScreenChange),
      name: NSWindow.didExitFullScreenNotification,
      object: self
    )
    NSWorkspace.shared.notificationCenter.addObserver(
      self,
      selector: #selector(handleAccessibilityDisplayOptionsChange),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil
    )

    let registrar = flutterViewController.registrar(forPlugin: "MacOSLiquidGlassBridge")
    registrar.register(
      MacOSLiquidGlassViewFactory(),
      withId: "io.github.loshine.flutternga/liquid_glass_view"
    )

    playerPlugin?.dispose()
    let plugin = PlayerPlugin()
    plugin.register(with: registrar.messenger)
    playerPlugin = plugin

    let videoRegistrar = flutterViewController.registrar(forPlugin: "NgaVideoPlayerPlugin")
    ngaVideoPlayerPlugin?.dispose()
    let videoPlugin = NgaVideoPlayerPlugin(
      messenger: videoRegistrar.messenger,
      textureRegistry: videoRegistrar.textures,
      registrar: videoRegistrar
    )
    videoPlugin.register()
    ngaVideoPlayerPlugin = videoPlugin

    ngaVideoPipController?.dispose()
    let pipController = NgaVideoPipController(
      messenger: videoRegistrar.messenger,
      videoPlugin: videoPlugin
    )
    pipController.register()
    ngaVideoPipController = pipController

    super.awakeFromNib()

    DispatchQueue.main.async { [weak self] in
      self?.configureMainMenu()
    }
  }

  deinit {
    playerPlugin?.dispose()
    if let pipController = ngaVideoPipController {
      Task { @MainActor in
        pipController.dispose()
      }
    }
    if let videoPlugin = ngaVideoPlayerPlugin {
      Task { @MainActor in
        videoPlugin.dispose()
      }
    }
    NotificationCenter.default.removeObserver(self)
    NSWorkspace.shared.notificationCenter.removeObserver(self)
  }

  @objc private func handleAccessibilityDisplayOptionsChange(
    _ notification: Notification
  ) {
    appleNativeChannel?.invokeMethod(
      "onReduceTransparencyChanged",
      arguments: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    )
  }

  /// 在保留 MainMenu.xib 原生 Edit 菜单（保证 WKWebView 粘贴/复制/全选/撤销与系统自动填充菜单可用）
  /// 与原生 Window/View 菜单的基础上，按 macOS 标准顺序补齐：
  /// `FNGA → 文件 → 编辑 → 显示 → 前往 → 窗口`。
  private func configureMainMenu() {
    guard let mainMenu = NSApp.mainMenu else { return }

    // 1. 应用菜单（FNGA）
    if let appMenuItem = mainMenu.items.first, let appSubmenu = appMenuItem.submenu {
      appMenuItem.title = "FNGA"
      appSubmenu.title = "FNGA"
      for item in appSubmenu.items {
        if item.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:)) {
          item.title = "关于 FNGA"
          item.target = self
          item.action = #selector(handleMenuNavigate(_:))
          item.representedObject = "/about"
        } else if item.keyEquivalent == "," {
          item.title = "设置…"
          item.target = self
          item.action = #selector(handleMenuNavigate(_:))
          item.representedObject = "/settings"
        } else if item.submenu === NSApp.servicesMenu || item.title == "Services" {
          item.title = "服务"
          item.submenu?.title = "服务"
        } else if item.action == #selector(NSApplication.hide(_:)) {
          item.title = "隐藏 FNGA"
        } else if item.action == #selector(NSApplication.hideOtherApplications(_:)) {
          item.title = "隐藏其他"
        } else if item.action == #selector(NSApplication.unhideAllApplications(_:)) {
          item.title = "全部显示"
        } else if item.action == #selector(NSApplication.terminate(_:)) {
          item.title = "退出 FNGA"
        }
      }
    }

    // 2. 文件菜单（插在「编辑」之前）
    if mainMenu.item(withTag: Self.fileMenuItemTag) == nil {
      let fileMenu = NSMenu(title: "文件")
      let newPostItem = makeCommandItem(
        title: menuState.newPostLabel,
        keyEquivalent: "n",
        commandId: "new_post"
      )
      self.newPostMenuItem = newPostItem
      fileMenu.addItem(newPostItem)
      fileMenu.addItem(
        makeCommandItem(
          title: "关闭当前阅读栏",
          keyEquivalent: "w",
          commandId: "close_detail"
        )
      )

      let fileMenuItem = NSMenuItem(title: "文件", action: nil, keyEquivalent: "")
      fileMenuItem.tag = Self.fileMenuItemTag
      fileMenuItem.submenu = fileMenu
      mainMenu.insertItem(fileMenuItem, at: min(1, mainMenu.items.count))
    }

    // 3. 完整保留原生 Edit 菜单以保障 WKWebView 粘贴与系统自动填充；
    //    同步中文化菜单栏标题（AppKit 顶栏显示 submenu.title）及各子项，并清理 Edit→Find 的 ⌘F。
    if let editMenuItem = mainMenu.items.first(where: {
      $0.submenu?.title == "Edit" || $0.title == "Edit" || $0.title == "编辑"
    }) {
      editMenuItem.title = "编辑"
      if let editSubmenu = editMenuItem.submenu {
        editSubmenu.title = "编辑"
        clearFindShortcut(in: editSubmenu)
        localizeEditMenu(editSubmenu)
      }
    }

    // 4. 显示菜单（复用 MainMenu.xib 原生 View 菜单并前置侧边栏与刷新命令）
    if let viewMenuItem = mainMenu.items.first(where: {
      $0.submenu?.title == "View" || $0.title == "View" || $0.title == "显示"
    }), let viewSubmenu = viewMenuItem.submenu {
      viewMenuItem.title = "显示"
      viewSubmenu.title = "显示"
      if viewSubmenu.item(withTag: Self.toggleSidebarItemTag) == nil {
        let sidebarItem = makeCommandItem(
          title: menuState.sidebarCollapsed ? "显示侧边栏" : "隐藏侧边栏",
          keyEquivalent: "s",
          modifierMask: [.control, .command],
          commandId: "toggle_sidebar"
        )
        sidebarItem.tag = Self.toggleSidebarItemTag
        self.sidebarMenuItem = sidebarItem

        let refreshItem = makeCommandItem(
          title: "刷新",
          keyEquivalent: "r",
          commandId: "refresh"
        )

        viewSubmenu.insertItem(.separator(), at: 0)
        viewSubmenu.insertItem(refreshItem, at: 0)
        viewSubmenu.insertItem(sidebarItem, at: 0)
      }
      for item in viewSubmenu.items {
        if item.action == #selector(NSWindow.toggleFullScreen(_:)) {
          item.title = "进入全屏"
        }
      }
    }

    // 5. 前往菜单（插在「显示」之后、「窗口」之前）
    if mainMenu.item(withTag: Self.goMenuItemTag) == nil {
      let goMenu = NSMenu(title: "前往")
      goMenu.addItem(makeNavigateItem(title: "搜索…", keyEquivalent: "f", route: "/search"))
      goMenu.addItem(.separator())
      goMenu.addItem(makeNavigateItem(title: "帖子收藏", keyEquivalent: "1", route: "/favourite_topics"))
      goMenu.addItem(makeNavigateItem(title: "书签", keyEquivalent: "2", route: "/bookmarks"))
      goMenu.addItem(makeNavigateItem(title: "浏览历史", keyEquivalent: "3", route: "/topic_history"))
      goMenu.addItem(makeNavigateItem(title: "短消息", keyEquivalent: "4", route: "/conversations"))
      goMenu.addItem(makeNavigateItem(title: "提醒信息", keyEquivalent: "5", route: "/notifications"))
      goMenu.addItem(.separator())
      goMenu.addItem(makeCommandItem(title: "上一页", keyEquivalent: "[", commandId: "prev_page"))
      goMenu.addItem(makeCommandItem(title: "下一页", keyEquivalent: "]", commandId: "next_page"))
      goMenu.addItem(
        makeCommandItem(
          title: "跳转页码…",
          keyEquivalent: "g",
          modifierMask: [.shift, .command],
          commandId: "jump_page"
        )
      )

      let goMenuItem = NSMenuItem(title: "前往", action: nil, keyEquivalent: "")
      goMenuItem.tag = Self.goMenuItemTag
      goMenuItem.submenu = goMenu
      let windowIndex = mainMenu.items.firstIndex(where: {
        $0.submenu === NSApp.windowsMenu || $0.title == "Window" || $0.title == "窗口"
      })
      let insertIndex = windowIndex ?? min(4, mainMenu.items.count)
      mainMenu.insertItem(goMenuItem, at: insertIndex)
    }

    // 6. 窗口菜单（保留原生 systemMenu="window" 行为并中文化标题）
    if let windowMenuItem = mainMenu.items.first(where: {
      $0.submenu === NSApp.windowsMenu || $0.title == "Window" || $0.title == "窗口"
    }), let windowSubmenu = windowMenuItem.submenu {
      windowMenuItem.title = "窗口"
      windowSubmenu.title = "窗口"
      for item in windowSubmenu.items {
        if item.action == #selector(NSWindow.performMiniaturize(_:)) {
          item.title = "最小化"
        } else if item.action == #selector(NSWindow.performZoom(_:)) {
          item.title = "缩放"
        } else if item.action == #selector(NSApplication.arrangeInFront(_:)) {
          item.title = "前置全部窗口"
        }
      }
    }

    // 7. 帮助菜单（保留原生 systemMenu="help" 行为并中文化标题）
    if let helpMenuItem = mainMenu.items.first(where: {
      $0.submenu === NSApp.helpMenu || $0.submenu?.title == "Help" || $0.title == "Help" || $0.title == "帮助"
    }) {
      helpMenuItem.title = "帮助"
      helpMenuItem.submenu?.title = "帮助"
    }
  }

  private func applyMenuState(_ args: [String: Any]) {
    menuState.canNewPost = args["canNewPost"] as? Bool ?? false
    if let label = args["newPostLabel"] as? String, !label.isEmpty {
      menuState.newPostLabel = label
    } else {
      menuState.newPostLabel = "新建主题/回复"
    }
    menuState.canCloseDetail = args["canCloseDetail"] as? Bool ?? false
    menuState.canToggleSidebar = args["canToggleSidebar"] as? Bool ?? false
    menuState.sidebarCollapsed = args["sidebarCollapsed"] as? Bool ?? false
    menuState.canRefresh = args["canRefresh"] as? Bool ?? false
    menuState.canPrevPage = args["canPrevPage"] as? Bool ?? false
    menuState.canNextPage = args["canNextPage"] as? Bool ?? false
    menuState.canJumpPage = args["canJumpPage"] as? Bool ?? false

    newPostMenuItem?.title = menuState.newPostLabel
    sidebarMenuItem?.title = menuState.sidebarCollapsed ? "显示侧边栏" : "隐藏侧边栏"
  }

  override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(handleMenuNavigate(_:)) {
      return true
    }
    if menuItem.action == #selector(handleMenuCommand(_:)),
       let commandId = menuItem.representedObject as? String {
      switch commandId {
      case "new_post":
        menuItem.title = menuState.newPostLabel
        return menuState.canNewPost
      case "close_detail":
        return menuState.canCloseDetail
      case "toggle_sidebar":
        menuItem.title = menuState.sidebarCollapsed ? "显示侧边栏" : "隐藏侧边栏"
        return menuState.canToggleSidebar
      case "refresh":
        return menuState.canRefresh
      case "prev_page":
        return menuState.canPrevPage
      case "next_page":
        return menuState.canNextPage
      case "jump_page":
        return menuState.canJumpPage
      default:
        return false
      }
    }
    return super.validateMenuItem(menuItem)
  }

  private func clearFindShortcut(in menu: NSMenu) {
    for item in menu.items {
      if item.keyEquivalent == "f" && item.keyEquivalentModifierMask == [.command] {
        item.keyEquivalent = ""
      }
      if let submenu = item.submenu {
        clearFindShortcut(in: submenu)
      }
    }
  }

  /// 将 MainMenu.xib 中默认英文的 Edit 菜单及其子菜单项中文化，同时完整保留原有 Responder Action。
  private func localizeEditMenu(_ menu: NSMenu) {
    for item in menu.items {
      if let localized = Self.editMenuTitleMap[item.title] {
        item.title = localized
      }
      if let submenu = item.submenu {
        if let localizedSub = Self.editMenuTitleMap[submenu.title] {
          submenu.title = localizedSub
        }
        localizeEditMenu(submenu)
      }
    }
  }

  private func makeNavigateItem(
    title: String,
    keyEquivalent: String,
    route: String
  ) -> NSMenuItem {
    let item = NSMenuItem(
      title: title,
      action: #selector(handleMenuNavigate(_:)),
      keyEquivalent: keyEquivalent
    )
    item.target = self
    item.representedObject = route
    return item
  }

  private func makeCommandItem(
    title: String,
    keyEquivalent: String,
    modifierMask: NSEvent.ModifierFlags = [.command],
    commandId: String
  ) -> NSMenuItem {
    let item = NSMenuItem(
      title: title,
      action: #selector(handleMenuCommand(_:)),
      keyEquivalent: keyEquivalent
    )
    item.keyEquivalentModifierMask = modifierMask
    item.target = self
    item.representedObject = commandId
    return item
  }

  @objc private func handleMenuNavigate(_ sender: NSMenuItem) {
    guard let route = sender.representedObject as? String else { return }
    appleNativeChannel?.invokeMethod("onMenuNavigate", arguments: route)
  }

  @objc private func handleMenuCommand(_ sender: NSMenuItem) {
    guard let commandId = sender.representedObject as? String else { return }
    appleNativeChannel?.invokeMethod("onMenuCommand", arguments: commandId)
  }

  override func toggleFullScreen(_ sender: Any?) {
    if isAppleWindowStyle && !styleMask.contains(.fullScreen) {
      // 在 AppKit 开始全屏过渡前卸载空 NSToolbar，避免全屏空间顶部出现不透明工具栏条遮挡内容。
      detachUnifiedToolbar()
    }
    super.toggleFullScreen(sender)
  }

  @objc private func handleFullScreenChange(_ notification: Notification) {
    switch notification.name {
    case NSWindow.willEnterFullScreenNotification,
         NSWindow.didEnterFullScreenNotification:
      if isAppleWindowStyle && toolbar != nil {
        detachUnifiedToolbar()
      }
      appleNativeChannel?.invokeMethod("onTrafficLightInsetChanged", arguments: 0.0)
    case NSWindow.willExitFullScreenNotification:
      let inset = currentTrafficLightInset(isFullScreen: false)
      appleNativeChannel?.invokeMethod("onTrafficLightInsetChanged", arguments: inset)
    case NSWindow.didExitFullScreenNotification:
      if isAppleWindowStyle {
        attachUnifiedToolbar()
        layoutIfNeeded()
      }
      let inset = currentTrafficLightInset(isFullScreen: false)
      appleNativeChannel?.invokeMethod("onTrafficLightInsetChanged", arguments: inset)
    default:
      let inset = currentTrafficLightInset()
      appleNativeChannel?.invokeMethod("onTrafficLightInsetChanged", arguments: inset)
    }
  }

  /// 计算左上角红绿灯需要预留的水平安全区宽度；全屏或 Material 模式下返回 0。
  private func currentTrafficLightInset(isFullScreen: Bool? = nil) -> Double {
    let fullScreen = isFullScreen ?? styleMask.contains(.fullScreen)
    if !isAppleWindowStyle || fullScreen {
      return 0.0
    }
    if let zoomButton = standardWindowButton(.zoomButton), !zoomButton.isHidden {
      return Double(max(zoomButton.frame.maxX + 6.0, 68.0))
    }
    return 72.0
  }

  /// 窗口模式下挂载空 NSToolbar 使 .unified 样式生效，让左上角红绿灯垂直居中于 52pt 顶栏。
  private func attachUnifiedToolbar() {
    if toolbar == nil {
      let unifiedToolbar = NSToolbar(identifier: Self.unifiedToolbarIdentifier)
      unifiedToolbar.showsBaselineSeparator = false
      toolbar = unifiedToolbar
    }
    if #available(macOS 11.0, *) {
      toolbarStyle = .unified
    }
  }

  private func detachUnifiedToolbar() {
    toolbar = nil
    if #available(macOS 11.0, *) {
      toolbarStyle = .automatic
    }
  }

  /// 按当前界面风格动态切换 macOS 融合透明标题栏与常规标题栏，并返回红绿灯水平安全区宽度。
  private func applyWindowStyle(appleStyle: Bool) -> Double {
    isAppleWindowStyle = appleStyle
    if appleStyle {
      styleMask.insert(.fullSizeContentView)
      titlebarAppearsTransparent = true
      titleVisibility = .hidden
      isMovableByWindowBackground = true
      if #available(macOS 11.0, *) {
        titlebarSeparatorStyle = .none
      }
      if styleMask.contains(.fullScreen) {
        detachUnifiedToolbar()
      } else {
        attachUnifiedToolbar()
      }
      return currentTrafficLightInset()
    } else {
      detachUnifiedToolbar()
      styleMask.remove(.fullSizeContentView)
      titlebarAppearsTransparent = false
      titleVisibility = .visible
      isMovableByWindowBackground = false
      if #available(macOS 11.0, *) {
        titlebarSeparatorStyle = .automatic
      }
      return 0.0
    }
  }
}

#if compiler(>=6.2)
  @available(macOS 26.0, *)
  private final class NonInteractiveGlassEffectView: NSGlassEffectView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
#endif

private final class NonInteractiveVisualEffectView: NSVisualEffectView {
  override var mouseDownCanMoveWindow: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class MacOSLiquidGlassViewFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withViewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> NSView {
    let params = args as? [String: Any]
    let cornerRadius = (params?["cornerRadius"] as? NSNumber)?.doubleValue ?? 0
    let variant = params?["variant"] as? String ?? "regular"
    let tintValue = (params?["tintColor"] as? NSNumber)?.uint32Value
    let isDark = params?["isDark"] as? Bool ?? false

    #if compiler(>=6.2)
      if #available(macOS 26.0, *) {
        let glassView = NonInteractiveGlassEffectView(frame: .zero)
        glassView.style = variant == "clear" ? .clear : .regular
        glassView.cornerRadius = CGFloat(cornerRadius)
        if let tintValue {
          glassView.tintColor = Self.colorFromARGB(tintValue)
        }
        glassView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return glassView
      }
    #endif

    let effectView = NonInteractiveVisualEffectView(frame: .zero)
    effectView.blendingMode = .withinWindow
    effectView.state = .active
    effectView.material = switch variant {
    case "sidebar": .sidebar
    case "bar": .headerView
    default: .popover
    }
    effectView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    if cornerRadius > 0 {
      effectView.wantsLayer = true
      effectView.layer?.cornerRadius = CGFloat(cornerRadius)
      effectView.layer?.masksToBounds = true
    }
    return effectView
  }

  private static func colorFromARGB(_ argb: UInt32) -> NSColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
  }
}
