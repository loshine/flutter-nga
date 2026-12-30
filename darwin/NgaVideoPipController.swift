import AVFoundation
import AVKit
import Foundation

#if os(iOS)
  import Flutter
  import UIKit
#elseif os(macOS)
  import Cocoa
  import FlutterMacOS
#else
  #error("Unsupported platform.")
#endif

/// 可替换的底层系统画中画驱动抽象，便于在 iOS Simulator / macOS 单测中覆盖完整状态机。
@MainActor
protocol NgaSystemPipDriver: AnyObject {
  var isPictureInPicturePossible: Bool { get }
  var isPictureInPictureActive: Bool { get }
  var onPossibleChanged: ((Bool) -> Void)? { get set }
  var onWillStart: (() -> Void)? { get set }
  var onDidStart: (() -> Void)? { get set }
  var onFailedToStart: ((Error) -> Void)? { get set }
  var onWillStop: (() -> Void)? { get set }
  var onDidStop: (() -> Void)? { get set }
  var onRestoreRequested: ((@escaping (Bool) -> Void) -> Void)? { get set }

  func setCanStartAutomaticallyFromInline(_ enabled: Bool)
  func startPictureInPicture()
  func stopPictureInPicture()
  func invalidate()
}

@MainActor
protocol NgaSystemPipDriverFactory: AnyObject {
  func isSupported() -> Bool
  func makeDriver(playerLayer: AVPlayerLayer) -> NgaSystemPipDriver?
}

@MainActor
final class NgaAVKitPipDriver: NSObject, NgaSystemPipDriver, AVPictureInPictureControllerDelegate {
  private let controller: AVPictureInPictureController
  private var possibleObservation: NSKeyValueObservation?
  private var invalidated = false

  var onPossibleChanged: ((Bool) -> Void)?
  var onWillStart: (() -> Void)?
  var onDidStart: (() -> Void)?
  var onFailedToStart: ((Error) -> Void)?
  var onWillStop: (() -> Void)?
  var onDidStop: (() -> Void)?
  var onRestoreRequested: ((@escaping (Bool) -> Void) -> Void)?

  var isPictureInPicturePossible: Bool {
    !invalidated && controller.isPictureInPicturePossible
  }

  var isPictureInPictureActive: Bool {
    !invalidated && controller.isPictureInPictureActive
  }

  init?(playerLayer: AVPlayerLayer) {
    guard AVPictureInPictureController.isPictureInPictureSupported(),
      let pip = AVPictureInPictureController(playerLayer: playerLayer)
    else {
      return nil
    }
    self.controller = pip
    super.init()
    pip.delegate = self
    possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) {
      [weak self] observed, _ in
      Task { @MainActor [weak self] in
        guard let self, !self.invalidated else { return }
        self.onPossibleChanged?(observed.isPictureInPicturePossible)
      }
    }
  }

  func setCanStartAutomaticallyFromInline(_ enabled: Bool) {
    guard !invalidated else { return }
    #if os(iOS)
      controller.canStartPictureInPictureAutomaticallyFromInline = enabled
    #endif
  }

  func startPictureInPicture() {
    guard !invalidated else { return }
    controller.startPictureInPicture()
  }

  func stopPictureInPicture() {
    guard !invalidated else { return }
    if controller.isPictureInPictureActive {
      controller.stopPictureInPicture()
    }
  }

  func invalidate() {
    guard !invalidated else { return }
    invalidated = true
    possibleObservation?.invalidate()
    possibleObservation = nil
    #if os(iOS)
      controller.canStartPictureInPictureAutomaticallyFromInline = false
    #endif
    if controller.isPictureInPictureActive {
      controller.stopPictureInPicture()
    }
    controller.delegate = nil
    onPossibleChanged = nil
    onWillStart = nil
    onDidStart = nil
    onFailedToStart = nil
    onWillStop = nil
    onDidStop = nil
    onRestoreRequested = nil
  }

  // MARK: - AVPictureInPictureControllerDelegate

  nonisolated func pictureInPictureControllerWillStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else { return }
      self.onWillStart?()
    }
  }

  nonisolated func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else { return }
      self.onDidStart?()
    }
  }

  nonisolated func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else { return }
      self.onFailedToStart?(error)
    }
  }

  nonisolated func pictureInPictureControllerWillStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else { return }
      self.onWillStop?()
    }
  }

  nonisolated func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else { return }
      self.onDidStop?()
    }
  }

  nonisolated func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
      @escaping (Bool) -> Void
  ) {
    nonisolated(unsafe) let boxCompletion = completionHandler
    Task { @MainActor [weak self] in
      guard let self, !self.invalidated else {
        boxCompletion(false)
        return
      }
      if let handler = self.onRestoreRequested {
        handler(boxCompletion)
      } else {
        boxCompletion(true)
      }
    }
  }
}

