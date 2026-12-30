import AVFoundation
import Cocoa
import CoreMedia
import CoreVideo
import FlutterMacOS
import XCTest

@testable import FNGA

@MainActor
private final class StubMacTextureRegistry: NSObject, FlutterTextureRegistry {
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
private final class StubMacDisplayLink: NgaVideoDisplayLink {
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
private final class StubMacDisplayLinkFactory: NgaVideoDisplayLinkFactory {
  private(set) var createdLinks: [StubMacDisplayLink] = []

  var lastLink: StubMacDisplayLink? { createdLinks.last }

  func makeDisplayLink(
    viewProvider: NgaVideoViewProvider,
    callback: @escaping @MainActor () -> Void
  ) -> NgaVideoDisplayLink {
    let link = StubMacDisplayLink(callback: callback)
    createdLinks.append(link)
    return link
  }
}

@MainActor
private final class StubMacViewProvider: NgaVideoViewProvider {
  let flutterView: NSView?
  var flutterLayer: CALayer? { flutterView?.layer }

  init(view: NSView? = nil) {
    self.flutterView = view
  }
}

private final class StubMacAssetProvider: NgaVideoAssetProvider {
  var mapping: [String: URL] = [:]

  func url(forAsset asset: String, fromPackage package: String?) -> URL? {
    let key = package.map { "\($0)::\(asset)" } ?? asset
    return mapping[key]
  }
}

@MainActor
private final class StubMacPixelBufferSource: NgaPixelBufferSource {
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

private final class StubMacBinaryMessenger: NSObject, FlutterBinaryMessenger {
  func send(onChannel channel: String, message: Data?) {}
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply? = nil) {}
  func setMessageHandlerOnChannel(_ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler? = nil) -> FlutterBinaryMessengerConnection { 0 }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}

final class NgaVideoPlayerTests: XCTestCase {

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
      .appendingPathComponent("fnga_mac_video_test_\(UUID().uuidString)", isDirectory: true)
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
  private final class BoxedEvents {
    var items: [[String: Any]] = []
  }

  @MainActor
  private func makePlugin(
    maxActiveInstances: Int = 6,
    view: NSView? = nil
  ) -> (
    plugin: NgaVideoPlayerPlugin,
    registry: StubMacTextureRegistry,
    displayLinkFactory: StubMacDisplayLinkFactory,
    assetProvider: StubMacAssetProvider,
    events: BoxedEvents
  ) {
    let registry = StubMacTextureRegistry()
    let displayLinkFactory = StubMacDisplayLinkFactory()
    let assetProvider = StubMacAssetProvider()
    let viewProvider = StubMacViewProvider(view: view)
    let events = BoxedEvents()

    let plugin = NgaVideoPlayerPlugin(
      messenger: StubMacBinaryMessenger(),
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

  func testTextureThreadSafetyAndUnregisterBehavior() throws {
    let texture = NgaVideoTexture()
    let expectation = expectation(description: "unregistered callback on main thread")
    var calledOnMain = false

    texture.setOnUnregistered {
      calledOnMain = Thread.isMainThread
      expectation.fulfill()
    }

    XCTAssertNil(texture.copyPixelBuffer())
    let pb = try XCTUnwrap(makePixelBuffer())
    XCTAssertTrue(texture.updatePixelBuffer(pb))
    let retained = try XCTUnwrap(texture.copyPixelBuffer())
    retained.release()

    DispatchQueue.global(qos: .userInitiated).async {
      texture.onTextureUnregistered(texture)
    }

    wait(for: [expectation], timeout: 2.0)
    XCTAssertTrue(calledOnMain)
    XCTAssertTrue(texture.unregistered)
    XCTAssertFalse(texture.hasPixelBuffer)
    XCTAssertNil(texture.copyPixelBuffer())
    XCTAssertFalse(texture.updatePixelBuffer(pb))
  }

  func testStandardizedTrackTransformAll8Orientations() {
    let size = CGSize(width: 800, height: 600)
    XCTAssertEqual(
      ngaStandardizedTrackTransform(transform: .identity, size: size),
      .identity
    )
    let down = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(down.tx, 800)
    XCTAssertEqual(down.ty, 600)

    let left = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(left.tx, 0)
    XCTAssertEqual(left.ty, 800)

    let right = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(right.tx, 600)
    XCTAssertEqual(right.ty, 0)

    let upMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(upMirrored.tx, 800)
    XCTAssertEqual(upMirrored.ty, 0)

    let downMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(downMirrored.tx, 0)
    XCTAssertEqual(downMirrored.ty, 600)

    let leftMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(leftMirrored.tx, 600)
    XCTAssertEqual(leftMirrored.ty, 800)

    let rightMirrored = ngaStandardizedTrackTransform(
      transform: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0),
      size: size
    )
    XCTAssertEqual(rightMirrored.tx, 0)
    XCTAssertEqual(rightMirrored.ty, 0)
  }

  @MainActor
  func testWaitingForFrameAndPausedSeekBehavior() throws {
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
    let player = try XCTUnwrap(env.plugin.createPlayerInstance(source: source))
    let link = try XCTUnwrap(env.displayLinkFactory.lastLink)
    let pixelSource = StubMacPixelBufferSource()

    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: pixelSource, startWaitingForFrame: true)
    XCTAssertTrue(player.waitingForFrame)
    XCTAssertTrue(link.running)

    link.fire()
    XCTAssertTrue(player.waitingForFrame)
    XCTAssertTrue(link.running)

    pixelSource.hasNewFrame = true
    pixelSource.nextPixelBuffer = try XCTUnwrap(makePixelBuffer())
    link.fire()

    XCTAssertFalse(player.waitingForFrame)
    XCTAssertFalse(link.running)
    XCTAssertEqual(env.registry.frameAvailableIds, [player.textureId])

    pixelSource.hasNewFrame = false
    player.enableWaitingForFrame()
    XCTAssertTrue(player.waitingForFrame)
    XCTAssertTrue(link.running)
    let preserved = try XCTUnwrap(player.texture.copyPixelBuffer())
    preserved.release()
  }

