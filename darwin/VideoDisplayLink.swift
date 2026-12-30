import Foundation
import QuartzCore

#if os(iOS)
  import Flutter
  import UIKit
#elseif os(macOS)
  import Cocoa
  import CoreVideo
  import FlutterMacOS
#else
  #error("Unsupported platform.")
#endif

/// 获取 Flutter 宿主视图与图层，用于挂载隐藏 `AVPlayerLayer` 及驱动屏幕刷新。
@MainActor
protocol NgaVideoViewProvider: AnyObject {
  var flutterLayer: CALayer? { get }
  #if os(macOS)
    var flutterView: NSView? { get }
  #else
    var flutterViewController: UIViewController? { get }
  #endif
}

@MainActor
final class NgaDefaultVideoViewProvider: NgaVideoViewProvider {
  private weak var registrar: (any FlutterPluginRegistrar)?

  init(registrar: (any FlutterPluginRegistrar)?) {
    self.registrar = registrar
  }

  #if os(macOS)
    var flutterView: NSView? {
      registrar?.view
    }

    var flutterLayer: CALayer? {
      guard let view = registrar?.view else { return nil }
      if !view.wantsLayer {
        view.wantsLayer = true
      }
      return view.layer
    }
  #else
    var flutterViewController: UIViewController? {
      registrar?.viewController
    }

    var flutterLayer: CALayer? {
      registrar?.viewController?.view.layer
    }
  #endif
}

/// 统一的屏幕垂直同步驱动抽象（平台线程 `@MainActor`）。
@MainActor
protocol NgaVideoDisplayLink: AnyObject {
  var running: Bool { get set }
  var duration: CFTimeInterval { get }
  func invalidate()
}

@MainActor
protocol NgaVideoDisplayLinkFactory: AnyObject {
  func makeDisplayLink(
    viewProvider: NgaVideoViewProvider,
    callback: @escaping @MainActor () -> Void
  ) -> NgaVideoDisplayLink
}

@MainActor
final class NgaDefaultVideoDisplayLinkFactory: NgaVideoDisplayLinkFactory {
  func makeDisplayLink(
    viewProvider: NgaVideoViewProvider,
    callback: @escaping @MainActor () -> Void
  ) -> NgaVideoDisplayLink {
    #if os(iOS)
      return NgaCoreAnimationDisplayLink(viewProvider: viewProvider, callback: callback)
    #elseif os(macOS)
      if #available(macOS 14.0, *) {
        return NgaCoreAnimationDisplayLink(viewProvider: viewProvider, callback: callback)
      } else {
        return NgaCoreVideoDisplayLink(viewProvider: viewProvider, callback: callback)
      }
    #endif
  }
}

/// iOS 全版本及 macOS 14+ 使用 `CADisplayLink`。
@available(iOS 4.0, macOS 14.0, *)
@MainActor
final class NgaCoreAnimationDisplayLink: NgaVideoDisplayLink {
  private var displayLink: CADisplayLink?
  private var isInvalidated = false

  init(
    viewProvider: NgaVideoViewProvider,
    callback: @escaping @MainActor () -> Void
  ) {
    let target = NgaDisplayLinkTarget(callback: callback)
    let selector = #selector(NgaDisplayLinkTarget.onDisplayLink(_:))
    #if os(iOS)
      displayLink = CADisplayLink(target: target, selector: selector)
    #elseif os(macOS)
      if let view = viewProvider.flutterView {
        displayLink = view.displayLink(target: target, selector: selector)
      } else {
        displayLink = NSScreen.main?.displayLink(target: target, selector: selector)
      }
    #endif
    displayLink?.add(to: .main, forMode: .common)
    displayLink?.isPaused = true
  }

  deinit {
    displayLink?.invalidate()
    displayLink = nil
  }

  var running: Bool {
    get {
      guard !isInvalidated else { return false }
      return !(displayLink?.isPaused ?? true)
    }
    set {
      guard !isInvalidated else { return }
      displayLink?.isPaused = !newValue
    }
  }

