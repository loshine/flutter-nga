import CoreVideo
import Foundation

#if os(iOS)
  import Flutter
#elseif os(macOS)
  import FlutterMacOS
#else
  #error("Unsupported platform.")
#endif

/// 严格遵循 Flutter 3.50.0 `FlutterTexture.h` 线程契约的像素帧容器：
/// - 内部仅持有 `NSLock`、`latestPixelBuffer` 与 `isUnregistered`；
/// - `copyPixelBuffer()` 与 `onTextureUnregistered(_:)` 仅在 Raster 线程持锁读写，
///   严禁调用 `DispatchQueue.main.sync` 或触碰 `AVPlayer` / `AVPlayerItemVideoOutput` / `DisplayLink`；
/// - `onTextureUnregistered(_:)` 在置空缓冲与标记注销后，异步派发清理回调到 `.main`。
final class NgaVideoTexture: NSObject, FlutterTexture, @unchecked Sendable {
  private let lock = NSLock()
  private var latestPixelBuffer: CVPixelBuffer?
  private var isUnregistered: Bool = false
  private var onUnregisteredCallback: (@MainActor () -> Void)?

  init(onUnregistered: (@MainActor () -> Void)? = nil) {
    self.onUnregisteredCallback = onUnregistered
    super.init()
  }

  func setOnUnregistered(_ callback: (@MainActor () -> Void)?) {
    lock.lock()
    if !isUnregistered {
      onUnregisteredCallback = callback
    }
    lock.unlock()
  }

  /// 平台线程（`@MainActor`）写入最新解码帧；若已注销则忽略并返回 `false`。
  @discardableResult
  func updatePixelBuffer(_ buffer: CVPixelBuffer) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !isUnregistered else { return false }
    latestPixelBuffer = buffer
    return true
  }

  /// 平台线程 `dispose()` 调用：标记已注销并立即释放像素缓冲及异步回调，防止释放竞态。
  func markDisposed() {
    lock.lock()
    isUnregistered = true
    latestPixelBuffer = nil
    onUnregisteredCallback = nil
    lock.unlock()
  }

  var hasPixelBuffer: Bool {
    lock.lock()
    defer { lock.unlock() }
    return latestPixelBuffer != nil
  }

  var unregistered: Bool {
    lock.lock()
    defer { lock.unlock() }
    return isUnregistered
  }

  // MARK: - FlutterTexture (Raster Thread)

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard !isUnregistered, let buffer = latestPixelBuffer else {
      return nil
    }
    return Unmanaged.passRetained(buffer)
  }

  func onTextureUnregistered(_ texture: any FlutterTexture) {
    lock.lock()
    isUnregistered = true
    latestPixelBuffer = nil
    let callback = onUnregisteredCallback
    onUnregisteredCallback = nil
    lock.unlock()

    if let callback {
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          callback()
        }
      }
    }
  }
}
