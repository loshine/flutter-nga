import AVFoundation
import Foundation
import MediaPlayer
import UniformTypeIdentifiers

#if os(iOS)
  import Flutter
  import UIKit
#elseif os(macOS)
  import AppKit
  import FlutterMacOS
#endif

/// L1 内存完整命中时的轻量资源加载器：零磁盘 I/O，支持任意偏移即时 Seek。
private final class InMemoryPlayerResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
  static let scheme = "fnga-player-mem"

  private let data: Data
  private let uti: String

  init(data: Data, uti: String) {
    self.data = data
    self.uti = uti
    super.init()
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
  ) -> Bool {
    if let info = loadingRequest.contentInformationRequest {
      info.contentType = uti
      info.contentLength = Int64(data.count)
      info.isByteRangeAccessSupported = true
    }

    if let dataRequest = loadingRequest.dataRequest {
      let requestedOffset = dataRequest.currentOffset
      let total = Int64(data.count)
      if requestedOffset >= total {
        loadingRequest.finishLoading()
        return true
      }
      let endOffset: Int64 = dataRequest.requestsAllDataToEndOfResource
        ? total
        : min(total, dataRequest.requestedOffset + Int64(dataRequest.requestedLength))
      if endOffset > requestedOffset {
        let slice: Data = (requestedOffset == 0 && endOffset == total)
          ? data
          : data[Int(requestedOffset)..<Int(endOffset)]
        dataRequest.respond(with: slice)
      }
    }
    loadingRequest.finishLoading()
    return true
  }
}

#if os(iOS)
  protocol PlayerAudioSessionCoordinating: AnyObject {
    func audioPlayerDidStart(onPauseRequested: @escaping () -> Void)
    func audioPlayerDidPause()
    func audioPlayerDidStop()
  }
#endif

/// iOS / macOS 共用的原生音频播放器（AVPlayer + `.audio` 分级缓存 + Flutter 通道）。
final class PlayerPlugin: NSObject, FlutterStreamHandler {
  static let methodChannelName = "io.github.loshine.flutternga/player"
  static let eventChannelName = "io.github.loshine.flutternga/player/events"
  #if os(iOS)
    static var audioSessionCoordinator: PlayerAudioSessionCoordinating?
  #endif

  private struct ProgressSnapshot: Equatable {
    let sessionId: Int
    let positionMs: Int64
    let bufferedMs: Int64
    let durationMs: Int64
    let bufferedRatio: Double?
    let canSeek: Bool
  }

  private let cache: PlayerCacheStore
  private let ioQueue = DispatchQueue(label: "io.github.loshine.flutternga.player.plugin.io")
  private let inMemoryLoaderQueue = DispatchQueue(
    label: "io.github.loshine.flutternga.player.memloader"
  )
  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var eventSink: FlutterEventSink?

  private var player: AVPlayer?
  private var timeObserver: Any?
  private var itemObservations: [NSKeyValueObservation] = []
  private var itemNotificationObservers: [NSObjectProtocol] = []
  #if os(iOS)
    private var systemObservers: [NSObjectProtocol] = []
    private var interruptedSessionId: Int?
    private var shouldResumeAfterInterruption = false
  #elseif os(macOS)
    private var memoryPressureSource: DispatchSourceMemoryPressure?
  #endif

  private var inMemoryLoader: InMemoryPlayerResourceLoader?
  private var streamingLoader: StreamingPlayerResourceLoader?
  private var activeLease: CacheLease?
  private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []

  private var activeSessionId: Int = 0
  private var activeCacheKey: String?
  private var activeTitle: String = "音频"
  private var activeSubtitle: String = "FNGA"
  private var loaderBufferedRatio: Double?
  private var loaderSupportsRange: Bool = false
  private var hasReportedError: Bool = false
  private var hasReportedReady: Bool = false
  private var isCompleted: Bool = false
  private var wantPlaying: Bool = false
  private var lastEmittedProgress: ProgressSnapshot?
  private var lastEmittedState: (Int, String)?

  private var isFullyCachedSession: Bool {
    (loaderBufferedRatio ?? 0) >= 1.0
  }

