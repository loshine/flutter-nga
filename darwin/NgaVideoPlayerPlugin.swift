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

/// Darwin（iOS / macOS）自建原生视频播放器插件：
/// - 独立通道 `io.github.loshine.flutternga/video_player` 与 `io.github.loshine.flutternga/video_player/events`；
/// - 两阶段创建协议（`create` -> `prepare`），`init` 清理全量旧实例，支持实例硬上限（默认 6）与低内存淘汰；
/// - 严格遵守 `EventChannel` 只发送普通字典（绝不发 `FlutterError`），每个 `FlutterResult` 恰好回调一次。
@MainActor
final class NgaVideoPlayerPlugin: NSObject, FlutterStreamHandler {
  nonisolated static let methodChannelName = "io.github.loshine.flutternga/video_player"
  nonisolated static let eventChannelName = "io.github.loshine.flutternga/video_player/events"
  nonisolated static let defaultMaxActiveInstances = 6
  private static let evictionErrorMessage = "视频实例因资源回收已释放，请重试"

  let maxActiveInstances: Int

  private weak var messenger: (any FlutterBinaryMessenger)?
  private weak var textureRegistry: (any FlutterTextureRegistry)?
  private let viewProvider: NgaVideoViewProvider
  private let assetProvider: NgaVideoAssetProvider
  private let displayLinkFactory: NgaVideoDisplayLinkFactory
  private let cache: PlayerCacheStore
  private let streamingCoordinator: StreamingCacheCoordinator

  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var eventSink: FlutterEventSink?
  private var pendingEventsBeforeListen: [[String: Any]] = []

  private(set) var players: [Int: NgaVideoPlayer] = [:]
  var onPlayerWillDispose: ((Int) -> Void)?
  /// 受保护的系统画中画 / 应用内浮窗 / 自动进入目标播放器 ID（由 `NgaVideoPipController` 同步更新，淘汰时豁免）。
  var protectedFloatingOrAutoEnterPlayerId: Int?
  /// 可选受保护播放器 ID 集合回调（同时覆盖系统 PiP 活跃实例与待补绑的应用内浮窗/自动进入目标）。
  var protectedPlayerIdsProvider: (() -> Set<Int>)?
  private var nextPlayerId: Int = 1
  private var nextGeneration: Int64 = 1
  private var activityOrderSeq: Int = 0

  #if os(iOS)
    var audioSessionCoordinator: AudioSessionCoordinator = .shared
    private var memoryObserver: NSObjectProtocol?
  #elseif os(macOS)
    private var memoryPressureSource: DispatchSourceMemoryPressure?
  #endif

  convenience init(
    messenger: any FlutterBinaryMessenger,
    textureRegistry: any FlutterTextureRegistry,
    registrar: (any FlutterPluginRegistrar)?
  ) {
    self.init(
      messenger: messenger,
      textureRegistry: textureRegistry,
      viewProvider: NgaDefaultVideoViewProvider(registrar: registrar),
      assetProvider: NgaDefaultVideoAssetProvider(registrar: registrar),
      displayLinkFactory: NgaDefaultVideoDisplayLinkFactory(),
      cache: .shared,
      streamingCoordinator: .shared
    )
  }

  init(
    messenger: (any FlutterBinaryMessenger)?,
    textureRegistry: (any FlutterTextureRegistry)?,
    viewProvider: NgaVideoViewProvider,
    assetProvider: NgaVideoAssetProvider,
    displayLinkFactory: NgaVideoDisplayLinkFactory,
    cache: PlayerCacheStore = .shared,
    streamingCoordinator: StreamingCacheCoordinator = .shared,
    maxActiveInstances: Int = NgaVideoPlayerPlugin.defaultMaxActiveInstances
  ) {
    self.messenger = messenger
    self.textureRegistry = textureRegistry
    self.viewProvider = viewProvider
    self.assetProvider = assetProvider
    self.displayLinkFactory = displayLinkFactory
    self.cache = cache
    self.streamingCoordinator = streamingCoordinator
    self.maxActiveInstances = max(1, maxActiveInstances)
    super.init()
    installMemoryObservers()
  }