  var duration: CFTimeInterval {
    displayLink?.duration ?? .zero
  }

  func invalidate() {
    guard !isInvalidated else { return }
    isInvalidated = true
    displayLink?.isPaused = true
    displayLink?.invalidate()
    displayLink = nil
  }
}

@available(iOS 4.0, macOS 14.0, *)
private final class NgaDisplayLinkTarget: NSObject {
  private let callback: @MainActor () -> Void

  init(callback: @escaping @MainActor () -> Void) {
    self.callback = callback
    super.init()
  }

  @objc func onDisplayLink(_ sender: CADisplayLink) {
    MainActor.assumeIsolated {
      callback()
    }
  }
}

#if os(macOS)
  /// macOS 12–13 兼容分支：使用 `CVDisplayLink` + `DispatchSourceUserDataAdd` 合并派发到主线程，
  /// 并跟踪窗口所在屏幕的 `NSScreenNumber` 显示器 ID。
  @available(macOS, deprecated: 14.0, message: "Use NgaCoreAnimationDisplayLink on macOS 14+")
  @MainActor
  final class NgaCoreVideoDisplayLink: NgaVideoDisplayLink {
    private var displayLink: CVDisplayLink?
    private let displayLinkSource: DispatchSourceUserDataAdd
    private weak var viewProvider: NgaVideoViewProvider?
    private var isInvalidated = false

    init(
      viewProvider: NgaVideoViewProvider,
      callback: @escaping @MainActor () -> Void
    ) {
      self.viewProvider = viewProvider
      let source = DispatchSource.makeUserDataAddSource(queue: .main)
      source.setEventHandler {
        autoreleasepool {
          MainActor.assumeIsolated {
            callback()
          }
        }
      }
      displayLinkSource = source
      displayLinkSource.resume()

      let sourcePointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(source).toOpaque())
      var outDisplayLink: CVDisplayLink?
      if CVDisplayLinkCreateWithActiveCGDisplays(&outDisplayLink) == kCVReturnSuccess,
        let link = outDisplayLink
      {
        CVDisplayLinkSetOutputCallback(
          link,
          { _, _, _, _, _, displayLinkContext -> CVReturn in
            guard let context = displayLinkContext else { return kCVReturnSuccess }
            let source = Unmanaged<DispatchSourceUserDataAdd>.fromOpaque(context)
              .takeUnretainedValue()
            source.add(data: 1)
            return kCVReturnSuccess
          },
          sourcePointer
        )
      }
      displayLink = outDisplayLink
    }

    deinit {
      if let link = displayLink {
        CVDisplayLinkStop(link)
      }
      displayLinkSource.cancel()
    }

    var running: Bool {
      get {
        guard !isInvalidated, let link = displayLink else { return false }
        return CVDisplayLinkIsRunning(link)
      }
      set {
        guard !isInvalidated, newValue != running, let link = displayLink else { return }
        if newValue {
          if let screen = viewProvider?.flutterView?.window?.screen,
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
              as? CGDirectDisplayID
          {
            CVDisplayLinkSetCurrentCGDisplay(link, displayID)
          }
          CVDisplayLinkStart(link)
        } else {
          CVDisplayLinkStop(link)
        }
      }
    }

    var duration: CFTimeInterval {
      guard let link = displayLink else { return .zero }
      var timestamp = CVTimeStamp()
      guard CVDisplayLinkGetCurrentTime(link, &timestamp) == kCVReturnSuccess else {
        return .zero
      }
      let timeScale = timestamp.videoTimeScale
      return timeScale == 0
        ? .zero
        : CFTimeInterval(timestamp.videoRefreshPeriod) / CFTimeInterval(timeScale)
    }

    func invalidate() {
      guard !isInvalidated else { return }
      isInvalidated = true
      if let link = displayLink {
        CVDisplayLinkStop(link)
        displayLink = nil
      }
      displayLinkSource.cancel()
    }
  }
#endif