@MainActor
final class NgaDefaultSystemPipDriverFactory: NgaSystemPipDriverFactory {
  func isSupported() -> Bool {
    AVPictureInPictureController.isPictureInPictureSupported()
  }

  func makeDriver(playerLayer: AVPlayerLayer) -> NgaSystemPipDriver? {
    NgaAVKitPipDriver(playerLayer: playerLayer)
  }
}

/// iOS / macOS 共享的系统级画中画控制器：
/// - 方法通道：`io.github.loshine.flutternga/video_pip`
/// - 事件通道：`io.github.loshine.flutternga/video_pip/events`
/// - 复用对应 `NgaVideoPlayer` 的 `AVPlayer` 与底层 `AVPlayerLayer`（零重载、继续共享分片缓存）；
/// - 预绑定 `AVPictureInPictureController` 支持 iOS 退后台自动进 PiP 与手动秒开；
/// - 正确处理 `restoreUserInterface` 异步握手、用户点 × 关闭小窗、以及播放器提前释放解绑。
@MainActor
final class NgaVideoPipController: NSObject, FlutterStreamHandler {
  nonisolated static let methodChannelName = "io.github.loshine.flutternga/video_pip"
  nonisolated static let eventChannelName = "io.github.loshine.flutternga/video_pip/events"

  private weak var messenger: (any FlutterBinaryMessenger)?
  private weak var videoPlugin: NgaVideoPlayerPlugin?
  private let driverFactory: NgaSystemPipDriverFactory
  private let possibleTimeoutSeconds: TimeInterval
  private let restoreTimeoutSeconds: TimeInterval

  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var eventSink: FlutterEventSink?
  private var pendingEventsBeforeListen: [[String: Any]] = []

  private struct DesiredAutoEnterConfig {
    let playerId: Int
    let width: Int
    let height: Int
  }

  private var boundPlayerId: Int?
  private var activeDriver: NgaSystemPipDriver?
  private var desiredAutoEnterConfig: DesiredAutoEnterConfig?
  private var isInPipMode: Bool = false
  private var isStartingPip: Bool = false
  private var pendingExitRequested: Bool = false
  private var didRequestRestore: Bool = false
  private var pendingStartPlayerId: Int?
  private var pendingStartResult: FlutterResult?
  private var pendingStartTimeoutWorkItem: DispatchWorkItem?
  private var pendingRestorePlayerId: Int?
  private var pendingRestoreCompletion: ((Bool) -> Void)?
  private var pendingRestoreTimeoutWorkItem: DispatchWorkItem?
  private var disposed = false

  init(
    messenger: (any FlutterBinaryMessenger)?,
    videoPlugin: NgaVideoPlayerPlugin?,
    driverFactory: NgaSystemPipDriverFactory? = nil,
    possibleTimeoutSeconds: TimeInterval = 1.5,
    restoreTimeoutSeconds: TimeInterval = 2.0
  ) {
    self.messenger = messenger
    self.videoPlugin = videoPlugin
    self.driverFactory = driverFactory ?? NgaDefaultSystemPipDriverFactory()
    self.possibleTimeoutSeconds = possibleTimeoutSeconds
    self.restoreTimeoutSeconds = restoreTimeoutSeconds
    super.init()
    videoPlugin?.onPlayerWillDispose = { [weak self] playerId in
      self?.handlePlayerWillDispose(playerId)
    }
    videoPlugin?.protectedPlayerIdsProvider = { [weak self] in
      self?.protectedPlayerIds ?? []
    }
  }

  /// 当前应免于实例容量/内存淘汰的播放器 ID 集合（含系统 PiP 活跃实例、启动中目标与应用内浮窗/自动进入目标）。
  var protectedPlayerIds: Set<Int> {
    var ids = Set<Int>()
    if let autoEnterId = desiredAutoEnterConfig?.playerId {
      ids.insert(autoEnterId)
    }
    if isInPipMode, let boundPlayerId {
      ids.insert(boundPlayerId)
    }
    if let pendingStartPlayerId {
      ids.insert(pendingStartPlayerId)
    }
    return ids
  }

