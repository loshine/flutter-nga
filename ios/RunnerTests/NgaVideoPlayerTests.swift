import AVFoundation
import CoreMedia
import CoreVideo
import Flutter
import Foundation
import Testing
import UIKit

@testable import Runner

@MainActor
private final class StubTextureRegistry: NSObject, FlutterTextureRegistry {
  private var nextId: Int64 = 1
  private(set) var registeredTextures: [Int64: any FlutterTexture] = [:]
  private(set) var unregisteredIds: [Int64] = []
  private(set) var frameAvailableIds: [Int64] = []

  func register(_ texture: any FlutterTexture) -> Int64 {
    let id = nextId
    nextId += 1
    registeredTextures[id] = texture
    return id
  }

  func textureFrameAvailable(_ textureId: Int64) {
    frameAvailableIds.append(textureId)
  }

  func unregisterTexture(_ textureId: Int64) {
    unregisteredIds.append(textureId)
    registeredTextures.removeValue(forKey: textureId)
  }
}

@MainActor
private final class StubDisplayLink: NgaVideoDisplayLink {
  var running = false
  var duration: CFTimeInterval = 1.0 / 60.0
  private(set) var invalidated = false
  private let callback: @MainActor () -> Void

  init(callback: @escaping @MainActor () -> Void) {
    self.callback = callback
  }

  func invalidate() {
    invalidated = true
    running = false
  }

  func fire() {
    guard running, !invalidated else { return }
    callback()
  }
}

@MainActor
private final class StubDisplayLinkFactory: NgaVideoDisplayLinkFactory {
  private(set) var createdLinks: [StubDisplayLink] = []

  var lastLink: StubDisplayLink? { createdLinks.last }

  func makeDisplayLink(
    viewProvider: NgaVideoViewProvider,
    callback: @escaping @MainActor () -> Void
  ) -> NgaVideoDisplayLink {
    let link = StubDisplayLink(callback: callback)
    createdLinks.append(link)
    return link
  }
}

@MainActor
private final class StubViewProvider: NgaVideoViewProvider {
  let flutterViewController: UIViewController?
  var flutterLayer: CALayer? { flutterViewController?.view.layer }

  init(viewController: UIViewController? = nil) {
    self.flutterViewController = viewController
  }
}

private final class StubAssetProvider: NgaVideoAssetProvider {
  var mapping: [String: URL] = [:]

  func url(forAsset asset: String, fromPackage package: String?) -> URL? {
    let key = package.map { "\($0)::\(asset)" } ?? asset
    return mapping[key]
  }
}

@MainActor
private final class StubPixelBufferSource: NgaPixelBufferSource {
  var rawVideoOutput: AVPlayerItemVideoOutput? { nil }
  var hasNewFrame = false
  var nextPixelBuffer: CVPixelBuffer?

  func itemTime(forHostTime hostTimeInSeconds: CFTimeInterval) -> CMTime {
    CMTime(seconds: hostTimeInSeconds, preferredTimescale: 600)
  }

  func hasNewPixelBuffer(forItemTime itemTime: CMTime) -> Bool {
    hasNewFrame
  }

  func copyPixelBuffer(
    forItemTime itemTime: CMTime,
    itemTimeForDisplay outItemTimeForDisplay: UnsafeMutablePointer<CMTime>?
  ) -> CVPixelBuffer? {
    nextPixelBuffer
  }
}

private final class FakeAudioSessionController: NgaAudioSessionControlling {
  var category: AVAudioSession.Category = .soloAmbient
  var categoryOptions: AVAudioSession.CategoryOptions = []
  var setCategoryCalls: [(AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)] = []
  var setActiveCalls: [(Bool, AVAudioSession.SetActiveOptions)] = []

  func setCategory(
    _ category: AVAudioSession.Category,
    mode: AVAudioSession.Mode,
    options: AVAudioSession.CategoryOptions
  ) throws {
    self.category = category
    self.categoryOptions = options
    setCategoryCalls.append((category, mode, options))
  }

  func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
    setActiveCalls.append((active, options))
  }
}

private final class StubBinaryMessenger: NSObject, FlutterBinaryMessenger {
  func send(onChannel channel: String, message: Data?) {}
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply? = nil) {}
  func setMessageHandlerOnChannel(_ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler? = nil) -> FlutterBinaryMessengerConnection { 0 }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}

private func makePixelBuffer() -> CVPixelBuffer? {
  var buffer: CVPixelBuffer?
  CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer)
  return buffer
}

private func createTempTinyMP4(
  transform: CGAffineTransform = .identity,
  width: Int = 16,
  height: Int = 16
) async throws -> URL {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("fnga_video_test_\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let outputURL = dir.appendingPathComponent("sample.mp4")

  let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
  let settings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
  ]
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
  input.transform = transform
  input.expectsMediaDataInRealTime = false
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
    ]
  )
  writer.add(input)
  writer.startWriting()
  writer.startSession(atSourceTime: .zero)

  var pb: CVPixelBuffer?
  CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
  if let pb {
    while !input.isReadyForMoreMediaData {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    adaptor.append(pb, withPresentationTime: .zero)
    while !input.isReadyForMoreMediaData {
      try await Task.sleep(nanoseconds: 5_000_000)
    }
    adaptor.append(pb, withPresentationTime: CMTime(value: 1, timescale: 10))
  }
  input.markAsFinished()
  await writer.finishWriting()
  return outputURL
}

@MainActor
@Suite(.serialized)
struct NgaVideoPlayerTests {

