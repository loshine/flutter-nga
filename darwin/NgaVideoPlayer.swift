import AVFoundation
import CoreMedia
import Foundation
import QuartzCore

#if os(iOS)
  import Flutter
#elseif os(macOS)
  import FlutterMacOS
#else
  #error("Unsupported platform.")
#endif

/// 资源路径查找抽象，封装 `FlutterPluginRegistrar.lookupKey(forAsset:fromPackage:)`。
protocol NgaVideoAssetProvider: AnyObject {
  func url(forAsset asset: String, fromPackage package: String?) -> URL?
}

final class NgaDefaultVideoAssetProvider: NgaVideoAssetProvider {
  private weak var registrar: (any FlutterPluginRegistrar)?

  init(registrar: (any FlutterPluginRegistrar)?) {
    self.registrar = registrar
  }

  func url(forAsset asset: String, fromPackage package: String?) -> URL? {
    let key: String?
    if let package, !package.isEmpty {
      key = registrar?.lookupKey(forAsset: asset, fromPackage: package)
    } else {
      key = registrar?.lookupKey(forAsset: asset)
    }
    guard let key, !key.isEmpty else { return nil }
    if let url = Bundle.main.url(forResource: key, withExtension: nil) {
      return url
    }
    #if os(macOS)
      if let relative = URL(string: key, relativeTo: Bundle.main.bundleURL),
        FileManager.default.fileExists(atPath: relative.path)
      {
        return relative
      }
    #endif
    return nil
  }
}

/// 像素输出读取抽象，便于测试在不依赖真实解码管线的情况下驱动 `waitingForFrame`。
@MainActor
protocol NgaPixelBufferSource: AnyObject {
  var rawVideoOutput: AVPlayerItemVideoOutput? { get }
  func itemTime(forHostTime hostTimeInSeconds: CFTimeInterval) -> CMTime
  func hasNewPixelBuffer(forItemTime itemTime: CMTime) -> Bool
  func copyPixelBuffer(
    forItemTime itemTime: CMTime,
    itemTimeForDisplay outItemTimeForDisplay: UnsafeMutablePointer<CMTime>?
  ) -> CVPixelBuffer?
}

@MainActor
final class NgaAVPlayerItemVideoOutputSource: NgaPixelBufferSource {
  let videoOutput: AVPlayerItemVideoOutput

  init(outputSettings: [String: Any]) {
    self.videoOutput = AVPlayerItemVideoOutput(outputSettings: outputSettings)
  }

  var rawVideoOutput: AVPlayerItemVideoOutput? {
    videoOutput
  }

  func itemTime(forHostTime hostTimeInSeconds: CFTimeInterval) -> CMTime {
    videoOutput.itemTime(forHostTime: hostTimeInSeconds)
  }

  func hasNewPixelBuffer(forItemTime itemTime: CMTime) -> Bool {
    videoOutput.hasNewPixelBuffer(forItemTime: itemTime)
  }

  func copyPixelBuffer(
    forItemTime itemTime: CMTime,
    itemTimeForDisplay outItemTimeForDisplay: UnsafeMutablePointer<CMTime>?
  ) -> CVPixelBuffer? {
    videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: outItemTimeForDisplay)
  }
}

/// 在平台线程（`@MainActor`）由 DisplayLink 驱动读取 `AVPlayerItemVideoOutput` 并写入线程安全 `NgaVideoTexture`。
@MainActor
final class NgaVideoFrameUpdater {
  private weak var textureRegistry: (any FlutterTextureRegistry)?
  private let texture: NgaVideoTexture
  private let textureId: Int64
  private var targetTime: CFTimeInterval = 0

  weak var displayLink: NgaVideoDisplayLink?
  var pixelBufferSource: NgaPixelBufferSource?
  var onFrameCopied: (() -> Void)?

  init(
    textureRegistry: (any FlutterTextureRegistry)?,
    texture: NgaVideoTexture,
    textureId: Int64
  ) {
    self.textureRegistry = textureRegistry
    self.texture = texture
    self.textureId = textureId
  }