  init(cache: PlayerCacheStore = .shared) {
    self.cache = cache
    super.init()
    #if os(iOS)
      systemObservers = [
        NotificationCenter.default.addObserver(
          forName: UIApplication.didReceiveMemoryWarningNotification,
          object: nil,
          queue: nil
        ) { [weak self] _ in
          self?.ioQueue.async { [weak self] in
            self?.cache.trimMemory()
          }
        },
        NotificationCenter.default.addObserver(
          forName: AVAudioSession.interruptionNotification,
          object: nil,
          queue: .main
        ) { [weak self] notification in
          self?.handleAudioSessionInterruption(notification)
        },
        NotificationCenter.default.addObserver(
          forName: AVAudioSession.routeChangeNotification,
          object: nil,
          queue: .main
        ) { [weak self] notification in
          self?.handleAudioRouteChange(notification)
        },
      ]
    #elseif os(macOS)
      let source = DispatchSource.makeMemoryPressureSource(
        eventMask: [.warning, .critical],
        queue: ioQueue
      )
      source.setEventHandler { [weak self] in
        self?.cache.trimMemory()
      }
      source.resume()
      memoryPressureSource = source
    #endif
  }

  deinit {
    dispose()
  }

  func register(with messenger: FlutterBinaryMessenger) {
    let mChannel = FlutterMethodChannel(
      name: Self.methodChannelName,
      binaryMessenger: messenger
    )
    mChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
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
      for observer in systemObservers {
        NotificationCenter.default.removeObserver(observer)
      }
      systemObservers.removeAll()
    #elseif os(macOS)
      memoryPressureSource?.cancel()
      memoryPressureSource = nil
    #endif
    stopInternal(emitStopped: false)
    methodChannel?.setMethodCallHandler(nil)
    eventChannel?.setStreamHandler(nil)
    methodChannel = nil
    eventChannel = nil
    eventSink = nil
  }

  // MARK: - FlutterStreamHandler

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  // MARK: - MethodChannel 路由