  private func makePlugin(
    maxActiveInstances: Int = 6,
    viewController: UIViewController? = nil
  ) -> (
    plugin: NgaVideoPlayerPlugin,
    registry: StubTextureRegistry,
    displayLinkFactory: StubDisplayLinkFactory,
    assetProvider: StubAssetProvider,
    events: BoxedEvents
  ) {
    let registry = StubTextureRegistry()
    let displayLinkFactory = StubDisplayLinkFactory()
    let assetProvider = StubAssetProvider()
    let viewProvider = StubViewProvider(viewController: viewController)
    let events = BoxedEvents()

    let plugin = NgaVideoPlayerPlugin(
      messenger: StubBinaryMessenger(),
      textureRegistry: registry,
      viewProvider: viewProvider,
      assetProvider: assetProvider,
      displayLinkFactory: displayLinkFactory,
      cache: PlayerCacheStore.shared,
      streamingCoordinator: StreamingCacheCoordinator.shared,
      maxActiveInstances: maxActiveInstances
    )
    _ = plugin.onListen(withArguments: nil) { raw in
      if let dict = raw as? [String: Any] {
        events.items.append(dict)
      }
    }
    return (plugin, registry, displayLinkFactory, assetProvider, events)
  }

  private final class BoxedEvents {
    var items: [[String: Any]] = []
  }