  @MainActor
  func testTwoPhaseCreatePrepareEmitsInitializedOnceAndAttachesLayer() async throws {
    let mp4URL = try await createTempTinyMP4(
      transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0),
      width: 32,
      height: 16
    )
    defer { try? FileManager.default.removeItem(at: mp4URL.deletingLastPathComponent()) }

    let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    view.wantsLayer = true
    let env = makePlugin(view: view)
    defer { env.plugin.dispose() }

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: [
          "sourceType": "file",
          "uri": mp4URL.absoluteString,
          "mixWithOthers": false,
          "accountEpoch": 1,
        ]
      )
    ) { res in
      createResult = res
    }
    let createdMap = try XCTUnwrap(createResult as? [String: Any])
    let playerId = try XCTUnwrap(createdMap["playerId"] as? Int)
    let generation = try XCTUnwrap(createdMap["generation"] as? Int64)
    XCTAssertTrue(env.events.items.isEmpty)

    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "prepare",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }

    let deadline = Date().addingTimeInterval(5.0)
    while Date() < deadline {
      if env.events.items.contains(where: { ($0["type"] as? String) == "initialized" }) {
        break
      }
      try await Task.sleep(nanoseconds: 20_000_000)
    }

    let initializedEvents = env.events.items.filter { ($0["type"] as? String) == "initialized" }
    XCTAssertEqual(initializedEvents.count, 1)
    let initPayload = try XCTUnwrap(initializedEvents.first)
    XCTAssertEqual(initPayload["rotationCorrection"] as? Int, 0)
    XCTAssertEqual(initPayload["width"] as? Double, 16)
    XCTAssertEqual(initPayload["height"] as? Double, 32)

    let instance = try XCTUnwrap(env.plugin.players[playerId])
    XCTAssertTrue(instance.playerLayer?.superlayer === view.layer)
    XCTAssertNotNil(instance.player?.currentItem?.videoComposition)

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
    let item = try XCTUnwrap(instance.player?.currentItem)
    NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
    try await Task.sleep(nanoseconds: 100_000_000)
    XCTAssertFalse(env.events.items.contains(where: { ($0["type"] as? String) == "completed" }))

    // 非循环模式下触发播放结束通知时发射 completed 且停止播放意图
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "setLooping",
        arguments: ["playerId": playerId, "generation": generation, "looping": false]
      )
    ) { _ in }
    NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
    XCTAssertTrue(env.events.items.contains(where: { ($0["type"] as? String) == "completed" }))
    XCTAssertFalse(instance.wantsPlay)

    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "dispose",
        arguments: ["playerId": playerId, "generation": generation]
      )
    ) { _ in }
    XCTAssertNil(instance.playerLayer)
    XCTAssertTrue(env.registry.unregisteredIds.contains(instance.textureId))
  }

  @MainActor
  func testContentUriEmitsUnsupportedFormatAndCapAndAccountInvalidation() throws {
    let env = makePlugin(maxActiveInstances: 6)
    defer { env.plugin.dispose() }

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: [
          "sourceType": "contentUri",
          "uri": "content://media/external/video/media/99",
          "accountEpoch": 1,
        ]
      )
    ) { res in
      createResult = res
    }
    let createdMap = try XCTUnwrap(createResult as? [String: Any])
    let cPlayerId = try XCTUnwrap(createdMap["playerId"] as? Int)
    let cGeneration = try XCTUnwrap(createdMap["generation"] as? Int64)

    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "prepare",
        arguments: ["playerId": cPlayerId, "generation": cGeneration]
      )
    ) { _ in }
    let errEvent = try XCTUnwrap(env.events.items.last)
    XCTAssertEqual(errEvent["code"] as? String, "unsupported_format")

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
        mixWithOthers: false,
        accountEpoch: epoch
      )
    }

    // 再创建 6 个实例，触发容量淘汰
    let p1 = try XCTUnwrap(env.plugin.createPlayerInstance(source: makeSource(epoch: 1)))
    p1.play()
    for _ in 0..<5 {
      _ = env.plugin.createPlayerInstance(source: makeSource(epoch: 2))
    }
    XCTAssertEqual(env.plugin.players.count, 6)
    XCTAssertNil(env.plugin.players[cPlayerId])
    XCTAssertNotNil(env.plugin.players[p1.playerId])

    // invalidateAccount(2) 淘汰 epoch < 2 的 p1
    env.plugin.handleMethodCall(
      FlutterMethodCall(methodName: "invalidateAccount", arguments: ["accountEpoch": 2])
    ) { _ in }
    XCTAssertTrue(p1.disposed)
    XCTAssertNil(env.plugin.players[p1.playerId])
    XCTAssertEqual(env.plugin.players.count, 5)
  }

  @MainActor
  func testDisplayLinkFactoryCompilesAcrossMacOSTargets() {
    if #available(macOS 14.0, *) {
      let view = NSView(frame: .zero)
      let provider = StubMacViewProvider(view: view)
      let link = NgaCoreAnimationDisplayLink(viewProvider: provider) {}
      XCTAssertFalse(link.running)
      link.invalidate()
    }
    let fallbackProvider = StubMacViewProvider(view: nil)
    let factory = NgaDefaultVideoDisplayLinkFactory()
    let link = factory.makeDisplayLink(viewProvider: fallbackProvider) {}
    XCTAssertFalse(link.running)
    link.invalidate()
  }

  @MainActor
  func testMacPipControllerStartCloseAndDisposeUnbind() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_mac_pip_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir)
    let registry = StubMacTextureRegistry()
    let displayLinks = StubMacDisplayLinkFactory()
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    view.wantsLayer = true
    let plugin = NgaVideoPlayerPlugin(
      messenger: nil,
      textureRegistry: registry,
      viewProvider: StubMacViewProvider(view: view),
      assetProvider: StubMacAssetProvider(),
      displayLinkFactory: displayLinks,
      cache: cache,
      streamingCoordinator: StreamingCacheCoordinator(cache: cache),
      maxActiveInstances: 3
    )
    defer { plugin.dispose() }

    let fakeFactory = FakeMacSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: plugin,
      driverFactory: fakeFactory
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
      uri: "/tmp/mac_pip.mp4",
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
    let player = try XCTUnwrap(plugin.createPlayerInstance(source: source))
    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubMacPixelBufferSource())
    player.play()

    var entered: Bool?
    pipController.handleEnterPip(playerId: player.playerId, width: 1280, height: 720) { raw in
      entered = raw as? Bool
    }
    let driver = try XCTUnwrap(fakeFactory.lastDriver)
    driver.simulatePossible(true)
    XCTAssertEqual(entered, true)

    driver.simulateDidStart()
    XCTAssertTrue(player.isInPictureInPicture)
    XCTAssertEqual(displayLinks.lastLink?.running, false)

    // 用户直接点 × 关闭（未触发 restoreRequested）-> reason == "closed"
    driver.simulateDidStop()
    XCTAssertFalse(player.isInPictureInPicture)
    XCTAssertEqual(emittedEvents.last?["reason"] as? String, "closed")
  }

  @MainActor
  func testEvictionEmitsErrorEventAndProtectsActiveFloatingOrPipInstance() throws {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    view.wantsLayer = true
    let env = makePlugin(maxActiveInstances: 2, view: view)
    defer { env.plugin.dispose() }

    let fakeFactory = FakeMacSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: env.plugin,
      driverFactory: fakeFactory
    )
    defer { pipController.dispose() }

    func makeSource() -> NgaVideoCreationSource {
      NgaVideoCreationSource(
        sourceType: .file,
        uri: "/tmp/mac_evict_test.mp4",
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

    let p1 = try XCTUnwrap(env.plugin.createPlayerInstance(source: makeSource()))
    p1.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubMacPixelBufferSource())
    p1.play()
    pipController.handleSetAutoEnterConfig(
      enabled: true,
      playerId: p1.playerId,
      width: 1280,
      height: 720
    )

    let p2 = try XCTUnwrap(env.plugin.createPlayerInstance(source: makeSource()))
    p2.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubMacPixelBufferSource())
    p2.play()

    let p3 = try XCTUnwrap(env.plugin.createPlayerInstance(source: makeSource()))
    XCTAssertFalse(p1.disposed)
    XCTAssertNotNil(env.plugin.player(for: p1.playerId))
    XCTAssertTrue(p2.disposed)
    XCTAssertNil(env.plugin.player(for: p2.playerId))
    XCTAssertFalse(p3.disposed)

    let p2Error = try XCTUnwrap(
      env.events.items.first {
        ($0["type"] as? String) == "error" && ($0["playerId"] as? Int) == p2.playerId
      }
    )
    XCTAssertEqual(p2Error["generation"] as? Int64, p2.generation)
    XCTAssertEqual(p2Error["code"] as? String, "playback_failed")
    XCTAssertEqual(p2Error["message"] as? String, "视频实例因资源回收已释放，请重试")

    // trimMemory 保护受保护实例 p1 并向被淘汰实例 p3 发射 error
    p1.pause()
    p3.pause()
    env.plugin.trimMemory()
    XCTAssertFalse(p1.disposed)
    XCTAssertTrue(p3.disposed)
    let p3Error = try XCTUnwrap(
      env.events.items.first {
        ($0["type"] as? String) == "error" && ($0["playerId"] as? Int) == p3.playerId
      }
    )
    XCTAssertEqual(p3Error["generation"] as? Int64, p3.generation)
    XCTAssertEqual(p3Error["code"] as? String, "playback_failed")

    // 容量全部被受保护实例占用时拒绝创建新实例
    let p4 = try XCTUnwrap(env.plugin.createPlayerInstance(source: makeSource()))
    p4.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubMacPixelBufferSource())
    p4.setInPictureInPicture(true)

    var createResult: Any?
    env.plugin.handleMethodCall(
      FlutterMethodCall(
        methodName: "create",
        arguments: ["sourceType": "file", "uri": "/tmp/mac_overflow.mp4", "mixWithOthers": true]
      )
    ) { res in
      createResult = res
    }
    let flutterErr = try XCTUnwrap(createResult as? FlutterError)
    XCTAssertEqual(flutterErr.code, "playback_failed")
    XCTAssertFalse(p1.disposed)
    XCTAssertFalse(p4.disposed)
    XCTAssertEqual(env.plugin.players.count, 2)
  }

  @MainActor
  func testWaitingForFrameTimeoutStopsDisplayLinkAndAsyncPrepareCancelsOnDispose() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_mac_async_prepare_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir, maxDiskBytes: 1024 * 1024)
    let coordinator = StreamingCacheCoordinator(cache: cache, zeroDemandGraceInterval: 0)
    defer { coordinator.invalidate() }

    let registry = StubMacTextureRegistry()
    let displayLinkFactory = StubMacDisplayLinkFactory()
    let plugin = NgaVideoPlayerPlugin(
      messenger: StubMacBinaryMessenger(),
      textureRegistry: registry,
      viewProvider: StubMacViewProvider(),
      assetProvider: StubMacAssetProvider(),
      displayLinkFactory: displayLinkFactory,
      cache: cache,
      streamingCoordinator: coordinator,
      maxActiveInstances: 4
    )
    defer { plugin.dispose() }

    let fileSource = NgaVideoCreationSource(
      sourceType: .file,
      uri: "/tmp/mac_audio_only.mp4",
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
    let player = try XCTUnwrap(plugin.createPlayerInstance(source: fileSource))
    let link = try XCTUnwrap(displayLinkFactory.lastLink)
    let pixelSource = StubMacPixelBufferSource()
    pixelSource.hasNewFrame = false

    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: pixelSource, startWaitingForFrame: true)
    XCTAssertTrue(player.waitingForFrame)
    XCTAssertTrue(link.running)

    for _ in 0..<119 {
      link.fire()
    }
    XCTAssertTrue(player.waitingForFrame)
    XCTAssertTrue(link.running)

    link.fire()
    XCTAssertFalse(player.waitingForFrame)
    XCTAssertFalse(link.running)

    player.enableWaitingForFrame()
    player.play()
    for _ in 0..<150 {
      link.fire()
    }
    XCTAssertTrue(link.running)
    player.dispose()

    let cacheKey = "mac_cached_video_cancel_mid_prepare"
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
      etag: "\"mseed\""
    )
    _ = cache.writePartialData(mp4Data, at: 0, for: cacheKey, lease: seedLease)
    XCTAssertNotNil(cache.promoteToCompleteIfReady(for: cacheKey, lease: seedLease, eofReached: false))
    seedLease.releaseOnce()

    let netSource = NgaVideoCreationSource(
      sourceType: .network,
      uri: "https://media.nga.cn/mac_cached_cancel.mp4",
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

    let serialPrepareQueue = DispatchQueue(label: "test.mac.prepare.cancel")
    let gate = DispatchSemaphore(value: 0)
    serialPrepareQueue.async {
      gate.wait()
    }
    let cancelledPlayer = try XCTUnwrap(plugin.createPlayerInstance(source: netSource))
    cancelledPlayer.prepare(prepareQueue: serialPrepareQueue)
    XCTAssertNil(cancelledPlayer.player)
    cancelledPlayer.dispose()
    gate.signal()

    try await Task.sleep(nanoseconds: 80_000_000)
    XCTAssertNil(cancelledPlayer.player)
    XCTAssertNil(cancelledPlayer.playerLayer)
    XCTAssertEqual(cache.activeLeaseCount(for: cacheKey), 0)

    // 后台队列已完成缓存命中并入队主线程回跳后、主线程执行前被 dispose：验证主线程回跳不装配 AVPlayer 且释放租约
    let cancelledMidHop = try XCTUnwrap(plugin.createPlayerInstance(source: netSource))
    cancelledMidHop.prepare(prepareQueue: serialPrepareQueue)
    serialPrepareQueue.sync {}
    XCTAssertNil(cancelledMidHop.player)
    XCTAssertEqual(cache.activeLeaseCount(for: cacheKey), 1)
    cancelledMidHop.dispose()

    let midHopReleaseDeadline = Date().addingTimeInterval(2.0)
    while Date() < midHopReleaseDeadline && cache.activeLeaseCount(for: cacheKey) > 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    XCTAssertNil(cancelledMidHop.player)
    XCTAssertNil(cancelledMidHop.playerLayer)
    XCTAssertEqual(cache.activeLeaseCount(for: cacheKey), 0)

    let normalPlayer = try XCTUnwrap(plugin.createPlayerInstance(source: netSource))
    normalPlayer.prepare(prepareQueue: serialPrepareQueue)
    let deadline = Date().addingTimeInterval(3.0)
    while Date() < deadline && normalPlayer.player == nil {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    XCTAssertNotNil(normalPlayer.player)
    XCTAssertEqual(cache.activeLeaseCount(for: cacheKey), 1)
    normalPlayer.dispose()
    let releaseDeadline = Date().addingTimeInterval(2.0)
    while Date() < releaseDeadline && cache.activeLeaseCount(for: cacheKey) > 0 {
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    XCTAssertEqual(cache.activeLeaseCount(for: cacheKey), 0)
  }

  @MainActor
  func testExitPipCancelsPendingStartAndStopsLateDidStart() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_mac_pip_cancel_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let cache = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
    let registry = StubMacTextureRegistry()
    let displayLinks = StubMacDisplayLinkFactory()
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    view.wantsLayer = true
    let plugin = NgaVideoPlayerPlugin(
      messenger: nil,
      textureRegistry: registry,
      viewProvider: StubMacViewProvider(view: view),
      assetProvider: StubMacAssetProvider(),
      displayLinkFactory: displayLinks,
      cache: cache,
      streamingCoordinator: StreamingCacheCoordinator(cache: cache),
      maxActiveInstances: 3
    )
    defer { plugin.dispose() }

    let fakeFactory = FakeMacSystemPipDriverFactory()
    let pipController = NgaVideoPipController(
      messenger: nil,
      videoPlugin: plugin,
      driverFactory: fakeFactory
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
      uri: "/tmp/mac_pip_cancel.mp4",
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
    let player = try XCTUnwrap(plugin.createPlayerInstance(source: source))
    player.attachTestPlayer(player: AVPlayer(), pixelBufferSource: StubMacPixelBufferSource())

    var firstResult: Bool?
    pipController.handleEnterPip(playerId: player.playerId, width: 1280, height: 720) { raw in
      firstResult = raw as? Bool
    }
    let driver = try XCTUnwrap(fakeFactory.lastDriver)
    pipController.handleExitPip()
    XCTAssertEqual(firstResult, false)
    driver.simulatePossible(true)
    XCTAssertEqual(driver.startCount, 0)

    var secondResult: Bool?
    pipController.handleEnterPip(playerId: player.playerId, width: 1280, height: 720) { raw in
      secondResult = raw as? Bool
    }
    XCTAssertEqual(secondResult, true)
    XCTAssertEqual(driver.startCount, 1)

    pipController.handleExitPip()
    driver.simulateDidStart()
    XCTAssertEqual(driver.stopCount, 1)
    XCTAssertFalse(emittedEvents.contains { ($0["reason"] as? String) == "entered" })

    driver.simulateDidStop()
    XCTAssertEqual(emittedEvents.last?["reason"] as? String, "restored")
  }
}

@MainActor
private final class FakeMacSystemPipDriver: NgaSystemPipDriver {
  var isPictureInPicturePossible = false
  var isPictureInPictureActive = false
  var startCount = 0
  var stopCount = 0
  var onPossibleChanged: ((Bool) -> Void)?
  var onWillStart: (() -> Void)?
  var onDidStart: (() -> Void)?
  var onFailedToStart: ((Error) -> Void)?
  var onWillStop: (() -> Void)?
  var onDidStop: (() -> Void)?
  var onRestoreRequested: ((@escaping (Bool) -> Void) -> Void)?

  func setCanStartAutomaticallyFromInline(_ enabled: Bool) {}
  func startPictureInPicture() {
    startCount += 1
  }
  func stopPictureInPicture() {
    stopCount += 1
  }
  func invalidate() {}

  func simulatePossible(_ possible: Bool) {
    isPictureInPicturePossible = possible
    onPossibleChanged?(possible)
  }

  func simulateDidStart() {
    onWillStart?()
    isPictureInPictureActive = true
    onDidStart?()
  }

  func simulateDidStop() {
    onWillStop?()
    isPictureInPictureActive = false
    onDidStop?()
  }
}

@MainActor
private final class FakeMacSystemPipDriverFactory: NgaSystemPipDriverFactory {
  private(set) var lastDriver: FakeMacSystemPipDriver?
  func isSupported() -> Bool { true }
  func makeDriver(playerLayer: AVPlayerLayer) -> NgaSystemPipDriver? {
    let driver = FakeMacSystemPipDriver()
    lastDriver = driver
    return driver
  }
}