  private func matchesActiveSession(_ args: [String: Any]?) -> Bool {
    let sessionId = (args?["sessionId"] as? NSNumber)?.intValue
    return sessionId == nil || sessionId == activeSessionId
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "play":
      handlePlay(args: args, result: result)
    case "pause":
      if matchesActiveSession(args) {
        pauseActivePlayback()
      }
      result(nil)
    case "resume":
      if matchesActiveSession(args) {
        resumeActivePlayback()
      }
      result(nil)
    case "seek":
      let positionMs = (args?["positionMs"] as? NSNumber)?.int64Value ?? 0
      if matchesActiveSession(args) {
        seekActivePlayback(toMs: positionMs, keepPausedIfCompleted: true)
      }
      result(nil)
    case "stop":
      if matchesActiveSession(args) {
        stopInternal(emitStopped: true)
      }
      result(nil)
    case "getCacheSize":
      ioQueue.async { [weak self] in
        let size = self?.cache.cacheSizeBytes() ?? 0
        DispatchQueue.main.async { result(NSNumber(value: size)) }
      }
    case "clearCache":
      ioQueue.async { [weak self] in
        self?.cache.clearCache()
        DispatchQueue.main.async { result(nil) }
      }
    case "exportCachedFile":
      let cacheKey = (args?["cacheKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let destPath = (args?["destPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !cacheKey.isEmpty, !destPath.isEmpty else {
        result(false)
        return
      }
      ioQueue.async { [weak self] in
        let ok = self?.cache.exportCachedFile(
          for: cacheKey,
          to: URL(fileURLWithPath: destPath)
        ) ?? false
        DispatchQueue.main.async { result(ok) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handlePlay(args: [String: Any]?, result: @escaping FlutterResult) {
    let sessionId = (args?["sessionId"] as? NSNumber)?.intValue ?? 0
    let rawUrl = (args?["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let cacheKey = (args?["cacheKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let mimeType = (args?["mimeType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let fileExtension = (args?["extension"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = (args?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let subtitle = (args?["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let headers = (args?["headers"] as? [String: String]) ?? [:]
    let allowedCredentialDomains = (args?["allowedCredentialDomains"] as? [String])?
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty } ?? []
    let allowedCredentialExactHosts = (args?["allowedCredentialExactHosts"] as? [String])?
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty } ?? []

    guard sessionId > 0, let remoteURL = URL(string: rawUrl), !cacheKey.isEmpty else {
      result(
        FlutterError(
          code: "INVALID_ARGS",
          message: "缺少播放会话、链接或缓存键",
          details: nil
        )
      )
      return
    }

    stopInternal(emitStopped: false, clearSystemControls: false)

    #if os(iOS)
      if let coordinator = Self.audioSessionCoordinator {
        coordinator.audioPlayerDidStart { [weak self] in
          DispatchQueue.main.async {
            self?.pauseActivePlayback()
          }
        }
      } else {
        configureIOSAudioSession()
      }
    #endif

    activeSessionId = sessionId
    activeCacheKey = cacheKey
    activeTitle = (title?.isEmpty == false) ? title! : "音频"
    activeSubtitle = (subtitle?.isEmpty == false) ? subtitle! : "FNGA"
    wantPlaying = true
    fngaPlayerLog("play session=\(sessionId) key=\(fngaPlayerShortKey(cacheKey)) title=\(activeTitle) url=\(fngaPlayerSanitizeURL(remoteURL))")

    emitState("loading")
    setupRemoteCommands()
    updateNowPlayingInfo(isPlaying: false)
    result(nil)

    ioQueue.async { [weak self] in
      guard let self else { return }
      let lease = self.cache.acquireLease(for: cacheKey, policy: .audio)
      let hit = self.cache.lookupComplete(for: cacheKey, policy: .audio)
      let preparedLoader: StreamingPlayerResourceLoader?
      let preparedAsset: AVURLAsset
      var preparedInMemoryLoader: InMemoryPlayerResourceLoader?

      if let hit, let cached = self.makeCachedAsset(hit: hit, cacheKey: cacheKey) {
        preparedAsset = cached.asset
        preparedInMemoryLoader = cached.inMemoryLoader
        preparedLoader = nil
      } else {
        let streaming = self.makeStreamingAsset(
          sessionId: sessionId,
          remoteURL: remoteURL,
          cacheKey: cacheKey,
          headers: headers,
          allowedCredentialDomains: allowedCredentialDomains,
          allowedCredentialExactHosts: allowedCredentialExactHosts,
          fileExtension: fileExtension,
          mimeType: mimeType
        )
        preparedAsset = streaming.asset
        preparedLoader = streaming.loader
      }

      DispatchQueue.main.async { [weak self] in
        guard let self else {
          preparedLoader?.cancel()
          lease.releaseOnce()
          return
        }
        guard self.activeSessionId == sessionId else {
          preparedLoader?.cancel()
          lease.releaseOnce()
          return
        }

        self.activeLease?.releaseOnce()
        self.activeLease = lease
        self.inMemoryLoader = preparedInMemoryLoader
        self.streamingLoader = preparedLoader
        if preparedLoader == nil {
          self.loaderBufferedRatio = 1.0
          self.loaderSupportsRange = true
          self.emitProgressSnapshot(
            ProgressSnapshot(
              sessionId: sessionId,
              positionMs: 0,
              bufferedMs: 0,
              durationMs: 0,
              bufferedRatio: 1.0,
              canSeek: true
            )
          )
        }

        let item = AVPlayerItem(asset: preparedAsset)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = avPlayer

        self.observe(player: avPlayer, item: item, sessionId: sessionId)
        if self.wantPlaying {
          avPlayer.play()
        }
      }
    }
  }

  private func makeCachedAsset(
    hit: PlayerCompleteCacheHit,
    cacheKey: String
  ) -> (asset: AVURLAsset, inMemoryLoader: InMemoryPlayerResourceLoader?)? {
    if let memoryData = hit.memoryData {
      let ext = hit.meta.fileExtension
      let memURL = URL(string: "\(InMemoryPlayerResourceLoader.scheme)://\(cacheKey).\(ext)")!
      let memAsset = AVURLAsset(url: memURL)
      let loader = InMemoryPlayerResourceLoader(data: memoryData, uti: hit.meta.uti)
      memAsset.resourceLoader.setDelegate(loader, queue: inMemoryLoaderQueue)
      return (memAsset, loader)
    }
    if let localURL = hit.fileURL {
      return (AVURLAsset(url: localURL), nil)
    }
    return nil
  }

  private func makeStreamingAsset(
    sessionId: Int,
    remoteURL: URL,
    cacheKey: String,
    headers: [String: String],
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String],
    fileExtension: String?,
    mimeType: String?
  ) -> (asset: AVURLAsset, loader: StreamingPlayerResourceLoader?) {
    guard let customURL = StreamingPlayerResourceLoader.customSchemeURL(for: remoteURL) else {
      return (AVURLAsset(url: remoteURL), nil)
    }
    let loader = StreamingPlayerResourceLoader(
      originalURL: remoteURL,
      cacheKey: cacheKey,
      policy: .audio,
      headers: headers,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts,
      preferredExtension: fileExtension,
      preferredMimeType: mimeType,
      cache: cache,
      coordinator: .shared,
      onBufferedUpdated: { [weak self] ratio, supportsRange in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          self.loaderBufferedRatio = ratio
          self.loaderSupportsRange = supportsRange
          self.emitProgress()
        }
      },
      onFatalError: { [weak self] error in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          self.reportFatalErrorOnce(error, sessionId: sessionId)
        }
      }
    )
    let asset = AVURLAsset(url: customURL)
    asset.resourceLoader.setDelegate(loader, queue: loader.loaderQueue)
    return (asset, loader)
  }

  private func observe(player: AVPlayer, item: AVPlayerItem, sessionId: Int) {
    itemObservations = [
      item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          switch observedItem.status {
          case .readyToPlay:
            self.hasReportedReady = true
            self.isCompleted = false
            self.emitProgress()
            self.emitState(self.wantPlaying ? "playing" : "paused")
            self.updateNowPlayingInfo(isPlaying: self.wantPlaying)
          case .failed:
            self.reportFatalErrorOnce(self.mapAVError(observedItem.error), sessionId: sessionId)
          case .unknown:
            break
          @unknown default:
            break
          }
        }
      },
      player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId, self.hasReportedReady, !self.isCompleted
          else { return }
          switch observedPlayer.timeControlStatus {
          case .playing:
            if self.emitState("playing") {
              self.updateNowPlayingInfo(isPlaying: true)
            }
          case .paused:
            if self.emitState("paused") {
              self.updateNowPlayingInfo(isPlaying: false)
            }
          case .waitingToPlayAtSpecifiedRate:
            self.emitProgress()
          @unknown default:
            break
          }
        }
      },
      item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] _, _ in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId, !self.isFullyCachedSession else {
            return
          }
          self.emitProgress()
        }
      },
      item.observe(\.duration, options: [.new]) { [weak self] _, _ in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          self.emitProgress()
          self.updateNowPlayingInfo(isPlaying: self.wantPlaying && !self.isCompleted)
        }
      },
    ]

    itemNotificationObservers = [
      NotificationCenter.default.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime,
        object: item,
        queue: .main
      ) { [weak self] _ in
        guard let self, self.activeSessionId == sessionId else { return }
        self.isCompleted = true
        self.wantPlaying = false
        #if os(iOS)
          Self.audioSessionCoordinator?.audioPlayerDidPause()
        #endif
        self.emitCompletedProgress(sessionId: sessionId)
        self.emitState("completed")
        self.updateNowPlayingInfo(isPlaying: false)
      },
      NotificationCenter.default.addObserver(
        forName: .AVPlayerItemFailedToPlayToEndTime,
        object: item,
        queue: .main
      ) { [weak self] notification in
        guard let self, self.activeSessionId == sessionId else { return }
        let nsError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        self.reportFatalErrorOnce(self.mapAVError(nsError), sessionId: sessionId)
      },
    ]

    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
      queue: .main
    ) { [weak self] _ in
      guard let self, self.activeSessionId == sessionId else { return }
      self.emitProgress()
    }
  }

  private func stopInternal(emitStopped: Bool, clearSystemControls: Bool = true) {
    let previousSessionId = activeSessionId
    let previousLease = activeLease
    activeSessionId = 0
    activeCacheKey = nil
    activeLease = nil
    hasReportedReady = false
    isCompleted = false
    wantPlaying = false
    hasReportedError = false
    loaderBufferedRatio = nil
    loaderSupportsRange = false
    lastEmittedProgress = nil
    lastEmittedState = nil
    #if os(iOS)
      interruptedSessionId = nil
      shouldResumeAfterInterruption = false
    #endif

    for observation in itemObservations {
      observation.invalidate()
    }
    itemObservations.removeAll()

    for observer in itemNotificationObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    itemNotificationObservers.removeAll()

    if let timeObserver, let player {
      player.removeTimeObserver(timeObserver)
    }
    timeObserver = nil

    player?.pause()
    player?.replaceCurrentItem(with: nil)
    player = nil

    streamingLoader?.cancel()
    streamingLoader = nil
    inMemoryLoader = nil
    previousLease?.releaseOnce()

    if clearSystemControls {
      #if os(iOS)
        Self.audioSessionCoordinator?.audioPlayerDidStop()
      #endif
      teardownRemoteCommands()
      clearNowPlayingInfo()
    }

    if emitStopped && previousSessionId > 0 {
      fngaPlayerLog("stop session=\(previousSessionId)")
      emitEvent([
        "type": "state",
        "sessionId": previousSessionId,
        "state": "stopped",
      ])
    }
  }

  // MARK: - 统一播放控制与系统播控中心（NowPlaying / RemoteCommand）

  private func pauseActivePlayback(clearInterruptionState: Bool = true) {
    guard activeSessionId > 0 else { return }
    #if os(iOS)
      if clearInterruptionState {
        interruptedSessionId = nil
        shouldResumeAfterInterruption = false
      }
    #endif
    fngaPlayerLog("pause session=\(activeSessionId)")
    wantPlaying = false
    player?.pause()
    #if os(iOS)
      Self.audioSessionCoordinator?.audioPlayerDidPause()
    #endif
    if hasReportedReady && !isCompleted {
      emitState("paused")
    }
    updateNowPlayingInfo(isPlaying: false)
  }

  private func resumeActivePlayback() {
    guard activeSessionId > 0, let player else { return }
    #if os(iOS)
      interruptedSessionId = nil
      shouldResumeAfterInterruption = false
      if let coordinator = Self.audioSessionCoordinator {
        coordinator.audioPlayerDidStart { [weak self] in
          DispatchQueue.main.async {
            self?.pauseActivePlayback()
          }
        }
      } else {
        configureIOSAudioSession()
      }
    #endif
    fngaPlayerLog("resume session=\(activeSessionId) fromCompleted=\(isCompleted)")
    wantPlaying = true
    if isCompleted {
      isCompleted = false
      player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
        guard let self, self.wantPlaying else { return }
        self.player?.play()
        self.updateNowPlayingInfo(isPlaying: true)
      }
    } else {
      player.play()
    }
    emitState("playing")
    updateNowPlayingInfo(isPlaying: true)
  }

  private func seekActivePlayback(toMs positionMs: Int64, keepPausedIfCompleted: Bool) {
    guard activeSessionId > 0, let player else { return }
    let clampedMs = max(0, positionMs)
    fngaPlayerLog("seek session=\(activeSessionId) to=\(clampedMs)ms")
    let target = CMTime(value: clampedMs, timescale: 1000)
    if isCompleted && keepPausedIfCompleted {
      isCompleted = false
      wantPlaying = false
      player.pause()
    }
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      guard let self else { return }
      self.emitProgress()
      self.updateNowPlayingInfo(isPlaying: self.wantPlaying && !self.isCompleted)
    }
  }

  private func setupRemoteCommands() {
    if !remoteCommandTargets.isEmpty {
      return
    }
    let center = MPRemoteCommandCenter.shared()
    center.nextTrackCommand.isEnabled = false
    center.previousTrackCommand.isEnabled = false

    func bind(
      _ command: MPRemoteCommand,
      _ action: @escaping (PlayerPlugin, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
      command.isEnabled = true
      let target = command.addTarget { [weak self] event in
        guard let self, self.activeSessionId > 0 else { return .noActionableNowPlayingItem }
        return action(self, event)
      }
      remoteCommandTargets.append((command, target))
    }

    func bindAction(_ command: MPRemoteCommand, _ action: @escaping (PlayerPlugin) -> Void) {
      bind(command) { plugin, _ in
        action(plugin)
        return .success
      }
    }

    bindAction(center.playCommand) { $0.resumeActivePlayback() }
    bindAction(center.pauseCommand) { $0.pauseActivePlayback() }
    bindAction(center.togglePlayPauseCommand) { plugin in
      if plugin.wantPlaying && !plugin.isCompleted {
        plugin.pauseActivePlayback()
      } else {
        plugin.resumeActivePlayback()
      }
    }
    bindAction(center.stopCommand) { $0.stopInternal(emitStopped: true) }
    bind(center.changePlaybackPositionCommand) { plugin, event in
      guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .noActionableNowPlayingItem
      }
      plugin.seekActivePlayback(
        toMs: Int64(max(0, positionEvent.positionTime) * 1000.0),
        keepPausedIfCompleted: false
      )
      return .success
    }
  }

  private func teardownRemoteCommands() {
    for (command, target) in remoteCommandTargets {
      command.removeTarget(target)
      command.isEnabled = false
    }
    remoteCommandTargets.removeAll()
  }

  private func updateNowPlayingInfo(isPlaying: Bool) {
    guard activeSessionId > 0 else { return }
    let durationSec = player?.currentItem.map { cmTimeSeconds($0.duration) } ?? 0
    let positionSec = player.map { cmTimeSeconds($0.currentTime()) } ?? 0
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: activeTitle,
      MPMediaItemPropertyArtist: activeSubtitle,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: positionSec,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
    ]
    if durationSec > 0 {
      info[MPMediaItemPropertyPlaybackDuration] = durationSec
    }
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
    #if os(macOS)
      center.playbackState = isPlaying ? .playing : .paused
    #endif
  }

  private func clearNowPlayingInfo() {
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    #if os(macOS)
      center.playbackState = .stopped
    #endif
  }

  private func emitProgress() {
    guard activeSessionId > 0, let player, let item = player.currentItem else { return }
    let durationSec = cmTimeSeconds(item.duration)
    let positionSec = cmTimeSeconds(player.currentTime())
    let durationMs = durationSec > 0 ? Int64(durationSec * 1000.0) : 0
    let positionMs = durationMs > 0
      ? min(durationMs, max(0, Int64(positionSec * 1000.0)))
      : max(0, Int64(positionSec * 1000.0))

    let fullyCached = isFullyCachedSession
    let bufferedMs: Int64
    if fullyCached && durationMs > 0 {
      bufferedMs = durationMs
    } else {
      var loadedSec: Double = 0
      for value in item.loadedTimeRanges {
        let range = value.timeRangeValue
        let end = cmTimeSeconds(range.start) + cmTimeSeconds(range.duration)
        if end > loadedSec {
          loadedSec = end
        }
      }
      if durationMs > 0 {
        bufferedMs = min(durationMs, max(positionMs, Int64(loadedSec * 1000.0)))
      } else {
        bufferedMs = max(0, Int64(loadedSec * 1000.0))
      }
    }

    let bufferedRatio: Double?
    if fullyCached {
      bufferedRatio = 1.0
    } else if durationMs > 0 {
      let timeRatio = min(1.0, max(0.0, Double(bufferedMs) / Double(durationMs)))
      bufferedRatio = max(timeRatio, loaderBufferedRatio ?? 0.0)
    } else {
      bufferedRatio = loaderBufferedRatio
    }

    let canSeek = durationMs > 0
      && (fullyCached || loaderSupportsRange || !item.seekableTimeRanges.isEmpty)

    emitProgressSnapshot(
      ProgressSnapshot(
        sessionId: activeSessionId,
        positionMs: positionMs,
        bufferedMs: bufferedMs,
        durationMs: durationMs,
        bufferedRatio: bufferedRatio,
        canSeek: canSeek
      )
    )
  }

  private func emitProgressSnapshot(_ snapshot: ProgressSnapshot) {
    if snapshot == lastEmittedProgress { return }
    lastEmittedProgress = snapshot
    var payload: [String: Any] = [
      "type": "progress",
      "sessionId": snapshot.sessionId,
      "positionMs": snapshot.positionMs,
      "bufferedMs": snapshot.bufferedMs,
      "durationMs": snapshot.durationMs,
      "canSeek": snapshot.canSeek,
    ]
    if let ratio = snapshot.bufferedRatio {
      payload["bufferedRatio"] = ratio
    }
    emitEvent(payload)
  }

  private func emitCompletedProgress(sessionId: Int) {
    let durationSec = player?.currentItem.map { cmTimeSeconds($0.duration) } ?? 0
    let currentSec = player.map { cmTimeSeconds($0.currentTime()) } ?? 0
    let finalMs = Int64(max(durationSec, currentSec) * 1000.0)
    emitProgressSnapshot(
      ProgressSnapshot(
        sessionId: sessionId,
        positionMs: finalMs,
        bufferedMs: finalMs,
        durationMs: finalMs,
        bufferedRatio: 1.0,
        canSeek: finalMs > 0
      )
    )
  }

  @discardableResult
  private func emitState(_ state: String) -> Bool {
    guard activeSessionId > 0 else { return false }
    if let last = lastEmittedState, last.0 == activeSessionId, last.1 == state {
      return false
    }
    lastEmittedState = (activeSessionId, state)
    emitEvent([
      "type": "state",
      "sessionId": activeSessionId,
      "state": state,
    ])
    return true
  }

  private func reportFatalErrorOnce(_ error: PlayerStructuredError, sessionId: Int) {
    guard !hasReportedError else { return }
    hasReportedError = true
    var payload: [String: Any] = [
      "type": "error",
      "sessionId": sessionId,
      "code": error.code,
    ]
    if let status = error.httpStatus {
      payload["httpStatus"] = status
    }
    emitEvent(payload)
  }

  private func emitEvent(_ payload: [String: Any]) {
    if Thread.isMainThread {
      eventSink?(payload)
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.eventSink?(payload)
      }
    }
  }

  private func cmTimeSeconds(_ time: CMTime) -> Double {
    guard time.isValid && !time.isIndefinite else { return 0 }
    let sec = CMTimeGetSeconds(time)
    return sec.isFinite && sec > 0 ? sec : 0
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

  #if os(iOS)
    private func configureIOSAudioSession() {
      let session = AVAudioSession.sharedInstance()
      try? session.setCategory(.playback, mode: .default)
      try? session.setActive(true)
    }

    private func handleAudioSessionInterruption(_ notification: Notification) {
      guard activeSessionId > 0,
        let info = notification.userInfo,
        let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: typeRaw)
      else {
        return
      }
      switch type {
      case .began:
        let wasPlaying = wantPlaying && !isCompleted
        interruptedSessionId = activeSessionId
        shouldResumeAfterInterruption = wasPlaying
        fngaPlayerLog("iOS audio interruption began session=\(activeSessionId) wasPlaying=\(wasPlaying)")
        if wasPlaying {
          pauseActivePlayback(clearInterruptionState: false)
        }
      case .ended:
        let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
        let shouldResume =
          options.contains(.shouldResume)
          && shouldResumeAfterInterruption
          && interruptedSessionId == activeSessionId
          && !wantPlaying
          && !isCompleted
        interruptedSessionId = nil
        shouldResumeAfterInterruption = false
        fngaPlayerLog("iOS audio interruption ended shouldResume=\(shouldResume)")
        if shouldResume {
          resumeActivePlayback()
        }
      @unknown default:
        break
      }
    }

    private func handleAudioRouteChange(_ notification: Notification) {
      guard activeSessionId > 0,
        let info = notification.userInfo,
        let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
        let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw)
      else {
        return
      }
      if reason == .oldDeviceUnavailable && wantPlaying {
        fngaPlayerLog("iOS audio output disconnected, auto pausing")
        pauseActivePlayback()
      }
    }
  #endif
}