  @Test func textureThreadSafetyAndUnregisterBehavior() async throws {
    nonisolated(unsafe) var unregisteredCalledOnMain = false
    let texture = NgaVideoTexture()
    let expectation = AsyncFlag()

    texture.setOnUnregistered {
      unregisteredCalledOnMain = Thread.isMainThread
      expectation.mark()
    }

    #expect(texture.copyPixelBuffer() == nil)
    let pb1 = try #require(makePixelBuffer())
    #expect(texture.updatePixelBuffer(pb1))

    // 模拟 Raster 线程读取与主线程写入并发执行
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        for _ in 0..<200 {
          if let retained = texture.copyPixelBuffer() {
            let _ = retained.takeRetainedValue()
          }
        }
      }
      group.addTask { @MainActor in
        for _ in 0..<200 {
          if let next = makePixelBuffer() {
            _ = texture.updatePixelBuffer(next)
          }
        }
      }
    }

    // 模拟 Raster 线程触发 onTextureUnregistered
    await Task.detached {
      texture.onTextureUnregistered(texture)
    }.value

    #expect(texture.unregistered)
    #expect(!texture.hasPixelBuffer)
    #expect(texture.copyPixelBuffer() == nil)
    #expect(!texture.updatePixelBuffer(pb1))

    try await expectation.wait(timeoutSeconds: 2.0)
    #expect(unregisteredCalledOnMain)
  }

  @Test func standardizedTrackTransformAll8Orientations() {
    let size = CGSize(width: 800, height: 600)
    let tUp = ngaStandardizedTrackTransform(transform: .identity, size: size)
    #expect(tUp.tx == 0 && tUp.ty == 0)

    let tDown = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0),
      size: size
    )
    #expect(tDown.tx == 800 && tDown.ty == 600)

    let tLeft = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0),
      size: size
    )
    #expect(tLeft.tx == 0 && tLeft.ty == 800)

    let tRight = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0),
      size: size
    )
    #expect(tRight.tx == 600 && tRight.ty == 0)

    let tUpMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 0, ty: 0),
      size: size
    )
    #expect(tUpMirrored.tx == 800 && tUpMirrored.ty == 0)

    let tDownMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0),
      size: size
    )
    #expect(tDownMirrored.tx == 0 && tDownMirrored.ty == 600)

    let tLeftMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: 0, ty: 0),
      size: size
    )
    #expect(tLeftMirrored.tx == 600 && tLeftMirrored.ty == 800)

    let tRightMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0),
      size: size
    )
    #expect(tRightMirrored.tx == 0 && tRightMirrored.ty == 0)

    #expect(!ngaVideoFrameDurationIsValid(.zero))
    #expect(!ngaVideoFrameDurationIsValid(.indefinite))
    #expect(ngaVideoFrameDurationIsValid(CMTime(value: 1, timescale: 30)))
  }

  @Test func waitingForFrameInitialAndPausedSeekBehavior() async throws {
    let env = makePlugin()
    defer { env.plugin.dispose() }

    let source = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/nonexistent.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: false,
      accountEpoch: 0
    )
    let player = try #require(env.plugin.createPlayerInstance(source: source))
    let link = try #require(env.displayLinkFactory.lastLink)
    let pixelSource = StubPixelBufferSource()

    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: pixelSource, startWaitingForFrame: true)
    #expect(player.waitingForFrame)
    #expect(link.running)

    // 没有新帧时保留原有状态与缓冲，不停止 DisplayLink
    link.fire()
    #expect(player.waitingForFrame)
    #expect(link.running)

    // 首帧到达后在暂停状态下自动停止 DisplayLink 并通知纹理更新
    let firstFrame = try #require(makePixelBuffer())
    pixelSource.hasNewFrame = true
    pixelSource.nextPixelBuffer = firstFrame
    link.fire()

    #expect(!player.waitingForFrame)
    #expect(!link.running)
    #expect(env.registry.frameAvailableIds == [player.textureId])
    let retained1 = try #require(player.texture.copyPixelBuffer())
    retained1.release()

    // 暂停 Seek 后重新进入 waitingForFrame，同时保留上一帧避免黑屏闪烁
    pixelSource.hasNewFrame = false
    player.enableWaitingForFrame()
    #expect(player.waitingForFrame)
    #expect(link.running)
    let preserved = try #require(player.texture.copyPixelBuffer())
    preserved.release()

    // 新帧到达后收敛
    pixelSource.hasNewFrame = true
    pixelSource.nextPixelBuffer = try #require(makePixelBuffer())
    link.fire()
    #expect(!player.waitingForFrame)
    #expect(!link.running)
  }

  @Test func twoPhaseCreatePrepareEmitsInitializedOnceAndHandlesLoopingAndLayer() async throws {
    let mp4URL = try await createTempTinyMP4(
      transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0),
      width: 32,
      height: 16
    )
    defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }

    let vc = UIViewController()
    vc.view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let env = makePlugin(viewController: vc)
    defer { env.plugin.dispose() }

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: [
          "sourceType": "file",
          "uri": mp4URL.absoluteString,
          "mixWithOthers": true,
          "accountEpoch": 1,
        ]
      )
    ) { res in
      createResult = res
    }
    let createdMap = try #require(createResult as? [String: Any])
    let playerId = try #require(createdMap["playerId"] as? Int)
    let generation = try #require(createdMap["generation"] as? Int64)

    // 两阶段 create 阶段绝不发射任何事件
    #expect(env.events.items.isEmpty)

    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "prepare",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }

    // 等待 AVPlayerItem readyToPlay + track composition 加载
    let deadline = Date().addingTimeInterval(5.0)
    while Date() < deadline {
      if env.events.items.contains(where: { ($0["type"] as? String) == "initialized" }) {
        break
      }
      try await Task.sleep(nanoseconds: 20_000_000)
    }

    let initializedEvents = env.events.items.filter { ($0["type"] as? String) == "initialized" }
    #expect(initializedEvents.count == 1)
    let initPayload = try #require(initializedEvents.first)
    #expect((initPayload["playerId"] as? Int) == playerId)
    #expect((initPayload["generation"] as? Int64) == generation)
    #expect((initPayload["rotationCorrection"] as? Int) == 0)
    #expect(((initPayload["width"] as? Double) ?? 0) == 16)
    #expect(((initPayload["height"] as? Double) ?? 0) == 32)

    let instance = try #require(env.plugin.players[playerId])
    #expect(instance.playerLayer?.superlayer === vc.view.layer)
    #expect(instance.player?.currentItem?.videoComposition != nil)

    // 循环模式下触发播放结束通知时，item.seek 完成回调必须安全切回主线程且不发射 completed
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "setLooping",
        arguments: ["playerId": playerId, "generation": generation, "looping": true]
      )
    ) { _ in }
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "play",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }
    let item = try #require(instance.player?.currentItem)
    NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
    try await Task.sleep(nanoseconds: 100_000_000)
    #expect(!env.events.items.contains(where: { ($0["type"] as? String) == "completed" }))

    // 非循环模式下触发播放结束通知时发射 completed 且停止播放意图
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "setLooping",
        arguments: ["playerId": playerId, "generation": generation, "looping": false]
      )
    ) { _ in }
    NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
    #expect(env.events.items.contains(where: { ($0["type"] as? String) == "completed" }))
    #expect(!instance.wantsPlay)

    // dispose 后移除隐藏 AVPlayerLayer 并注销纹理
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "dispose",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }
    #expect(instance.playerLayer == nil)
    #expect(env.registry.unregisteredIds.contains(instance.textureId))
  }

  @Test func contentUriEmitsStructuredUnsupportedFormatInPrepare() throws {
    let env = makePlugin()
    defer { env.plugin.dispose() }

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: [
          "sourceType": "contentUri",
          "uri": "content://media/external/video/media/42",
          "mixWithOthers": false,
          "accountEpoch": 0,
        ]
      )
    ) { res in
      createResult = res
    }
    let createdMap = try #require(createResult as? [String: Any])
    let playerId = try #require(createdMap["playerId"] as? Int)
    let generation = try #require(createdMap["generation"] as? Int64)
    #expect(env.events.items.isEmpty)

    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "prepare",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }

    let errEvent = try #require(env.events.items.last)
    #expect((errEvent["type"] as? String) == "error")
    #expect((errEvent["playerId"] as? Int) == playerId)
    #expect((errEvent["generation"] as? Int64) == generation)
    #expect((errEvent["code"] as? String) == "unsupported_format")
  }

  @Test func instanceCapEvictsOldestPausedAndPreservesPlaying() throws {
    let env = makePlugin(maxActiveInstances: 6)
    defer { env.plugin.dispose() }

    func makeSource(epoch: Int = 0) -> NgaVideoCreationSource {
      NgaVideoCreationSource(
        sourceType: .file,
        uri: "/tmp/test.mp4",
        asset: nil,
        package: nil,
        cacheKey: nil,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        mimeType: nil,
        fileExtension: nil,
        formatHint: nil,
        mixWithOthers: true,
        accountEpoch: epoch
      )
    }

    let p1 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    let p2 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    let p3 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    let p4 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    let p5 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    let p6 = try #require(env.plugin.createPlayerInstance(source: makeSource()))

    // 让最早的 p1 处于播放意图状态，p2 是最久未播放的暂停实例
    p1.play()

    let p7 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    #expect(env.plugin.players.count == 6)
    #expect(env.plugin.players[p1.playerId] != nil)
    #expect(env.plugin.players[p2.playerId] == nil)
    #expect(p2.disposed)
    #expect(env.plugin.players[p3.playerId] != nil)
    #expect(env.plugin.players[p4.playerId] != nil)
    #expect(env.plugin.players[p5.playerId] != nil)
    #expect(env.plugin.players[p6.playerId] != nil)
    #expect(env.plugin.players[p7.playerId] != nil)

    // trimMemory 仅淘汰暂停实例
    env.plugin.trimMemory()
    #expect(env.plugin.players.count == 1)
    #expect(env.plugin.players[p1.playerId] != nil)
  }

  @Test func invalidateAccountDisposesOlderEpochsOnly() throws {
    let env = makePlugin()
    defer { env.plugin.dispose() }

    func makeSource(epoch: Int) -> NgaVideoCreationSource {
      NgaVideoCreationSource(
        sourceType: .file,
        uri: "/tmp/test.mp4",
        asset: nil,
        package: nil,
        cacheKey: nil,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        mimeType: nil,
        fileExtension: nil,
        formatHint: nil,
        mixWithOthers: true,
        accountEpoch: epoch
      )
    }

    let oldPlayer = try #require(env.plugin.createPlayerInstance(source: makeSource(epoch: 1)))
    let newPlayer = try #require(env.plugin.createPlayerInstance(source: makeSource(epoch: 2)))

    env.plugin.handleMethodCall(
      FlutterMethodCall(methodName: "invalidateAccount", arguments: ["accountEpoch": 2])
    ) { _ in }

    #expect(oldPlayer.disposed)
    #expect(env.plugin.players[oldPlayer.playerId] == nil)
    #expect(!newPlayer.disposed)
    #expect(env.plugin.players[newPlayer.playerId] != nil)
  }

  @Test func audioSessionCoordinatorRespectsMutedVideosAndInterruptions() {
    let fakeSession = FakeAudioSessionController()
    let center = NotificationCenter()
    let coordinator = AudioSessionCoordinator(
      sessionController: fakeSession,
      notificationCenter: center
    )

    var audioPauseCount = 0
    coordinator.audioPlayerDidStart {
      audioPauseCount += 1
    }
    #expect(fakeSession.category == .playback)
    #expect(fakeSession.setActiveCalls.count == 1)
    #expect(fakeSession.setActiveCalls.last?.0 == true)

    // 静音/混音视频起播不打断 NGA 音频
    var mutedInterruptionPaused = 0
    var mutedRoutePaused = 0
    var mutedResumed = 0
    coordinator.updateVideoState(
      playerId: 101,
      isPlaying: true,
      wantsPlay: true,
      isAudible: false,
      pauseForInterruption: { mutedInterruptionPaused += 1 },
      pauseForRouteChange: { mutedRoutePaused += 1 },
      resumeAfterInterruption: { mutedResumed += 1 }
    )
    #expect(audioPauseCount == 0)

    // 有声视频起播暂停 NGA 音频并保持 .playback 激活
    var audibleWantsPlay = true
    var audibleInterruptionPaused = 0
    var audibleRoutePaused = 0
    var audibleResumed = 0
    coordinator.updateVideoState(
      playerId: 102,
      isPlaying: true,
      wantsPlay: audibleWantsPlay,
      isAudible: true,
      pauseForInterruption: { audibleInterruptionPaused += 1 },
      pauseForRouteChange: {
        audibleWantsPlay = false
        audibleRoutePaused += 1
      },
      resumeAfterInterruption: { audibleResumed += 1 }
    )
    #expect(audioPauseCount == 1)
    #expect(coordinator.isPlaybackSessionActive)

    // 中断开始 -> 记录 wantsPlay=true 的视频并暂停；若期间某视频失去 wantsPlay，则结束时不恢复
    center.post(
      name: AVAudioSession.interruptionNotification,
      object: nil,
      userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
    )
    #expect(audibleInterruptionPaused == 1)
    #expect(mutedInterruptionPaused == 1)

    // 模拟 101 在中断期间被用户手动暂停（wantsPlay = false）
    coordinator.updateVideoState(
      playerId: 101,
      isPlaying: false,
      wantsPlay: false,
      isAudible: false,
      pauseForInterruption: { mutedInterruptionPaused += 1 },
      pauseForRouteChange: { mutedRoutePaused += 1 },
      resumeAfterInterruption: { mutedResumed += 1 }
    )

    center.post(
      name: AVAudioSession.interruptionNotification,
      object: nil,
      userInfo: [
        AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
        AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
      ]
    )
    #expect(audibleResumed == 1)
    #expect(mutedResumed == 0)

    // 耳机拔出（.oldDeviceUnavailable）仅暂停有声视频，不暂停静音视频
    coordinator.updateVideoState(
      playerId: 101,
      isPlaying: true,
      wantsPlay: true,
      isAudible: false,
      pauseForInterruption: { mutedInterruptionPaused += 1 },
      pauseForRouteChange: { mutedRoutePaused += 1 },
      resumeAfterInterruption: { mutedResumed += 1 }
    )
    center.post(
      name: AVAudioSession.routeChangeNotification,
      object: nil,
      userInfo: [
        AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
      ]
    )
    #expect(audibleRoutePaused == 1)
    #expect(mutedRoutePaused == 0)

    // 全部有声实例注销后，以 notifyOthersOnDeactivation 释放会话
    coordinator.unregisterVideo(playerId: 102)
    #expect(!coordinator.isPlaybackSessionActive)
    let lastActive = fakeSession.setActiveCalls.last
    #expect(lastActive?.0 == false)
    #expect(lastActive?.1 == [.notifyOthersOnDeactivation])
  }

  @Test @MainActor func videoPipControllerHandlesAsyncPossibleRestoreAndEvictionProtection() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_pip_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir)
    let registry = StubTextureRegistry()
    let displayLinks = StubDisplayLinkFactory()
    let vc = UIViewController()
    vc.loadViewIfNeeded()
    let viewProvider = StubViewProvider(viewController: vc)
    let plugin = NgaVideoPlayerPlugin(
      messenger: nil,
      textureRegistry: registry,
      viewProvider: viewProvider,
      assetProvider: StubAssetProvider(),
      displayLinkFactory: displayLinks,
      cache: cache,
      streamingCoordinator: StreamingCacheCoordinator(cache: cache),
      maxActiveInstances: 2
    )
    defer { plugin.dispose() }

    let fakeFactory = FakeIOSSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: plugin,
      driverFactory: fakeFactory,
      possibleTimeoutSeconds: 1.0,
      restoreTimeoutSeconds: 1.0
    )
    defer { pipController.dispose() }

    var emittedEvents: [[String: Any]] = []
    _ = pipController.onListen(withArguments: nil) { raw in
      if let map = raw as? [String: Any] {
        emittedEvents.append(map)
      }
    }

    let source = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/pip_demo.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: false,
      accountEpoch: 1
    )
    let player = try #require(plugin.createPlayerInstance(source: source))
    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    player.play()

    // 1. 预绑定自动进入配置
    pipController.handleSetAutoEnterConfig(
      enabled: true,
      playerId: player.playerId,
      width: 1280,
      height: 720
    )
    let driver = try #require(fakeFactory.lastDriver)
    #expect(driver.autoStartEnabled == true)

    // 2. isPictureInPicturePossible 尚未就绪时调用 enterPip，就绪后自动启动并回传 true
    var enterResult: Bool?
    pipController.handleEnterPip(
      playerId: player.playerId,
      width: 1280,
      height: 720
    ) { raw in
      enterResult = raw as? Bool
    }
    #expect(enterResult == nil)
    driver.simulatePossible(true)
    #expect(enterResult == true)
    #expect(driver.startCount == 1)

    // 3. 进入 PiP 后 DisplayLink 暂停且不受容量淘汰
    driver.simulateDidStart()
    #expect(player.isInPictureInPicture)
    #expect(displayLinks.lastLink?.running == false)
    #expect((emittedEvents.last?["active"] as? Bool) == true)

    _ = plugin.createPlayerInstance(source: source)
    _ = plugin.createPlayerInstance(source: source)
    #expect(plugin.player(for: player.playerId) != nil)

    // 4. 点击小窗还原触发 restoreRequested + completeRestore 握手，再 DidStop(restored)
    var restoreCompletedValue: Bool?
    driver.simulateRestoreRequested { ok in
      restoreCompletedValue = ok
    }
    #expect((emittedEvents.last?["type"] as? String) == "restoreRequested")
    pipController.handleMethodCall(
      FlutterMethodCall(
        methodName: "completeRestore",
        arguments: ["playerId": player.playerId, "restored": true]
      )
    ) { _ in }
    #expect(restoreCompletedValue == true)

    driver.simulateDidStop()
    #expect(!player.isInPictureInPicture)
    #expect((emittedEvents.last?["reason"] as? String) == "restored")
  }

  @Test @MainActor func videoPipControllerAppliesDeferredAutoEnterAfterPreviousPipStopsOrDisposes() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_pip_defer_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir)
    let registry = StubTextureRegistry()
    let displayLinks = StubDisplayLinkFactory()
    let hostContainer = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    let vc = UIViewController()
    vc.loadViewIfNeeded()
    vc.view.frame = hostContainer.bounds
    hostContainer.addSubview(vc.view)
    let viewProvider = StubViewProvider(viewController: vc)
    let plugin = NgaVideoPlayerPlugin(
      messenger: nil,
      textureRegistry: registry,
      viewProvider: viewProvider,
      assetProvider: StubAssetProvider(),
      displayLinkFactory: displayLinks,
      cache: cache,
      streamingCoordinator: StreamingCacheCoordinator(cache: cache),
      maxActiveInstances: 4
    )
    defer { plugin.dispose() }

    let fakeFactory = FakeIOSSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: plugin,
      driverFactory: fakeFactory,
      possibleTimeoutSeconds: 1.0,
      restoreTimeoutSeconds: 1.0
    )
    defer { pipController.dispose() }
    _ = pipController.onListen(withArguments: nil) { _ in }

    let source = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/dummy_defer.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: false,
      accountEpoch: 1
    )
    let playerA = try #require(plugin.createPlayerInstance(source: source))
    let playerB = try #require(plugin.createPlayerInstance(source: source))
    let playerC = try #require(plugin.createPlayerInstance(source: source))
    playerA.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    playerB.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    playerC.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())

    // 1. Player A 进入活跃 PiP，且隐藏层挂在 Flutter 宿主图层下方防白底残影
    pipController.handleEnterPip(playerId: playerA.playerId, width: 1280, height: 720) { _ in }
    let driverA = try #require(fakeFactory.lastDriver)
    let layerA = try #require(playerA.playerLayer)
    #expect(layerA.superlayer === hostContainer.layer)
    #expect(hostContainer.layer.sublayers?.first === layerA)
    driverA.simulatePossible(true)
    driverA.simulateDidStart()

    // 2. Player A 仍在 PiP 时收到 Player B 的自动进入配置，不得丢弃也不得提前拆掉 driverA
    pipController.handleSetAutoEnterConfig(
      enabled: true,
      playerId: playerB.playerId,
      width: 1280,
      height: 720
    )
    #expect(fakeFactory.makeCount == 1)
    #expect(driverA.autoStartEnabled == false)

    // 3. Player A 结束 PiP 后立即自动补绑 Player B 并开启自动进 PiP
    driverA.simulateDidStop()
    #expect(fakeFactory.makeCount == 2)
    let driverB = try #require(fakeFactory.lastDriver)
    #expect(driverB !== driverA)
    #expect(fakeFactory.lastPlayerLayer === playerB.playerLayer)
    #expect(driverB.autoStartEnabled == true)

    // 4. Player B 进 PiP 时收到 Player C 的自动进入配置，随后 Player B 被销毁 -> 立即补绑 Player C
    pipController.handleEnterPip(playerId: playerB.playerId, width: 1280, height: 720) { _ in }
    driverB.simulatePossible(true)
    driverB.simulateDidStart()
    pipController.handleSetAutoEnterConfig(
      enabled: true,
      playerId: playerC.playerId,
      width: 1280,
      height: 720
    )
    playerB.dispose()
    #expect(fakeFactory.makeCount == 3)
    #expect(fakeFactory.lastPlayerLayer === playerC.playerLayer)
    #expect(fakeFactory.lastDriver?.autoStartEnabled == true)
  }

  @Test func evictionEmitsErrorEventAndProtectsActiveFloatingOrPipInstance() throws {
    let vc = UIViewController()
    vc.loadViewIfNeeded()
    let env = makePlugin(maxActiveInstances: 2, viewController: vc)
    defer { env.plugin.dispose() }

    let fakeFactory = FakeIOSSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: env.plugin,
      driverFactory: fakeFactory
    )
    defer { pipController.dispose() }

    func makeSource() -> NgaVideoCreationSource {
      NgaVideoCreationSource(
        sourceType: .file,
        uri: "/tmp/evict_test.mp4",
        asset: nil,
        package: nil,
        cacheKey: nil,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        mimeType: nil,
        fileExtension: nil,
        formatHint: nil,
        mixWithOthers: true,
        accountEpoch: 1
      )
    }

    // 1. p1 注册为应用内浮窗/自动进入目标且最老（播放中），p2 较新（播放中）
    let p1 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    p1.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    p1.play()
    pipController.handleSetAutoEnterConfig(
      enabled: true,
      playerId: p1.playerId,
      width: 1280,
      height: 720
    )

    let p2 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    p2.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    p2.play()

    // 创建第 3 个实例触发 Round 2 淘汰：必须跳过受保护的 p1，淘汰 p2 并在销毁前发射结构化 error 事件
    let p3 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    #expect(!p1.disposed)
    #expect(env.plugin.player(for: p1.playerId) != nil)
    #expect(p2.disposed)
    #expect(env.plugin.player(for: p2.playerId) == nil)
    #expect(!p3.disposed)

    let p2Error = try #require(
      env.events.items.first {
        ($0["type"] as? String) == "error" && ($0["playerId"] as? Int) == p2.playerId
      }
    )
    #expect((p2Error["generation"] as? Int64) == p2.generation)
    #expect((p2Error["code"] as? String) == "playback_failed")
    #expect((p2Error["message"] as? String) == "视频实例因资源回收已释放，请重试")

    // 2. trimMemory 仅淘汰未受保护的暂停实例 p3 并发射 error，保留受保护实例 p1（即使暂停）
    p1.pause()
    p3.pause()
    env.plugin.trimMemory()
    #expect(!p1.disposed)
    #expect(p3.disposed)
    let p3Error = try #require(
      env.events.items.first {
        ($0["type"] as? String) == "error" && ($0["playerId"] as? Int) == p3.playerId
      }
    )
    #expect((p3Error["generation"] as? Int64) == p3.generation)
    #expect((p3Error["code"] as? String) == "playback_failed")

    // 3. 当容量被受保护实例占满（系统 PiP + 应用内浮窗，无任何可淘汰候选）时，create 拒绝新实例而非杀掉受保护播放器
    let p4 = try #require(env.plugin.createPlayerInstance(source: makeSource()))
    p4.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    p4.setInPictureInPicture(true)

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: ["sourceType": "file", "uri": "/tmp/overflow.mp4", "mixWithOthers": true]
      )
    ) { res in
      createResult = res
    }
    let flutterErr = try #require(createResult as? FlutterError)
    #expect(flutterErr.code == "playback_failed")
    #expect(!p1.disposed)
    #expect(!p4.disposed)
    #expect(env.plugin.players.count == 2)
  }

  @Test func audibleVideoPauseDeactivatesAudioSessionCoordinatorWhenIdle() throws {
    let fakeSession = FakeAudioSessionController()
    let center = NotificationCenter()
    let coordinator = AudioSessionCoordinator(
      sessionController: fakeSession,
      notificationCenter: center
    )

    let env = makePlugin()
    env.plugin.audioSessionCoordinator = coordinator
    defer { env.plugin.dispose() }

    let audibleSource = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/audible.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: false,
      accountEpoch: 1
    )
    let p1 = try #require(env.plugin.createPlayerInstance(source: audibleSource))
    p1.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())

    // 有声视频起播 -> 激活 .playback 音频会话
    p1.play()
    #expect(p1.isPlaying)
    #expect(p1.wantsPlay)
    #expect(coordinator.isPlaybackSessionActive)
    #expect(fakeSession.setActiveCalls.last?.0 == true)

    // 暂停唯一有声视频 -> 必须先置 isPlaying=false 再同步协调器，立即触发空闲反激活
    p1.pause()
    #expect(!p1.isPlaying)
    #expect(!p1.wantsPlay)
    #expect(!coordinator.isPlaybackSessionActive)
    #expect(fakeSession.setActiveCalls.last?.0 == false)
    #expect(fakeSession.setActiveCalls.last?.1 == [.notifyOthersOnDeactivation])

    // 双有声实例：暂停其一保持激活，全部暂停后反激活
    let p2 = try #require(env.plugin.createPlayerInstance(source: audibleSource))
    p2.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())
    p1.play()
    p2.play()
    #expect(coordinator.isPlaybackSessionActive)

    p1.pause()
    #expect(coordinator.isPlaybackSessionActive)

    p2.pause()
    #expect(!coordinator.isPlaybackSessionActive)
    #expect(fakeSession.setActiveCalls.last?.0 == false)
  }

  @Test func waitingForFrameTimeoutStopsDisplayLinkAndAsyncPrepareCancelsOnDispose() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_async_prepare_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir, maxDiskBytes: 1024 * 1024)
    let coordinator = StreamingCacheCoordinator(cache: cache, zeroDemandGraceInterval: 0)
    defer { coordinator.invalidate() }

    let registry = StubTextureRegistry()
    let displayLinkFactory = StubDisplayLinkFactory()
    let plugin = NgaVideoPlayerPlugin(
      messenger: StubBinaryMessenger(),
      textureRegistry: registry,
      viewProvider: StubViewProvider(),
      assetProvider: StubAssetProvider(),
      displayLinkFactory: displayLinkFactory,
      cache: cache,
      streamingCoordinator: coordinator,
      maxActiveInstances: 4
    )
    defer { plugin.dispose() }

    // 1. waitingForFrame 超时（120 帧 @60Hz = 2.0s）且未播放时自动停止 DisplayLink，避免音频轨/解码卡死空转
    let fileSource = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/audio_only.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: true,
      accountEpoch: 1
    )
    let player = try #require(plugin.createPlayerInstance(source: fileSource))
    let link = try #require(displayLinkFactory.lastLink)
    let pixelSource = StubPixelBufferSource()
    pixelSource.hasNewFrame = false

    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: pixelSource, startWaitingForFrame: true)
    #expect(player.waitingForFrame)
    #expect(link.running)

    for _ in 0..<119 {
      link.fire()
    }
    #expect(player.waitingForFrame)
    #expect(link.running)

    // 第 120 帧到达 2.0s 截止阈值，自动停止 DisplayLink
    link.fire()
    #expect(!player.waitingForFrame)
    #expect(!link.running)

    // 播放状态下不因 waitingForFrame 超时误停 DisplayLink
    player.enableWaitingForFrame()
    player.play()
    for _ in 0..<150 {
      link.fire()
    }
    #expect(link.running)
    player.dispose()

    // 2. 异步 prepare 期间若实例被 dispose，主线程回跳必须校验 !disposed 并释放已获取租约、绝不装配 AVPlayer
    let cacheKey = "cached_video_cancel_mid_prepare"
    let mp4URL = try await createTempTinyMP4(width: 16, height: 16)
    defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }
    let mp4Data = try Data(contentsOf: mp4URL)
    let seedLease = cache.acquireLease(for: cacheKey, policy: .video)
    _ = cache.preparePartialSession(for: cacheKey, lease: seedLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = cache.updateSessionMetadata(
      for: cacheKey,
      lease: seedLease,
      contentLength: Int64(mp4Data.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"seed\""
    )
    _ = cache.writePartialData(mp4Data, at: 0, for: cacheKey, lease: seedLease)
    #expect(cache.promoteToCompleteIfReady(for: cacheKey, lease: seedLease, eofReached: false) != nil)
    seedLease.releaseOnce()

    let netSource = NgaVideoCreationSource(
      sourceType: .network,
      uri: "https://media.nga.cn/cached_cancel.mp4",
      asset: nil,
      package: nil,
      cacheKey: cacheKey,
      headers: [:],
      allowedCredentialDomains: ["nga.cn"],
      allowedCredentialExactHosts: [],
      mimeType: "video/mp4",
      fileExtension: "mp4",
      formatHint: nil,
      mixWithOthers: true,
      accountEpoch: 1
    )

    // 2a. 在后台队列查询执行前被 dispose：不创建 AVPlayer，不泄漏 CacheLease
    let serialPrepareQueue = DispatchQueue(label: "test.ios.prepare.cancel")
    let gate = DispatchSemaphore(value: 0)
    serialPrepareQueue.async {
      gate.wait()
    }
    let cancelledPlayer = try #require(plugin.createPlayerInstance(source: netSource))
    cancelledPlayer.prepare(prepareQueue: serialPrepareQueue)
    #expect(cancelledPlayer.player == nil)
    cancelledPlayer.dispose()
    gate.signal()

    try await Task.sleep(nanoseconds: 80_000_000)
    #expect(cancelledPlayer.player == nil)
    #expect(cancelledPlayer.playerLayer == nil)
    #expect(cache.activeLeaseCount(for: cacheKey) == 0)

    // 2b. 后台缓存命中并已持有租约、已入队主线程回跳但尚未执行时被 dispose：主线程回跳必须校验 !disposed 并释放租约
    let cancelledMidHop = try #require(plugin.createPlayerInstance(source: netSource))
    cancelledMidHop.prepare(prepareQueue: serialPrepareQueue)
    // 在主线程同步等待后台队列跑完 lookupComplete + DispatchQueue.main.async 入队（主线程尚未让出，回跳块必在队列中）
    serialPrepareQueue.sync {}
    #expect(cancelledMidHop.player == nil)
    #expect(cache.activeLeaseCount(for: cacheKey) == 1)
    cancelledMidHop.dispose()

    let midHopReleaseDeadline = Date().addingTimeInterval(2.0)
    while Date() < midHopReleaseDeadline && cache.activeLeaseCount(for: cacheKey) > 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(cancelledMidHop.player == nil)
    #expect(cancelledMidHop.playerLayer == nil)
    #expect(cache.activeLeaseCount(for: cacheKey) == 0)

    // 2c. 正常异步 prepare 命中完整缓存：主线程回跳后成功装配 AVPlayer 并持有租约，dispose 后释放租约
    let normalPlayer = try #require(plugin.createPlayerInstance(source: netSource))
    normalPlayer.prepare(prepareQueue: serialPrepareQueue)
    let deadline = Date().addingTimeInterval(3.0)
    while Date() < deadline && normalPlayer.player == nil {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(normalPlayer.player != nil)
    #expect(cache.activeLeaseCount(for: cacheKey) == 1)
    normalPlayer.dispose()
    let releaseDeadline = Date().addingTimeInterval(2.0)
    while Date() < releaseDeadline && cache.activeLeaseCount(for: cacheKey) > 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(cache.activeLeaseCount(for: cacheKey) == 0)
  }

  @Test func exitPipCancelsPendingStartAndStopsLateDidStart() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_pip_cancel_enter_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
    let registry = StubTextureRegistry()
    let displayLinks = StubDisplayLinkFactory()
    let hostVC = UIViewController()
    hostVC.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
    let plugin = NgaVideoPlayerPlugin(
      messenger: nil,
      textureRegistry: registry,
      viewProvider: StubViewProvider(viewController: hostVC),
      assetProvider: StubAssetProvider(),
      displayLinkFactory: displayLinks,
      cache: cache,
      streamingCoordinator: StreamingCacheCoordinator(cache: cache),
      maxActiveInstances: 2
    )
    defer { plugin.dispose() }

    let fakeFactory = FakeIOSSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: plugin,
      driverFactory: fakeFactory,
      possibleTimeoutSeconds: 1.0,
      restoreTimeoutSeconds: 1.0
    )
    defer { pipController.dispose() }

    var emittedEvents: [[String: Any]] = []
    _ = pipController.onListen(withArguments: nil) { raw in
      if let map = raw as? [String: Any] {
        emittedEvents.append(map)
      }
    }

    let source = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/pip_cancel_enter.mp4",
      asset: nil,
      package: nil,
      cacheKey: nil,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      mimeType: nil,
      fileExtension: nil,
      formatHint: nil,
      mixWithOthers: false,
      accountEpoch: 1
    )
    let player = try #require(plugin.createPlayerInstance(source: source))
    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubPixelBufferSource())

    // 1. pendingStart 等待 possible 就绪期间调用 handleExitPip：立即返回 false，后续 possible=true 不启动
    var firstEnterResult: Bool?
    pipController.handleEnterPip(playerId: player.playerId, width: 1280, height: 720) { raw in
      firstEnterResult = raw as? Bool
    }
    let driver = try #require(fakeFactory.lastDriver)
    pipController.handleExitPip()
    #expect(firstEnterResult == false)
    driver.simulatePossible(true)
    #expect(driver.startCount == 0)

    // 2. startPictureInPicture 已发起但尚未回调 didStart 期间调用 handleExitPip：
    // 迟到的 didStart 必须立刻 stopPictureInPicture 且不向外发 entered 事件。
    var secondEnterResult: Bool?
    pipController.handleEnterPip(playerId: player.playerId, width: 1280, height: 720) { raw in
      secondEnterResult = raw as? Bool
    }
    #expect(secondEnterResult == true)
    #expect(driver.startCount == 1)

    pipController.handleExitPip()
    driver.simulateDidStart()
    #expect(driver.stopCount == 1)
    #expect(emittedEvents.contains { ($0["reason"] as? String) == "entered" } == false)

    driver.simulateDidStop()
    #expect((emittedEvents.last?["reason"] as? String) == "restored")
  }

  @Test func audioPluginFatalErrorReleasesAudioSessionAndCacheLeaseWithoutStoppedState() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_audio_fatal_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
    let fakeSession = FakeAudioSessionController()
    let coordinator = AudioSessionCoordinator(
      sessionController: fakeSession,
      notificationCenter: NotificationCenter()
    )
    let previousCoordinator = PlayerPlugin.audioSessionCoordinator
    PlayerPlugin.audioSessionCoordinator = coordinator
    defer { PlayerPlugin.audioSessionCoordinator = previousCoordinator }

    let plugin = PlayerPlugin(cache: cache)
    defer { plugin.dispose() }

    var emittedEvents: [[String: Any]] = []
    _ = plugin.onListen(withArguments: nil) { raw in
      if let map = raw as? [String: Any] {
        emittedEvents.append(map)
      }
    }

    let key = "audio_fatal_403"
    var playReturned = false
    plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "play",
        arguments: [
          "sessionId": 1,
          "url": "https://media.nga.cn/broken.mp3",
          "cacheKey": key,
          "title": "Broken",
          "subtitle": "NGA",
        ]
      )
    ) { _ in
      playReturned = true
    }
    #expect(playReturned)
    #expect(coordinator.isPlaybackSessionActive == true)

    let acquireDeadline = Date().addingTimeInterval(2.0)
    while Date() < acquireDeadline && cache.activeLeaseCount(for: key) == 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(cache.activeLeaseCount(for: key) >= 1)

    plugin.reportFatalErrorOnce(PlayerStructuredError(code: "http_403", httpStatus: 403), sessionId: 1)
    // 重复上报同一旧会话必须被忽略
    plugin.reportFatalErrorOnce(PlayerStructuredError(code: "http_403", httpStatus: 403), sessionId: 1)

    let releaseDeadline = Date().addingTimeInterval(2.0)
    while Date() < releaseDeadline && cache.activeLeaseCount(for: key) > 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(cache.activeLeaseCount(for: key) == 0)
    #expect(coordinator.isPlaybackSessionActive == false)
    #expect(fakeSession.setActiveCalls.last?.0 == false)

    let errorEvents = emittedEvents.filter { ($0["type"] as? String) == "error" }
    #expect(errorEvents.count == 1)
    #expect((errorEvents.first?["code"] as? String) == "http_403")
    #expect((errorEvents.first?["httpStatus"] as? Int) == 403)
    #expect(
      emittedEvents.contains {
        ($0["type"] as? String) == "state" && ($0["state"] as? String) == "stopped"
      } == false
    )
  }
}