  func displayLinkFired() {
    guard let pixelBufferSource else { return }

    let currentTime = CACurrentMediaTime()
    let linkDuration = displayLink?.duration ?? .zero
    let frameDuration = linkDuration > 0 ? linkDuration : (1.0 / 60.0)
    let resetThreshold = 0.5
    if abs(targetTime - currentTime) > frameDuration * resetThreshold {
      targetTime = currentTime
    }
    targetTime += frameDuration

    let outputItemTime = pixelBufferSource.itemTime(forHostTime: targetTime)
    guard pixelBufferSource.hasNewPixelBuffer(forItemTime: outputItemTime),
      let buffer = pixelBufferSource.copyPixelBuffer(
        forItemTime: outputItemTime,
        itemTimeForDisplay: nil
      )
    else {
      return
    }

    guard texture.updatePixelBuffer(buffer) else {
      return
    }
    onFrameCopied?()
    textureRegistry?.textureFrameAvailable(textureId)
  }
}

/// 标准化轨道变换，修正 `AVAssetTrack.preferredTransform` 中 `tx`/`ty` 偏移异常。
func ngaStandardizedTrackTransform(transform t: CGAffineTransform, size: CGSize)
  -> CGAffineTransform
{
  var st = t
  switch (t.a, t.b, t.c, t.d) {
  case (1, 0, 0, 1):
    st.tx = 0
    st.ty = 0
  case (-1, 0, 0, -1):
    st.tx = size.width
    st.ty = size.height
  case (0, -1, 1, 0):
    st.tx = 0
    st.ty = size.width
  case (0, 1, -1, 0):
    st.tx = size.height
    st.ty = 0
  case (-1, 0, 0, 1):
    st.tx = size.width
    st.ty = 0
  case (1, 0, 0, -1):
    st.tx = 0
    st.ty = size.height
  case (0, -1, -1, 0):
    st.tx = size.height
    st.ty = size.width
  case (0, 1, 1, 0):
    st.tx = 0
    st.ty = 0
  default:
    break
  }
  return st
}

func ngaVideoFrameDurationIsValid(_ duration: CMTime) -> Bool {
  duration.isNumeric && duration > CMTime.zero
}

/// 视频创建参数描述（对应 Dart `create` MethodChannel 参数）。
struct NgaVideoCreationSource {
  enum SourceType: String {
    case network
    case file
    case asset
    case contentUri
  }

  let sourceType: SourceType
  let uri: String?
  let asset: String?
  let package: String?
  let cacheKey: String?
  let headers: [String: String]
  let allowedCredentialDomains: [String]
  let allowedCredentialExactHosts: [String]
  let mimeType: String?
  let fileExtension: String?
  let formatHint: String?
  let mixWithOthers: Bool
  let accountEpoch: Int
}

/// 单个视频播放器实例（运行于 `@MainActor`）。
/// - 严格隔离播控：绝不访问 `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`；
/// - 两阶段创建：`init` 仅注册纹理与轻量元数据，`prepare()` 加载资产并发射事件；
/// - `waitingForFrame` 与隐藏 `AVPlayerLayer`、`AVMutableVideoComposition`、BT.709 输出配置完整实现。
@MainActor
final class NgaVideoPlayer {
  typealias EventEmitter = ([String: Any]) -> Void