  func register() {
    guard let messenger else { return }
    let mChannel = FlutterMethodChannel(
      name: Self.methodChannelName,
      binaryMessenger: messenger
    )
    mChannel.setMethodCallHandler { [weak self] call, result in
      MainActor.assumeIsolated {
        self?.handleMethodCall(call, result: result)
      }
    }
    methodChannel = mChannel

    let eChannel = FlutterEventChannel(
      name: Self.eventChannelName,
      binaryMessenger: messenger
    )
    eChannel.setStreamHandler(self)
    eventChannel = eChannel
  }

  func dispose() {
    guard !disposed else { return }
    disposed = true
    cancelPendingStart(success: false)
    completePendingRestoreIfNeeded(restored: false)
    desiredAutoEnterConfig = nil
    teardownBoundDriver()
    videoPlugin?.protectedPlayerIdsProvider = nil
    pendingEventsBeforeListen.removeAll()
    methodChannel?.setMethodCallHandler(nil)
    eventChannel?.setStreamHandler(nil)
    methodChannel = nil
    eventChannel = nil
    eventSink = nil
  }

  // MARK: - FlutterStreamHandler

  nonisolated func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    MainActor.assumeIsolated {
      eventSink = events
      if !pendingEventsBeforeListen.isEmpty {
        let queued = pendingEventsBeforeListen
        pendingEventsBeforeListen.removeAll()
        for event in queued {
          events(event)
        }
      }
    }
    return nil
  }

  nonisolated func onCancel(withArguments arguments: Any?) -> FlutterError? {
    MainActor.assumeIsolated {
      eventSink = nil
    }
    return nil
  }

  // MARK: - MethodChannel Routing

  func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard !disposed else {
      result(nil)
      return
    }
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "isSupported":
      result(driverFactory.isSupported())
    case "enterPip":
      let playerId = (args?["playerId"] as? NSNumber)?.intValue
      let width = (args?["width"] as? NSNumber)?.intValue ?? 16
      let height = (args?["height"] as? NSNumber)?.intValue ?? 9
      handleEnterPip(playerId: playerId, width: width, height: height, result: result)
    case "exitPip":
      handleExitPip()
      result(nil)
    case "setAutoEnterConfig":
      let enabled = (args?["enabled"] as? Bool) ?? false
      let playerId = (args?["playerId"] as? NSNumber)?.intValue
      let width = (args?["width"] as? NSNumber)?.intValue ?? 16
      let height = (args?["height"] as? NSNumber)?.intValue ?? 9
      handleSetAutoEnterConfig(
        enabled: enabled,
        playerId: playerId,
        width: width,
        height: height
      )
      result(nil)
    case "updatePlaybackState":
      if let playerId = (args?["playerId"] as? NSNumber)?.intValue,
        playerId == boundPlayerId,
        let width = (args?["width"] as? NSNumber)?.intValue,
        let height = (args?["height"] as? NSNumber)?.intValue,
        width > 0, height > 0
      {
        videoPlugin?.player(for: playerId)?.preparePlayerLayerForPip(width: width, height: height)
      }
      result(nil)
    case "completeRestore":
      let playerId = (args?["playerId"] as? NSNumber)?.intValue
      let restored = (args?["restored"] as? Bool) ?? true
      if playerId == nil || playerId == pendingRestorePlayerId {
        completePendingRestoreIfNeeded(restored: restored)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Core PiP Flow

  func handleSetAutoEnterConfig(enabled: Bool, playerId: Int?, width: Int, height: Int) {
    if enabled, let playerId {
      desiredAutoEnterConfig = DesiredAutoEnterConfig(
        playerId: playerId,
        width: width,
        height: height
      )
    } else {
      desiredAutoEnterConfig = nil
    }
    if isInPipMode {
      // 已在系统画中画中时不拆卸当前活跃驱动，记录最新期望目标待退出后立即补绑。
      activeDriver?.setCanStartAutomaticallyFromInline(
        desiredAutoEnterConfig?.playerId == boundPlayerId
      )
      return
    }
    applyDesiredAutoEnterConfigIfIdle()
  }

  private func applyDesiredAutoEnterConfigIfIdle() {
    guard !disposed, !isInPipMode, pendingStartResult == nil else { return }
    guard let config = desiredAutoEnterConfig, driverFactory.isSupported() else {
      activeDriver?.setCanStartAutomaticallyFromInline(false)
      teardownBoundDriver()
      return
    }
    if let driver = ensureBoundDriver(
      for: config.playerId,
      width: config.width,
      height: config.height
    ) {
      driver.setCanStartAutomaticallyFromInline(true)
    } else {
      if videoPlugin?.player(for: config.playerId) == nil {
        desiredAutoEnterConfig = nil
      }
      teardownBoundDriver()
    }
  }

  func handleEnterPip(
    playerId: Int?,
    width: Int,
    height: Int,
    result: @escaping FlutterResult
  ) {
    guard driverFactory.isSupported(),
      let playerId,
      let player = videoPlugin?.player(for: playerId),
      !player.disposed
    else {
      result(false)
      return
    }

    cancelPendingStart(success: false)
    pendingExitRequested = false

    player.prepareForPictureInPicture(width: width, height: height)

    guard let driver = ensureBoundDriver(for: playerId, width: width, height: height) else {
      player.setInPictureInPicture(false)
      result(false)
      return
    }

    if driver.isPictureInPictureActive {
      result(true)
      return
    }

    if driver.isPictureInPicturePossible {
      isStartingPip = true
      driver.startPictureInPicture()
      result(true)
      return
    }

    // AVPictureInPictureController 创建后 isPictureInPicturePossible 异步就绪，短时等待避免误报失败。
    pendingStartPlayerId = playerId
    pendingStartResult = result
    let timeoutItem = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        self?.cancelPendingStart(success: false)
      }
    }
    pendingStartTimeoutWorkItem = timeoutItem
    DispatchQueue.main.asyncAfter(deadline: .now() + possibleTimeoutSeconds, execute: timeoutItem)
  }

  func handleExitPip() {
    cancelPendingStart(success: false)
    if let driver = activeDriver {
      if driver.isPictureInPictureActive {
        // 用户从 App 内主动点击「收回」，视作还原回内联界面而非销毁关闭。
        pendingExitRequested = false
        didRequestRestore = true
        driver.stopPictureInPicture()
      } else if isStartingPip {
        // startPictureInPicture() 已发起但尚未回调 didStart：标记待退出，待 didStart 到达后立即收口。
        pendingExitRequested = true
      }
    }
  }

  private func ensureBoundDriver(
    for playerId: Int,
    width: Int,
    height: Int
  ) -> NgaSystemPipDriver? {
    guard let player = videoPlugin?.player(for: playerId), !player.disposed else {
      return nil
    }
    player.preparePlayerLayerForPip(width: width, height: height)
    guard let layer = player.playerLayer else {
      return nil
    }

    if boundPlayerId == playerId, let existing = activeDriver {
      return existing
    }

    teardownBoundDriver()

    guard let driver = driverFactory.makeDriver(playerLayer: layer) else {
      return nil
    }
    boundPlayerId = playerId
    activeDriver = driver

    driver.onPossibleChanged = { [weak self] possible in
      guard let self, !self.disposed, possible, self.boundPlayerId == playerId else { return }
      if self.pendingStartPlayerId == playerId, let pending = self.pendingStartResult {
        self.pendingStartTimeoutWorkItem?.cancel()
        self.pendingStartTimeoutWorkItem = nil
        self.pendingStartPlayerId = nil
        self.pendingStartResult = nil
        self.isStartingPip = true
        driver.startPictureInPicture()
        pending(true)
      }
    }

    driver.onWillStart = { [weak self] in
      guard let self, !self.disposed, self.boundPlayerId == playerId else { return }
      self.didRequestRestore = false
      self.videoPlugin?.player(for: playerId)?.setInPictureInPicture(true)
    }

    driver.onDidStart = { [weak self] in
      guard let self, !self.disposed, self.boundPlayerId == playerId else { return }
      self.isStartingPip = false
      if self.pendingExitRequested {
        self.pendingExitRequested = false
        self.isInPipMode = true
        self.didRequestRestore = true
        driver.stopPictureInPicture()
        return
      }
      self.isInPipMode = true
      self.videoPlugin?.player(for: playerId)?.setInPictureInPicture(true)
      self.emitEvent([
        "type": "pipModeChanged",
        "active": true,
        "reason": "entered",
        "playerId": playerId,
      ])
    }

    driver.onFailedToStart = { [weak self] error in
      guard let self, !self.disposed, self.boundPlayerId == playerId else { return }
      fngaPlayerLog("Darwin PiP failedToStart playerId=\(playerId) err=\(error.localizedDescription)")
      self.isStartingPip = false
      self.pendingExitRequested = false
      self.isInPipMode = false
      self.didRequestRestore = false
      self.videoPlugin?.player(for: playerId)?.setInPictureInPicture(false)
      self.emitEvent([
        "type": "pipModeChanged",
        "active": false,
        "reason": "failed",
        "playerId": playerId,
      ])
      self.applyDesiredAutoEnterConfigIfIdle()
    }

    driver.onWillStop = { [weak self] in
      guard let self, !self.disposed, self.boundPlayerId == playerId else { return }
      self.videoPlugin?.player(for: playerId)?.enableWaitingForFrame()
    }

    driver.onRestoreRequested = { [weak self] completion in
      guard let self, !self.disposed, self.boundPlayerId == playerId else {
        completion(false)
        return
      }
      self.completePendingRestoreIfNeeded(restored: false)
      self.didRequestRestore = true
      self.pendingRestorePlayerId = playerId
      self.pendingRestoreCompletion = completion
      let timeoutItem = DispatchWorkItem { [weak self] in
        MainActor.assumeIsolated {
          self?.completePendingRestoreIfNeeded(restored: true)
        }
      }
      self.pendingRestoreTimeoutWorkItem = timeoutItem
      DispatchQueue.main.asyncAfter(
        deadline: .now() + self.restoreTimeoutSeconds,
        execute: timeoutItem
      )
      self.emitEvent([
        "type": "restoreRequested",
        "playerId": playerId,
      ])
    }

    driver.onDidStop = { [weak self] in
      guard let self, !self.disposed, self.boundPlayerId == playerId else { return }
      self.completePendingRestoreIfNeeded(restored: true)
      let reason = self.didRequestRestore ? "restored" : "closed"
      self.isStartingPip = false
      self.pendingExitRequested = false
      self.isInPipMode = false
      self.didRequestRestore = false
      self.videoPlugin?.player(for: playerId)?.setInPictureInPicture(false)
      self.emitEvent([
        "type": "pipModeChanged",
        "active": false,
        "reason": reason,
        "playerId": playerId,
      ])
      self.applyDesiredAutoEnterConfigIfIdle()
    }

    return driver
  }

  private func handlePlayerWillDispose(_ playerId: Int) {
    if desiredAutoEnterConfig?.playerId == playerId {
      desiredAutoEnterConfig = nil
    }
    guard boundPlayerId == playerId else { return }
    let wasActive = isInPipMode
    cancelPendingStart(success: false)
    completePendingRestoreIfNeeded(restored: false)
    teardownBoundDriver()
    if wasActive {
      emitEvent([
        "type": "pipModeChanged",
        "active": false,
        "reason": "closed",
        "playerId": playerId,
      ])
    }
    applyDesiredAutoEnterConfigIfIdle()
  }

  private func cancelPendingStart(success: Bool) {
    let previousPendingId = pendingStartPlayerId
    pendingStartTimeoutWorkItem?.cancel()
    pendingStartTimeoutWorkItem = nil
    pendingStartPlayerId = nil
    if !success, let previousPendingId, !isInPipMode {
      videoPlugin?.player(for: previousPendingId)?.setInPictureInPicture(false)
    }
    if let pending = pendingStartResult {
      pendingStartResult = nil
      pending(success)
    }
  }

  private func completePendingRestoreIfNeeded(restored: Bool) {
    pendingRestoreTimeoutWorkItem?.cancel()
    pendingRestoreTimeoutWorkItem = nil
    pendingRestorePlayerId = nil
    if let completion = pendingRestoreCompletion {
      pendingRestoreCompletion = nil
      completion(restored)
    }
  }

  private func teardownBoundDriver() {
    if let previousId = boundPlayerId {
      videoPlugin?.player(for: previousId)?.setInPictureInPicture(false)
    }
    activeDriver?.invalidate()
    activeDriver = nil
    boundPlayerId = nil
    isStartingPip = false
    pendingExitRequested = false
    isInPipMode = false
    didRequestRestore = false
  }

  private func emitEvent(_ payload: [String: Any]) {
    if let sink = eventSink {
      sink(payload)
    } else {
      pendingEventsBeforeListen.append(payload)
      if pendingEventsBeforeListen.count > 32 {
        pendingEventsBeforeListen.removeFirst(pendingEventsBeforeListen.count - 32)
      }
    }
  }
}