@MainActor
private final class FakeIOSSystemPipDriver: NgaSystemPipDriver {
  var isPictureInPicturePossible = false
  var isPictureInPictureActive = false
  var autoStartEnabled = false
  var startCount = 0
  var stopCount = 0
  var invalidated = false

  var onPossibleChanged: ((Bool) -> Void)?
  var onWillStart: (() -> Void)?
  var onDidStart: (() -> Void)?
  var onFailedToStart: ((Error) -> Void)?
  var onWillStop: (() -> Void)?
  var onDidStop: (() -> Void)?
  var onRestoreRequested: ((@escaping (Bool) -> Void) -> Void)?

  func setCanStartAutomaticallyFromInline(_ enabled: Bool) {
    autoStartEnabled = enabled
  }

  func startPictureInPicture() {
    startCount += 1
  }

  func stopPictureInPicture() {
    stopCount += 1
  }

  func invalidate() {
    invalidated = true
  }

  func simulatePossible(_ possible: Bool) {
    isPictureInPicturePossible = possible
    onPossibleChanged?(possible)
  }

  func simulateDidStart() {
    onWillStart?()
    isPictureInPictureActive = true
    onDidStart?()
  }

  func simulateRestoreRequested(_ completion: @escaping (Bool) -> Void) {
    onRestoreRequested?(completion)
  }