  static let bt709OutputSettings: [String: Any] = [
    AVVideoColorPropertiesKey: [
      AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
      AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
      AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ],
    kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: kCVPixelFormatType_32BGRA),
    kCVPixelBufferIOSurfacePropertiesKey as String: [:],
  ]

  let playerId: Int
  let textureId: Int64
  let generation: Int64
  let accountEpoch: Int
  let source: NgaVideoCreationSource
  let texture: NgaVideoTexture

  private(set) var disposed = false
  private(set) var isPrepared = false
  private(set) var hasEmittedInitialized = false
  private(set) var hasEmittedTerminalError = false
  private(set) var isLooping = false
  private(set) var isPlaying = false
  private(set) var wantsPlay = false
  private(set) var waitingForFrame = false
  private(set) var volume: Double = 1.0
  private(set) var lastActiveOrder: Int = 0

  private weak var textureRegistry: (any FlutterTextureRegistry)?
  private let viewProvider: NgaVideoViewProvider
  private let assetProvider: NgaVideoAssetProvider
  private let displayLinkFactory: NgaVideoDisplayLinkFactory
  private let cache: PlayerCacheStore
  private let streamingCoordinator: StreamingCacheCoordinator
  private let eventEmitter: EventEmitter
  private let onDisposedCallback: (Int) -> Void

  private(set) var player: AVPlayer?
  private(set) var playerLayer: AVPlayerLayer?
  private(set) var displayLink: NgaVideoDisplayLink?
  private(set) var frameUpdater: NgaVideoFrameUpdater?
  private var pixelBufferSource: NgaPixelBufferSource?

  private var streamingLoader: StreamingPlayerResourceLoader?
  private var activeLease: CacheLease?
  private var keyValueObservations: [NSKeyValueObservation] = []
  private var itemNotificationObservers: [NSObjectProtocol] = []
  private var trackLoadTask: Task<Void, Never>?

  private var targetPlaybackSpeed: Double?
  private var preventsDisplaySleep = true
  private var itemReadyToPlay = false
  private var tracksReady = false
  private var videoOutputAttached = false
  private var preferredTransform: CGAffineTransform = .identity
  private var fallbackTrackSize: CGSize = .zero
  private var loadedAssetDurationMs: Int64?
  private var lastEmittedIsPlaying: Bool?
  private var lastEmittedBuffering: Bool?
  private var lastEmittedRanges: [[Int64]]?

  #if os(iOS)
    private weak var audioSessionCoordinator: AudioSessionCoordinator?
  #endif

  var isAudible: Bool {
    !source.mixWithOthers && volume > 0.0
  }

  var isPausedForEviction: Bool {
    !isPlaying && !wantsPlay
  }

  init(
    playerId: Int,
    textureId: Int64,
    generation: Int64,
    accountEpoch: Int,
    source: NgaVideoCreationSource,
    texture: NgaVideoTexture,
    textureRegistry: (any FlutterTextureRegistry)?,
    viewProvider: NgaVideoViewProvider,
    assetProvider: NgaVideoAssetProvider,
    displayLinkFactory: NgaVideoDisplayLinkFactory,
    cache: PlayerCacheStore,
    streamingCoordinator: StreamingCacheCoordinator,
    initialOrder: Int,
    eventEmitter: @escaping EventEmitter,
    onDisposed: @escaping (Int) -> Void
  ) {
    self.playerId = playerId
    self.textureId = textureId
    self.generation = generation
    self.accountEpoch = accountEpoch
    self.source = source
    self.texture = texture
    self.textureRegistry = textureRegistry
    self.viewProvider = viewProvider
    self.assetProvider = assetProvider
    self.displayLinkFactory = displayLinkFactory
    self.cache = cache
    self.streamingCoordinator = streamingCoordinator
    self.lastActiveOrder = initialOrder
    self.eventEmitter = eventEmitter
    self.onDisposedCallback = onDisposed

    #if os(iOS)
      self.audioSessionCoordinator = AudioSessionCoordinator.shared
    #endif

    let updater = NgaVideoFrameUpdater(
      textureRegistry: textureRegistry,
      texture: texture,
      textureId: textureId
    )
    let link = displayLinkFactory.makeDisplayLink(viewProvider: viewProvider) { [weak updater] in
      updater?.displayLinkFired()
    }
    updater.displayLink = link
    updater.onFrameCopied = { [weak self] in
      self?.handleNewFrameCopied()
    }
    self.frameUpdater = updater
    self.displayLink = link

    // 纹理注册后即开启等待首帧标记（待 prepare 建立输出后由 DisplayLink 驱动提取）。
    self.waitingForFrame = true
  }

  func touch(order: Int) {
    lastActiveOrder = order
  }

  /// 第二阶段 `prepare`：加载资产、构建 `AVPlayer` + `AVPlayerItemVideoOutput` + 隐藏 `AVPlayerLayer`。
  func prepare(customPixelBufferSource: NgaPixelBufferSource? = nil) {
    guard !disposed, !isPrepared else { return }
    isPrepared = true

    if source.sourceType == .contentUri {
      emitErrorOnce(code: "unsupported_format", httpStatus: nil)
      return
    }

    let preparedAsset: AVURLAsset
    switch source.sourceType {
    case .network:
      guard let rawUri = source.uri?.trimmingCharacters(in: .whitespacesAndNewlines),
        !rawUri.isEmpty,
        let remoteURL = URL(string: rawUri),
        let scheme = remoteURL.scheme?.lowercased(),
        scheme == "http" || scheme == "https"
      else {
        emitErrorOnce(code: "invalid_content", httpStatus: nil)
        return
      }
      let cacheKey = (source.cacheKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !cacheKey.isEmpty {
        let lookupLease = cache.acquireLease(for: cacheKey, policy: .video)
        if let hit = cache.lookupComplete(for: cacheKey, policy: .video),
          let localURL = hit.fileURL
        {
          // 完整缓存命中：持有 CacheLease 直读本地文件，绝不走 L1 内存缓存
          self.activeLease = lookupLease
          preparedAsset = AVURLAsset(url: localURL)
        } else if let customURL = StreamingPlayerResourceLoader.customSchemeURL(for: remoteURL) {
          let loader = StreamingPlayerResourceLoader(
            originalURL: remoteURL,
            cacheKey: cacheKey,
            policy: .video,
            headers: source.headers,
            allowedCredentialDomains: source.allowedCredentialDomains,
            allowedCredentialExactHosts: source.allowedCredentialExactHosts,
            preferredExtension: source.fileExtension,
            preferredMimeType: source.mimeType,
            cache: cache,
            coordinator: streamingCoordinator,
            onBufferedUpdated: { _, _ in },
            onFatalError: { [weak self] structured in
              Task { @MainActor in
                self?.emitErrorOnce(code: structured.code, httpStatus: structured.httpStatus)
              }
            }
          )
          // StreamingPlayerResourceLoader 自身已持有共享上下文 CacheLease，此时释放探测期租约即可
          lookupLease.releaseOnce()
          self.streamingLoader = loader
          let asset = AVURLAsset(url: customURL)
          asset.resourceLoader.setDelegate(loader, queue: loader.loaderQueue)
          preparedAsset = asset
        } else {
          lookupLease.releaseOnce()
          preparedAsset = AVURLAsset(url: remoteURL)
        }
      } else {
        let options = source.headers.isEmpty
          ? nil
          : ["AVURLAssetHTTPHeaderFieldsKey": source.headers]
        preparedAsset = AVURLAsset(url: remoteURL, options: options)
      }

    case .file:
      guard let rawUri = source.uri?.trimmingCharacters(in: .whitespacesAndNewlines),
        !rawUri.isEmpty
      else {
        emitErrorOnce(code: "invalid_content", httpStatus: nil)
        return
      }
      let fileURL: URL
      if let parsed = URL(string: rawUri), parsed.isFileURL {
        fileURL = parsed
      } else {
        fileURL = URL(fileURLWithPath: rawUri)
      }
      // file 源严格跳过 PlayerCacheStore / CacheLease / HTTP 重定向策略
      preparedAsset = AVURLAsset(url: fileURL)

    case .asset:
      guard let assetName = source.asset?.trimmingCharacters(in: .whitespacesAndNewlines),
        !assetName.isEmpty,
        let bundleURL = assetProvider.url(forAsset: assetName, fromPackage: source.package)
      else {
        emitErrorOnce(code: "not_found", httpStatus: nil)
        return
      }
      // asset 源严格跳过 PlayerCacheStore / CacheLease / HTTP 重定向策略
      preparedAsset = AVURLAsset(url: bundleURL)

    case .contentUri:
      emitErrorOnce(code: "unsupported_format", httpStatus: nil)
      return
    }

    let item = AVPlayerItem(asset: preparedAsset)
    let avPlayer = AVPlayer(playerItem: item)
    avPlayer.actionAtItemEnd = .none
    avPlayer.preventsDisplaySleepDuringVideoPlayback = preventsDisplaySleep
    avPlayer.volume = Float(volume)
    avPlayer.isMuted = volume <= 0.0
    #if os(iOS)
      avPlayer.allowsExternalPlayback = true
      avPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true
    #endif

    let outputSource =
      customPixelBufferSource
      ?? NgaAVPlayerItemVideoOutputSource(outputSettings: Self.bt709OutputSettings)
    self.pixelBufferSource = outputSource
    self.frameUpdater?.pixelBufferSource = outputSource
    self.player = avPlayer

    // 挂载隐藏 AVPlayerLayer 规避 iOS 加密流黑屏或宽高交换问题，并在 dispose 时移除
    let layer = AVPlayerLayer(player: avPlayer)
    self.playerLayer = layer
    viewProvider.flutterLayer?.addSublayer(layer)

    observePlayerAndItem(player: avPlayer, item: item)
    loadTracksAndDuration(asset: preparedAsset, item: item)
    updateDisplayLinkRunningState()
  }

  /// 仅用于测试驱动 `waitingForFrame` 与 `DisplayLink` 状态转移（不依赖真实网络资源）。
  func attachTestPlayer(
    player avPlayer: AVPlayer,
    pixelBufferSource: NgaPixelBufferSource,
    startWaitingForFrame: Bool = true
  ) {
    isPrepared = true
    hasEmittedInitialized = true
    self.player = avPlayer
    self.pixelBufferSource = pixelBufferSource
    self.frameUpdater?.pixelBufferSource = pixelBufferSource
    self.waitingForFrame = startWaitingForFrame
    updateDisplayLinkRunningState()
  }

  // MARK: - Playback Controls

  func play() {
    guard !disposed else { return }
    wantsPlay = true
    syncAudioSessionState()
    updatePlayingState()
  }

  func pause() {
    guard !disposed else { return }
    wantsPlay = false
    syncAudioSessionState()
    updatePlayingState()
  }

  func setLooping(_ looping: Bool) {
    guard !disposed else { return }
    isLooping = looping
  }

  func setVolume(_ rawVolume: Double) {
    guard !disposed else { return }
    let safeVolume: Double
    if rawVolume.isNaN || !rawVolume.isFinite {
      safeVolume = 0.0
    } else {
      safeVolume = min(max(rawVolume, 0.0), 1.0)
    }
    volume = safeVolume
    player?.volume = Float(safeVolume)
    player?.isMuted = safeVolume <= 0.0
    syncAudioSessionState()
  }

  func setPlaybackSpeed(_ speed: Double) {
    guard !disposed, speed.isFinite, speed > 0 else { return }
    targetPlaybackSpeed = speed
    updatePlayingState()
  }

  func setPreventsDisplaySleep(_ prevents: Bool) {
    guard !disposed else { return }
    preventsDisplaySleep = prevents
    player?.preventsDisplaySleepDuringVideoPlayback = prevents
  }

  func getPositionMs() -> Int64 {
    guard !disposed, let player else { return 0 }
    return Self.cmTimeToNonNegativeMillis(player.currentTime())
  }

  func seekTo(positionMs: Int64, completion: @escaping @MainActor () -> Void) {
    guard !disposed, let player else {
      completion()
      return
    }
    let clampedMs = max(Int64(0), positionMs)
    let targetTime = CMTime(value: clampedMs, timescale: 1000)
    let previousTime = player.currentTime()
    let itemDurationMs = player.currentItem.map { Self.cmTimeToNonNegativeMillis($0.duration) } ?? 0
    let tolerance =
      (itemDurationMs > 0 && clampedMs == itemDurationMs)
      ? CMTime(value: 1, timescale: 1000)
      : .zero

    let targetChanged = CMTimeCompare(targetTime, previousTime) != 0
    player.seek(to: targetTime, toleranceBefore: tolerance, toleranceAfter: tolerance) {
      [weak self] _ in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, !self.disposed else {
            completion()
            return
          }
          let actualTime = self.player?.currentTime() ?? previousTime
          let timeMoved = targetChanged || CMTimeCompare(actualTime, previousTime) != 0
          if !self.isPlaying && timeMoved {
            self.enableWaitingForFrame()
          }
          completion()
        }
      }
    }
  }

  func enableWaitingForFrame() {
    guard !disposed else { return }
    waitingForFrame = true
    updateDisplayLinkRunningState()
  }

  func dispose() {
    guard !disposed else { return }
    disposed = true
    wantsPlay = false
    isPlaying = false
    waitingForFrame = false

    trackLoadTask?.cancel()
    trackLoadTask = nil

    displayLink?.running = false
    displayLink?.invalidate()
    displayLink = nil

    for observation in keyValueObservations {
      observation.invalidate()
    }
    keyValueObservations.removeAll()

    for observer in itemNotificationObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    itemNotificationObservers.removeAll()

    streamingLoader?.cancel()
    streamingLoader = nil
    activeLease?.releaseOnce()
    activeLease = nil

    playerLayer?.removeFromSuperlayer()
    playerLayer = nil

    player?.pause()
    player?.replaceCurrentItem(with: nil)

    texture.markDisposed()
    textureRegistry?.unregisterTexture(textureId)

    #if os(iOS)
      audioSessionCoordinator?.unregisterVideo(playerId: playerId)
    #endif

    player = nil
    pixelBufferSource = nil
    frameUpdater?.pixelBufferSource = nil
    frameUpdater = nil

    onDisposedCallback(playerId)
  }

  // MARK: - Internal State & Observers

  private func handleNewFrameCopied() {
    guard !disposed else { return }
    if waitingForFrame {
      waitingForFrame = false
      if !isPlaying {
        displayLink?.running = false
      }
    }
  }

  private func updateDisplayLinkRunningState() {
    guard !disposed else { return }
    let shouldRun = isPrepared && (isPlaying || waitingForFrame)
    displayLink?.running = shouldRun
  }

  private func updatePlayingState() {
    guard !disposed else { return }
    isPlaying = wantsPlay
    if hasEmittedInitialized, let player {
      if wantsPlay {
        applyPlaybackRate(on: player)
      } else {
        player.pause()
      }
    }
    updateDisplayLinkRunningState()
  }

  private func applyPlaybackRate(on player: AVPlayer) {
    var speed = targetPlaybackSpeed ?? 1.0
    let readyToPlay = player.currentItem?.status == .readyToPlay
    if speed > 2.0 && !(player.currentItem?.canPlayFastForward ?? false) {
      if !readyToPlay { return }
      speed = 2.0
    }
    if speed < 1.0 && !(player.currentItem?.canPlaySlowForward ?? false) {
      if !readyToPlay { return }
      speed = 1.0
    }
    player.rate = Float(speed)
  }

  private func syncAudioSessionState() {
    #if os(iOS)
      audioSessionCoordinator?.updateVideoState(
        playerId: playerId,
        isPlaying: isPlaying,
        wantsPlay: wantsPlay,
        isAudible: isAudible,
        pauseForInterruption: { [weak self] in
          guard let self, !self.disposed else { return }
          self.isPlaying = false
          self.player?.pause()
          self.updateDisplayLinkRunningState()
          self.emitIsPlayingIfChanged(false)
        },
        pauseForRouteChange: { [weak self] in
          self?.pause()
        },
        resumeAfterInterruption: { [weak self] in
          guard let self, !self.disposed, self.wantsPlay else { return }
          self.updatePlayingState()
        }
      )
    #endif
  }

  private func observePlayerAndItem(player: AVPlayer, item: AVPlayerItem) {
    keyValueObservations = [
      item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
        Task { @MainActor [weak self] in
          self?.handleItemStatusChanged(observedItem)
        }
      },
      item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] observedItem, _ in
        Task { @MainActor [weak self] in
          self?.emitBufferingUpdate(for: observedItem)
        }
      },
      item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] observedItem, _ in
        Task { @MainActor [weak self] in
          guard let self, !self.disposed else { return }
          let buffering = !observedItem.isPlaybackLikelyToKeepUp
          if self.lastEmittedBuffering != buffering {
            self.lastEmittedBuffering = buffering
            self.emitEvent([
              "playerId": self.playerId,
              "generation": self.generation,
              "type": buffering ? "bufferingStart" : "bufferingEnd",
            ])
          }
        }
      },
      player.observe(\.rate, options: [.new]) { [weak self] observedPlayer, _ in
        Task { @MainActor [weak self] in
          guard let self, !self.disposed else { return }
          self.emitIsPlayingIfChanged(observedPlayer.rate > 0)
        }
      },
    ]

    itemNotificationObservers = [
      NotificationCenter.default.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime,
        object: item,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.handleItemDidPlayToEndTime(item)
        }
      },
      NotificationCenter.default.addObserver(
        forName: .AVPlayerItemFailedToPlayToEndTime,
        object: item,
        queue: .main
      ) { [weak self] notification in
        MainActor.assumeIsolated {
          guard let self, !self.disposed else { return }
          let nsError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
          let structured = self.mapAVError(nsError)
          self.emitErrorOnce(code: structured.code, httpStatus: structured.httpStatus)
        }
      },
    ]
  }

  private func loadTracksAndDuration(asset: AVURLAsset, item: AVPlayerItem) {
    trackLoadTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer {
        if !self.disposed {
          self.tracksReady = true
          self.tryEmitInitializedIfReady()
        }
      }
      do {
        async let tracksReq = asset.load(.tracks)
        async let durationReq = asset.load(.duration)
        let (tracks, assetDuration) = try await (tracksReq, durationReq)
        if self.disposed { return }

        self.loadedAssetDurationMs = Self.cmTimeToNonNegativeMillis(assetDuration)
        let videoTracks = tracks.filter { $0.mediaType == .video }
        if let videoTrack = videoTracks.first {
          let rawTransform = try await videoTrack.load(.preferredTransform)
          let naturalSize = try await videoTrack.load(.naturalSize)
          if self.disposed { return }

          let standardized = ngaStandardizedTrackTransform(
            transform: rawTransform,
            size: naturalSize
          )
          self.preferredTransform = standardized
          let swapped = Self.isQuarterTurn(standardized)
          self.fallbackTrackSize = swapped
            ? CGSize(width: abs(naturalSize.height), height: abs(naturalSize.width))
            : CGSize(width: abs(naturalSize.width), height: abs(naturalSize.height))

          if !standardized.isIdentity {
            let composition = try await self.buildVideoComposition(
              transform: standardized,
              naturalSize: naturalSize,
              assetDuration: assetDuration,
              videoTrack: videoTrack
            )
            if self.disposed { return }
            item.videoComposition = composition
          }
        }
      } catch {
        // HLS 或部分流媒体在 readyToPlay 前可能无法同步加载 tracks，不阻塞 initialized
      }
    }
  }

  private func buildVideoComposition(
    transform: CGAffineTransform,
    naturalSize: CGSize,
    assetDuration: CMTime,
    videoTrack: AVAssetTrack
  ) async throws -> AVMutableVideoComposition {
    let composition = AVMutableVideoComposition()
    let instruction = AVMutableVideoCompositionInstruction()
    let effectiveDuration =
      (assetDuration.isNumeric && assetDuration > .zero)
      ? assetDuration
      : CMTime(value: 1, timescale: 1)
    instruction.timeRange = CMTimeRange(start: .zero, duration: effectiveDuration)

    let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
    layerInstruction.setTransform(transform, at: .zero)
    instruction.layerInstructions = [layerInstruction]
    composition.instructions = [instruction]

    let swapped = Self.isQuarterTurn(transform)
    let renderWidth = max(1.0, abs(swapped ? naturalSize.height : naturalSize.width))
    let renderHeight = max(1.0, abs(swapped ? naturalSize.width : naturalSize.height))
    composition.renderSize = CGSize(width: renderWidth, height: renderHeight)
    composition.sourceTrackIDForFrameTiming = videoTrack.trackID

    let minFrameDuration = try await videoTrack.load(.minFrameDuration)
    let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
    if ngaVideoFrameDurationIsValid(minFrameDuration) && nominalFrameRate > 0 {
      composition.frameDuration = minFrameDuration
    } else {
      composition.frameDuration = CMTime(value: 1, timescale: 30)
    }
    return composition
  }

  private static func isQuarterTurn(_ transform: CGAffineTransform) -> Bool {
    let radians = atan2(transform.b, transform.a)
    var degrees = Int((radians * 180.0 / .pi).rounded())
    if degrees < 0 { degrees += 360 }
    return degrees == 90 || degrees == 270
  }

  private func handleItemStatusChanged(_ item: AVPlayerItem) {
    guard !disposed else { return }
    switch item.status {
    case .readyToPlay:
      if !videoOutputAttached, let rawOutput = pixelBufferSource?.rawVideoOutput {
        item.add(rawOutput)
        videoOutputAttached = true
      }
      itemReadyToPlay = true
      tryEmitInitializedIfReady()
    case .failed:
      let structured = mapAVError(item.error)
      emitErrorOnce(code: structured.code, httpStatus: structured.httpStatus)
    case .unknown:
      break
    @unknown default:
      break
    }
  }

  private func tryEmitInitializedIfReady() {
    guard !disposed, !hasEmittedInitialized, itemReadyToPlay, tracksReady else { return }
    hasEmittedInitialized = true

    let item = player?.currentItem
    let durationMs: Int64
    if let loadedAssetDurationMs, loadedAssetDurationMs > 0 {
      durationMs = loadedAssetDurationMs
    } else if let itemDuration = item?.duration {
      durationMs = Self.cmTimeToNonNegativeMillis(itemDuration)
    } else {
      durationMs = 0
    }

    let rawSize = item?.presentationSize ?? .zero
    let effectiveSize = (rawSize.width > 0 || rawSize.height > 0) ? rawSize : fallbackTrackSize
    let width: Double =
      effectiveSize.width.isFinite && effectiveSize.width >= 0
      ? Double(effectiveSize.width)
      : 0.0
    let height: Double =
      effectiveSize.height.isFinite && effectiveSize.height >= 0
      ? Double(effectiveSize.height)
      : 0.0

    emitEvent([
      "playerId": playerId,
      "generation": generation,
      "type": "initialized",
      "durationMs": max(Int64(0), durationMs),
      "width": width,
      "height": height,
      "rotationCorrection": 0,
    ])

    updatePlayingState()
    updateDisplayLinkRunningState()
  }

  private func handleItemDidPlayToEndTime(_ item: AVPlayerItem) {
    guard !disposed, player?.currentItem === item else { return }
    if isLooping {
      item.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            guard let self, !self.disposed, self.player?.currentItem === item, self.wantsPlay
            else {
              return
            }
            self.updatePlayingState()
          }
        }
      }
      return
    }

    wantsPlay = false
    isPlaying = false
    syncAudioSessionState()
    updateDisplayLinkRunningState()
    emitIsPlayingIfChanged(false)
    emitEvent([
      "playerId": playerId,
      "generation": generation,
      "type": "completed",
    ])
  }

  private func emitBufferingUpdate(for item: AVPlayerItem) {
    guard !disposed else { return }
    let ranges: [[Int64]] = item.loadedTimeRanges.compactMap { value in
      let range = value.timeRangeValue
      guard range.start.isNumeric, range.duration.isNumeric else { return nil }
      let startMs = Self.cmTimeToNonNegativeMillis(range.start)
      let durationMs = Self.cmTimeToNonNegativeMillis(range.duration)
      let (endMs, overflow) = startMs.addingReportingOverflow(durationMs)
      guard !overflow, endMs >= startMs else { return nil }
      return [startMs, endMs]
    }
    if lastEmittedRanges == ranges { return }
    lastEmittedRanges = ranges
    emitEvent([
      "playerId": playerId,
      "generation": generation,
      "type": "bufferingUpdate",
      "ranges": ranges,
    ])
  }

  private func emitIsPlayingIfChanged(_ playing: Bool) {
    guard !disposed, hasEmittedInitialized else { return }
    if lastEmittedIsPlaying == playing { return }
    lastEmittedIsPlaying = playing
    emitEvent([
      "playerId": playerId,
      "generation": generation,
      "type": "isPlayingStateUpdate",
      "isPlaying": playing,
    ])
  }

  private func emitErrorOnce(code: String, httpStatus: Int?) {
    guard !disposed, !hasEmittedTerminalError else { return }
    hasEmittedTerminalError = true
    wantsPlay = false
    isPlaying = false
    waitingForFrame = false
    displayLink?.running = false
    syncAudioSessionState()

    var payload: [String: Any] = [
      "playerId": playerId,
      "generation": generation,
      "type": "error",
      "code": code,
    ]
    if let httpStatus {
      payload["httpStatus"] = httpStatus
    }
    emitEvent(payload)
  }

  private func emitEvent(_ payload: [String: Any]) {
    eventEmitter(payload)
  }

  private func mapAVError(_ error: Error?) -> PlayerStructuredError {
    guard let nsError = error as NSError? else {
      return PlayerStructuredError(code: "playback_failed", httpStatus: nil)
    }
    if nsError.domain == NSURLErrorDomain {
      return PlayerStructuredError(code: "network", httpStatus: nil)
    }
    if nsError.domain == AVFoundationErrorDomain {
      switch nsError.code {
      case AVError.fileFormatNotRecognized.rawValue,
        AVError.failedToParse.rawValue,
        AVError.decoderNotFound.rawValue,
        AVError.decodeFailed.rawValue:
        return PlayerStructuredError(code: "unsupported_format", httpStatus: nil)
      default:
        break
      }
    }
    return PlayerStructuredError(code: "playback_failed", httpStatus: nil)
  }

  static func cmTimeToNonNegativeMillis(_ time: CMTime) -> Int64 {
    guard time.isValid, !time.isIndefinite, time.timescale != 0 else { return 0 }
    let seconds = CMTimeGetSeconds(time)
    guard seconds.isFinite, seconds > 0 else { return 0 }
    let ms = seconds * 1000.0
    guard ms.isFinite, ms < Double(Int64.max) else { return 0 }
    return max(Int64(0), Int64(ms))
  }
}