  deinit {
    #if os(iOS)
      if let memoryObserver {
        NotificationCenter.default.removeObserver(memoryObserver)
      }
    #elseif os(macOS)
      memoryPressureSource?.cancel()
    #endif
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
    #if os(iOS)
      if let memoryObserver {
        NotificationCenter.default.removeObserver(memoryObserver)
      }
      memoryObserver = nil
    #elseif os(macOS)
      memoryPressureSource?.cancel()
      memoryPressureSource = nil
    #endif
    disposeAllPlayers()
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
      return nil
    }
  }

  nonisolated func onCancel(withArguments arguments: Any?) -> FlutterError? {
    MainActor.assumeIsolated {
      eventSink = nil
      return nil
    }
  }

  // MARK: - MethodChannel Routing

  func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "init":
      disposeAllPlayers()
      pendingEventsBeforeListen.removeAll()
      result(nil)

    case "create":
      handleCreate(args: args, result: result)

    case "prepare":
      guard let player = matchPlayer(args: args) else {
        result(nil)
        return
      }
      player.prepare()
      result(nil)

    case "dispose":
      if let player = matchPlayer(args: args) {
        player.dispose()
      }
      result(nil)

    case "play":
      if let player = matchPlayer(args: args) {
        activityOrderSeq += 1
        player.touch(order: activityOrderSeq)
        player.play()
      }
      result(nil)

    case "pause":
      if let player = matchPlayer(args: args) {
        activityOrderSeq += 1
        player.touch(order: activityOrderSeq)
        player.pause()
      }
      result(nil)

    case "seekTo":
      guard let player = matchPlayer(args: args) else {
        result(nil)
        return
      }
      let positionMs = (args?["positionMs"] as? NSNumber)?.int64Value ?? 0
      var didRespond = false
      player.seekTo(positionMs: positionMs) {
        guard !didRespond else { return }
        didRespond = true
        result(nil)
      }

    case "getPosition":
      guard let player = matchPlayer(args: args) else {
        result(NSNumber(value: Int64(0)))
        return
      }
      result(NSNumber(value: player.getPositionMs()))

    case "setLooping":
      if let player = matchPlayer(args: args) {
        let looping = args?["looping"] as? Bool ?? false
        player.setLooping(looping)
      }
      result(nil)

    case "setVolume":
      if let player = matchPlayer(args: args) {
        let volume = (args?["volume"] as? NSNumber)?.doubleValue ?? 1.0
        player.setVolume(volume)
      }
      result(nil)

    case "setPlaybackSpeed":
      if let player = matchPlayer(args: args) {
        let speed = (args?["speed"] as? NSNumber)?.doubleValue ?? 1.0
        player.setPlaybackSpeed(speed)
      }
      result(nil)

    case "setMixWithOthers":
      // 兼容性空实现：实际静音策略以 create 传入的 mixWithOthers 为准
      result(nil)

    case "setPreventsDisplaySleepDuringVideoPlayback":
      if let player = matchPlayer(args: args) {
        let prevents = args?["prevents"] as? Bool ?? true
        player.setPreventsDisplaySleep(prevents)
      }
      result(nil)

    case "invalidateAccount":
      let targetEpoch = (args?["accountEpoch"] as? NSNumber)?.intValue
      invalidateAccount(accountEpoch: targetEpoch)
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Instance Creation, Cap & Eviction

  private func handleCreate(args: [String: Any]?, result: @escaping FlutterResult) {
    guard let sourceTypeRaw = args?["sourceType"] as? String,
      let sourceType = NgaVideoCreationSource.SourceType(rawValue: sourceTypeRaw)
    else {
      result(
        FlutterError(
          code: "invalid_content",
          message: "不支持的视频源类型",
          details: nil
        )
      )
      return
    }

    let uri = (args?["uri"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let asset = (args?["asset"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let package = (args?["package"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

    switch sourceType {
    case .network, .file, .contentUri:
      if uri?.isEmpty != false {
        result(
          FlutterError(
            code: "invalid_content",
            message: "视频地址无效，可尝试外部打开",
            details: nil
          )
        )
        return
      }
    case .asset:
      if asset?.isEmpty != false {
        result(
          FlutterError(
            code: "invalid_content",
            message: "视频资源路径无效",
            details: nil
          )
        )
        return
      }
    }

    let headers = (args?["headers"] as? [String: String]) ?? [:]
    let allowedDomains = (args?["allowedCredentialDomains"] as? [String])?
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty } ?? []
    let allowedExactHosts = (args?["allowedCredentialExactHosts"] as? [String])?
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty } ?? []

    let source = NgaVideoCreationSource(
      sourceType: sourceType,
      uri: uri,
      asset: asset,
      package: package,
      cacheKey: args?["cacheKey"] as? String,
      headers: headers,
      allowedCredentialDomains: allowedDomains,
      allowedCredentialExactHosts: allowedExactHosts,
      mimeType: args?["mimeType"] as? String,
      fileExtension: args?["extension"] as? String,
      formatHint: args?["formatHint"] as? String,
      mixWithOthers: args?["mixWithOthers"] as? Bool ?? false,
      accountEpoch: (args?["accountEpoch"] as? NSNumber)?.intValue ?? 0
    )

    guard let created = createPlayerInstance(source: source) else {
      let message =
        players.count >= maxActiveInstances
        ? "同时播放的视频过多，请关闭画中画或暂停其他视频后重试"
        : "无法创建视频纹理实例"
      result(
        FlutterError(
          code: "playback_failed",
          message: message,
          details: nil
        )
      )
      return
    }

    result([
      "playerId": created.playerId,
      "textureId": created.textureId,
      "generation": created.generation,
    ])
  }

  @discardableResult
  func createPlayerInstance(source: NgaVideoCreationSource) -> NgaVideoPlayer? {
    guard let registry = textureRegistry else { return nil }

    guard evictOverflowInstancesIfNeeded() else {
      return nil
    }

    let playerId = nextPlayerId
    nextPlayerId += 1
    let generation = nextGeneration
    nextGeneration += 1
    activityOrderSeq += 1

    let texture = NgaVideoTexture()
    let textureId = registry.register(texture)
    if textureId < 0 {
      registry.unregisterTexture(textureId)
      return nil
    }

    let instance = NgaVideoPlayer(
      playerId: playerId,
      textureId: textureId,
      generation: generation,
      accountEpoch: source.accountEpoch,
      source: source,
      texture: texture,
      textureRegistry: registry,
      viewProvider: viewProvider,
      assetProvider: assetProvider,
      displayLinkFactory: displayLinkFactory,
      cache: cache,
      streamingCoordinator: streamingCoordinator,
      initialOrder: activityOrderSeq,
      eventEmitter: { [weak self] payload in
        self?.emitVideoEvent(payload)
      },
      onWillDispose: { [weak self] disposingId in
        self?.onPlayerWillDispose?(disposingId)
      },
      onDisposed: { [weak self] disposedId in
        self?.players.removeValue(forKey: disposedId)
      }
    )
    #if os(iOS)
      instance.audioSessionCoordinator = audioSessionCoordinator
    #endif

    texture.setOnUnregistered { [weak instance] in
      instance?.dispose()
    }

    players[playerId] = instance
    return instance
  }

  private func isProtectedFromEviction(_ player: NgaVideoPlayer) -> Bool {
    if player.isInPictureInPicture { return true }
    if let protectedId = protectedFloatingOrAutoEnterPlayerId, player.playerId == protectedId {
      return true
    }
    if let extraProtected = protectedPlayerIdsProvider?(),
      extraProtected.contains(player.playerId)
    {
      return true
    }
    return false
  }

  @discardableResult
  func evictOverflowInstancesIfNeeded() -> Bool {
    guard players.count >= maxActiveInstances else { return true }

    let pausedCandidates = players.values
      .filter { $0.isPausedForEviction && !isProtectedFromEviction($0) }
      .sorted { $0.lastActiveOrder < $1.lastActiveOrder }

    for candidate in pausedCandidates {
      if players.count < maxActiveInstances { break }
      candidate.dispose(
        emitErrorCode: "playback_failed",
        errorMessage: Self.evictionErrorMessage
      )
    }

    if players.count >= maxActiveInstances {
      let remaining = players.values
        .filter { !isProtectedFromEviction($0) }
        .sorted { $0.lastActiveOrder < $1.lastActiveOrder }
      for candidate in remaining {
        if players.count < maxActiveInstances { break }
        candidate.dispose(
          emitErrorCode: "playback_failed",
          errorMessage: Self.evictionErrorMessage
        )
      }
    }

    return players.count < maxActiveInstances
  }

  func player(for playerId: Int) -> NgaVideoPlayer? {
    guard let instance = players[playerId], !instance.disposed else { return nil }
    return instance
  }

  func trimMemory() {
    let paused = players.values
      .filter { $0.isPausedForEviction && !isProtectedFromEviction($0) }
      .sorted { $0.lastActiveOrder < $1.lastActiveOrder }
    for instance in paused {
      instance.dispose(
        emitErrorCode: "playback_failed",
        errorMessage: Self.evictionErrorMessage
      )
    }
  }

  func invalidateAccount(accountEpoch: Int?) {
    let targets: [NgaVideoPlayer]
    if let accountEpoch {
      targets = players.values.filter { $0.accountEpoch < accountEpoch }
    } else {
      targets = Array(players.values)
    }
    for instance in targets {
      instance.dispose()
    }
  }

  private func disposeAllPlayers() {
    let all = Array(players.values)
    players.removeAll()
    for instance in all {
      instance.dispose()
    }
  }

  private func matchPlayer(args: [String: Any]?) -> NgaVideoPlayer? {
    guard let playerId = (args?["playerId"] as? NSNumber)?.intValue,
      let player = players[playerId],
      !player.disposed
    else {
      return nil
    }
    if let generation = (args?["generation"] as? NSNumber)?.int64Value,
      player.generation != generation
    {
      return nil
    }
    return player
  }

  private func emitVideoEvent(_ payload: [String: Any]) {
    if let eventSink {
      eventSink(payload)
    } else if pendingEventsBeforeListen.count < 64 {
      pendingEventsBeforeListen.append(payload)
    }
  }

  private func installMemoryObservers() {
    #if os(iOS)
      memoryObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.trimMemory()
        }
      }
    #elseif os(macOS)
      let source = DispatchSource.makeMemoryPressureSource(
        eventMask: [.warning, .critical],
        queue: .main
      )
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          self?.trimMemory()
        }
      }
      source.resume()
      memoryPressureSource = source
    #endif
  }
}