  func simulateDidStop() {
    onWillStop?()
    isPictureInPictureActive = false
    onDidStop?()
  }
}

@MainActor
private final class FakeIOSSystemPipDriverFactory: NgaSystemPipDriverFactory {
  var supported = true
  private(set) var makeCount = 0
  private(set) var lastDriver: FakeIOSSystemPipDriver?
  private(set) var lastPlayerLayer: AVPlayerLayer?

  func isSupported() -> Bool { supported }

  func makeDriver(playerLayer: AVPlayerLayer) -> NgaSystemPipDriver? {
    makeCount += 1
    lastPlayerLayer = playerLayer
    let driver = FakeIOSSystemPipDriver()
    lastDriver = driver
    return driver
  }
}

private final class AsyncFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var completed = false
  private var continuation: CheckedContinuation<Void, Never>?

  func mark() {
    lock.lock()
    completed = true
    let cont = continuation
    continuation = nil
    lock.unlock()
    cont?.resume()
  }

  func wait(timeoutSeconds: TimeInterval) async throws {
    let alreadyCompleted: Bool = lock.withLock { completed }
    if alreadyCompleted { return }

    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        await withCheckedContinuation { cont in
          self.lock.lock()
          if self.completed {
            self.lock.unlock()
            cont.resume()
          } else {
            self.continuation = cont
            self.lock.unlock()
          }
        }
      }
      group.addTask {
        try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
        throw NSError(domain: "NgaVideoPlayerTests", code: 1)
      }
      try await group.next()
      group.cancelAll()
    }
  }
}
