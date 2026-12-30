import AVFoundation
import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
import XCTest

@testable import FNGA

private final class MockMacHTTPProtocol: URLProtocol, @unchecked Sendable {
  struct ResponsePlan {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let redirectLocation: String?
    let delaySeconds: TimeInterval

    init(
      statusCode: Int,
      headers: [String: String] = [:],
      body: Data = Data(),
      redirectLocation: String? = nil,
      delaySeconds: TimeInterval = 0
    ) {
      self.statusCode = statusCode
      self.headers = headers
      self.body = body
      self.redirectLocation = redirectLocation
      self.delaySeconds = delaySeconds
    }
  }

  private static let lock = NSLock()
  nonisolated(unsafe) static var recordedRequests: [URLRequest] = []
  nonisolated(unsafe) static var handler: ((URLRequest) -> ResponsePlan)?
  nonisolated(unsafe) static var onRequestStarted: ((URLRequest) -> Void)?

  static func reset(
    onRequestStarted: ((URLRequest) -> Void)? = nil,
    handler: @escaping (URLRequest) -> ResponsePlan
  ) {
    lock.lock()
    defer { lock.unlock() }
    recordedRequests.removeAll()
    self.onRequestStarted = onRequestStarted
    self.handler = handler
  }

  static func snapshotRequests() -> [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return recordedRequests
  }

  private var cancelled = false

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let req = request
    Self.lock.lock()
    Self.recordedRequests.append(req)
    let activeHandler = Self.handler
    let startedCallback = Self.onRequestStarted
    Self.lock.unlock()
    startedCallback?(req)

    guard let plan = activeHandler?(req) else {
      client?.urlProtocol(
        self,
        didFailWithError: NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse)
      )
      return
    }

    let send = { [weak self] in
      guard let self, !self.cancelled, let url = req.url else { return }
      if let location = plan.redirectLocation, let redirectURL = URL(string: location) {
        let redirectResponse = HTTPURLResponse(
          url: url,
          statusCode: plan.statusCode,
          httpVersion: "HTTP/1.1",
          headerFields: plan.headers.merging(["Location": location]) { _, new in new }
        )!
        var redirectReq = URLRequest(url: redirectURL)
        redirectReq.allHTTPHeaderFields = req.allHTTPHeaderFields
        self.client?.urlProtocol(
          self,
          wasRedirectedTo: redirectReq,
          redirectResponse: redirectResponse
        )
        return
      }
      let response = HTTPURLResponse(
        url: url,
        statusCode: plan.statusCode,
        httpVersion: "HTTP/1.1",
        headerFields: plan.headers
      )!
      self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      if !plan.body.isEmpty {
        self.client?.urlProtocol(self, didLoad: plan.body)
      }
      self.client?.urlProtocolDidFinishLoading(self)
    }

    if plan.delaySeconds > 0 {
      DispatchQueue.global().asyncAfter(deadline: .now() + plan.delaySeconds, execute: send)
    } else {
      send()
    }
  }

  override func stopLoading() {
    cancelled = true
  }
}

class RunnerTests: XCTestCase {

  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_player_cache_test_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock {
      try? FileManager.default.removeItem(at: dir)
    }
    return dir
  }

  func testPlayerByteRangeMergeAndCoverage() {
    let merged = PlayerByteRange.merge([
      PlayerByteRange(start: 200, end: 300),
      PlayerByteRange(start: 0, end: 100),
      PlayerByteRange(start: 100, end: 220),
      PlayerByteRange(start: 500, end: 600),
    ])
    XCTAssertEqual(merged, [
      PlayerByteRange(start: 0, end: 300),
      PlayerByteRange(start: 500, end: 600),
    ])
    XCTAssertEqual(PlayerByteRange.firstCoveredLength(in: merged, from: 50), 250)
    XCTAssertEqual(PlayerByteRange.firstCoveredLength(in: merged, from: 350), 0)
    XCTAssertEqual(PlayerByteRange.totalCoveredBytes(in: merged), 400)
  }

  func testStreamingWritePromoteLookupExportAndEviction() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 1024,
      maxSingleFileBytes: 1024,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 512
    )

    let payload = Data((0..<120).map { UInt8($0) })
    let key = "track_alpha"
    let lease = store.acquireLease(for: key, policy: .audio)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp3",
      preferredMimeType: "audio/mpeg"
    )
    _ = store.updateSessionMetadata(
      for: key,
      lease: lease,
      contentLength: Int64(payload.count),
      mimeType: "audio/mpeg",
      fileExtension: "mp3",
      acceptRanges: true,
      etag: "\"v1\""
    )

    // 乱序写入两段，模拟 AVPlayer 尾探针 + 首部播放
    _ = store.writePartialData(payload.subdata(in: 60..<120), at: 60, for: key, lease: lease)
    XCTAssertEqual(
      store.readAvailableData(for: key, policy: .audio, from: 60, maxLength: 60),
      payload.subdata(in: 60..<120)
    )
    XCTAssertNil(store.readAvailableData(for: key, policy: .audio, from: 0, maxLength: 10))

    _ = store.writePartialData(payload.subdata(in: 0..<60), at: 0, for: key, lease: lease)
    let promoted = store.promoteToCompleteIfReady(for: key, lease: lease, eofReached: true)
    XCTAssertNotNil(promoted)
    lease.releaseOnce()

    // 优先命中 L1 内存缓存
    let memHit = store.lookupComplete(for: key, policy: .audio)
    XCTAssertEqual(memHit?.memoryData, payload)
    XCTAssertNotNil(memHit?.fileURL)

    // 内存压力清理后，仍命中 L2 磁盘缓存
    store.trimMemory()
    let diskHit = store.lookupComplete(for: key, policy: .audio)
    XCTAssertNil(diskHit?.memoryData)
    XCTAssertNotNil(diskHit?.fileURL)
    XCTAssertEqual(try Data(contentsOf: diskHit!.fileURL!), payload)

    // 附件下载零网络导出复用，且失败保留原文件
    let exportURL = dir.appendingPathComponent("exported.mp3")
    let existingBytes = Data("original".utf8)
    try existingBytes.write(to: exportURL)
    XCTAssertFalse(store.exportCachedFile(for: "missing_track", to: exportURL))
    XCTAssertEqual(try Data(contentsOf: exportURL), existingBytes)
    XCTAssertTrue(store.exportCachedFile(for: key, to: exportURL))
    XCTAssertEqual(try Data(contentsOf: exportURL), payload)
    try? FileManager.default.removeItem(at: exportURL)

    // 清理缓存（自动保护持有 CacheLease 的活跃键）
    let activeLease = store.acquireLease(for: key, policy: .audio)
    store.clearCache()
    XCTAssertGreaterThan(store.cacheSizeBytes(), 0)
    activeLease.releaseOnce()
    store.clearCache()
    XCTAssertEqual(store.cacheSizeBytes(), 0)
  }

  func testVideoPolicyBypassesL1AndMultiLeaseGenerationIsolation() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 1024,
      maxVideoSingleFileBytes: 2048,
      maxMemoryBytes: 1024,
      maxMemoryEntryBytes: 512,
      maxActiveChunkBytes: 1024
    )

    // 视频策略写入、转正与查询完全跳过 L1 内存池
    let videoKey = "mac_video_key"
    let videoPayload = Data((0..<240).map { UInt8($0 & 0xFF) })
    let vLease = store.acquireLease(for: videoKey, policy: .video)
    _ = store.preparePartialSession(
      for: videoKey,
      lease: vLease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    _ = store.updateSessionMetadata(
      for: videoKey,
      lease: vLease,
      contentLength: Int64(videoPayload.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"mv1\""
    )
    _ = store.writePartialData(videoPayload, at: 0, for: videoKey, lease: vLease)
    XCTAssertNotNil(store.promoteToCompleteIfReady(for: videoKey, lease: vLease, eofReached: false))
    XCTAssertEqual(store.activeMemoryCacheBytes(), 0)
    vLease.releaseOnce()

    let vHit = store.lookupComplete(for: videoKey, policy: .video)
    XCTAssertNil(vHit?.memoryData)
    XCTAssertNotNil(vHit?.fileURL)
    XCTAssertEqual(store.activeMemoryCacheBytes(), 0)

    // 多 Lease 并发与世代隔离
    let sharedKey = "mac_shared_partial"
    let l1 = store.acquireLease(for: sharedKey, policy: .video)
    _ = store.preparePartialSession(
      for: sharedKey,
      lease: l1,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    _ = store.updateSessionMetadata(
      for: sharedKey,
      lease: l1,
      contentLength: 300,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: nil
    )
    _ = store.writePartialData(Data(repeating: 0x10, count: 100), at: 0, for: sharedKey, lease: l1)

    let l2 = store.acquireLease(for: sharedKey, policy: .video)
    XCTAssertEqual(store.activeLeaseCount(for: sharedKey), 2)
    let m2 = store.preparePartialSession(
      for: sharedKey,
      lease: l2,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    XCTAssertEqual(m2?.ranges, [PlayerByteRange(start: 0, end: 100)])

    l1.releaseOnce()
    l1.releaseOnce()
    XCTAssertEqual(store.activeLeaseCount(for: sharedKey), 1)

    let bumped = store.updateSessionMetadata(
      for: sharedKey,
      lease: l2,
      contentLength: 180,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"new-etag\""
    )
    XCTAssertEqual(bumped?.didBumpGeneration, true)
    XCTAssertEqual(bumped?.generation, 2)
    XCTAssertNil(
      store.writePartialData(Data(repeating: 0x99, count: 10), at: 0, for: sharedKey, lease: l2)
    )

    let l2New = store.renewLease(l2)
    XCTAssertEqual(l2New.generation, 2)
    XCTAssertNotNil(
      store.writePartialData(Data(repeating: 0x44, count: 180), at: 0, for: sharedKey, lease: l2New)
    )
    XCTAssertNotNil(store.promoteToCompleteIfReady(for: sharedKey, lease: l2New, eofReached: false))
    l2New.releaseOnce()
  }

  func testHeaderRedirectPolicyRFC9110AndBoundedWindow() {
    let domains = ["nga.cn", "ngabbs.com"]
    let exactHosts = ["forum.example.com"]
    XCTAssertTrue(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "bbs.nga.cn",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    XCTAssertTrue(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "forum.example.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    XCTAssertFalse(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "evil.forum.example.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    XCTAssertFalse(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialURL: URL(string: "https://forum.example.com/a.mp4")!,
        targetURL: URL(string: "https://forum.example.com:8443/a.mp4")!,
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    XCTAssertTrue(
      StreamingPlayerResourceLoader.shouldRejectInsecureDowngrade(
        initialURL: URL(string: "https://bbs.nga.cn/a.mp4")!,
        targetURL: URL(string: "http://bbs.nga.cn/a.mp4")!,
        headers: ["Authorization": "Bearer token"]
      )
    )
    XCTAssertFalse(
      StreamingPlayerResourceLoader.isFullStreamEOF(
        statusCode: 206,
        requestedStart: 0,
        writeOffset: 1024,
        knownContentLength: 4096
      )
    )
    XCTAssertTrue(
      StreamingPlayerResourceLoader.isFullStreamEOF(
        statusCode: 200,
        requestedStart: 0,
        writeOffset: 1024,
        knownContentLength: -1
      )
    )

    XCTAssertNil(StreamingPlayerResourceLoader.validate206ContentRange("bytes 5-9/100", expectedStart: 0))
    XCTAssertNil(StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-100/100", expectedStart: 0))
    XCTAssertNil(StreamingPlayerResourceLoader.parseContentRange("bytes 10-9223372036854775807/*"))
    XCTAssertNil(
      StreamingPlayerResourceLoader.validate206ContentRange(
        "bytes 10-9223372036854775807/*",
        expectedStart: 10
      )
    )
    XCTAssertEqual(
      StreamingPlayerResourceLoader.validate206ContentRange(
        "bytes 10-9223372036854775806/*",
        expectedStart: 10
      ),
      Validated206Range(start: 10, end: Int64.max - 1, total: nil)
    )
    XCTAssertEqual(
      StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-99/500", expectedStart: 0),
      Validated206Range(start: 0, end: 99, total: 500)
    )
    XCTAssertEqual(StreamingPlayerResourceLoader.parse416ContentRange("bytes */500"), 500)
    XCTAssertNil(StreamingPlayerResourceLoader.parse416ContentRange("bytes */*"))

    let head = StreamingPlayerResourceLoader.computeBoundedDemand(
      currentOffset: 0,
      requestedOffset: 0,
      requestedLength: 10 * 1024 * 1024,
      requestsAllToEnd: true,
      knownContentLength: -1,
      cachedRanges: []
    )
    XCTAssertEqual(head?.start, 0)
    XCTAssertEqual(head?.end, StreamingPlayerResourceLoader.initialProbeBytes)
    XCTAssertEqual(head?.priority, .high)
  }

  func testSparsePartAccountingTruncationAndCoordinatorCancel() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 128 * 1024 * 1024,
      maxSingleFileBytes: 64 * 1024 * 1024,
      maxVideoSingleFileBytes: 100 * 1024 * 1024,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )

    // 1. 稀疏 .part 占用不按 64 MiB 虚报
    let sparseKey = "mac_sparse"
    let sLease = store.acquireLease(for: sparseKey, policy: .video)
    _ = store.preparePartialSession(
      for: sparseKey,
      lease: sLease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    _ = store.updateSessionMetadata(
      for: sparseKey,
      lease: sLease,
      contentLength: 65 * 1024 * 1024,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"sp1\""
    )
    _ = store.writePartialData(
      Data(repeating: 0x3C, count: 4096),
      at: 64 * 1024 * 1024,
      for: sparseKey,
      lease: sLease
    )
    let used = store.cacheSizeBytes()
    XCTAssertGreaterThan(used, 0)
    XCTAssertLessThan(used, 1024 * 1024)
    sLease.releaseOnce()

    // 2. 转正截断校验：.part 尾部多余字节截断并验证 actualSize == contentLength
    let truncKey = "mac_trunc"
    let truncPayload = Data((0..<200).map { UInt8($0) })
    let tLease = store.acquireLease(for: truncKey, policy: .video)
    _ = store.preparePartialSession(
      for: truncKey,
      lease: tLease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    _ = store.updateSessionMetadata(
      for: truncKey,
      lease: tLease,
      contentLength: Int64(truncPayload.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"tr1\""
    )
    _ = store.writePartialData(truncPayload, at: 0, for: truncKey, lease: tLease)
    let partURL = dir.appendingPathComponent("\(truncKey).part")
    let extraHandle = try FileHandle(forUpdating: partURL)
    try extraHandle.seekToEnd()
    try extraHandle.write(contentsOf: Data(repeating: 0xEE, count: 32))
    try extraHandle.close()
    let promotedURL = store.promoteToCompleteIfReady(for: truncKey, lease: tLease, eofReached: false)
    XCTAssertNotNil(promotedURL)
    XCTAssertEqual(try Data(contentsOf: promotedURL!), truncPayload)
    tLease.releaseOnce()

    // 3. 协调器：畸形 206 拒写、有界请求与最后消费者取消
    let smallStore = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 4096,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )
    let coord = StreamingCacheCoordinator(
      cache: smallStore,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockMacHTTPProtocol.self]
    )
    defer { coord.invalidate() }

    MockMacHTTPProtocol.reset { _ in
      MockMacHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: ["Content-Range": "bytes 0-9/100"],
        body: Data(repeating: 0xAA, count: 25) // 超出 end-start+1 = 10 字节，属于异常 206
      )
    }
    let badKey = "mac_bad_206_overflow"
    let bLease = smallStore.acquireLease(for: badKey, policy: .video)
    _ = smallStore.preparePartialSession(
      for: badKey,
      lease: bLease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let errExp = expectation(description: "overflow 206 rejected")
    let bCid = UUID()
    var capturedErr: PlayerStructuredError?
    coord.registerConsumer(
      consumerId: bCid,
      cacheKey: badKey,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/bad206.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: smallStore.currentMeta(for: badKey)!,
      needsCrossSessionValidation: false,
      callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
        loaderQueue: .main,
        onDataOrStateUpdated: { _, _ in },
        onGenerationChanged: { _ in },
        onFullStreamEOF: {},
        onFatalError: { err in
          capturedErr = err
          coord.unregisterConsumer(consumerId: bCid, cacheKey: badKey)
          errExp.fulfill()
        }
      )
    )
    coord.updateConsumerDemand(
      consumerId: bCid,
      cacheKey: badKey,
      generation: bLease.generation,
      demands: [ConsumerDemandRange(start: 0, end: 131072, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    wait(for: [errExp], timeout: 2.0)
    XCTAssertEqual(capturedErr?.httpStatus, 206)
    XCTAssertNil(smallStore.readAvailableData(for: badKey, policy: .video, from: 10, maxLength: 20))
    for _ in 0..<20 where coord.activeTaskCount(for: badKey) > 0 {
      Thread.sleep(forTimeInterval: 0.01)
    }
    XCTAssertEqual(coord.activeTaskCount(for: badKey), 0)
    bLease.releaseOnce()

    MockMacHTTPProtocol.reset { req in
      let range = req.value(forHTTPHeaderField: "Range") ?? ""
      XCTAssertTrue(range.hasPrefix("bytes="))
      XCTAssertFalse(range.hasSuffix("-"))
      return MockMacHTTPProtocol.ResponsePlan(
        statusCode: 200,
        headers: ["Content-Length": "300"],
        body: Data(repeating: 0x55, count: 300),
        delaySeconds: 0.2
      )
    }

    let coordKey = "mac_coord_cancel"
    let cLease = smallStore.acquireLease(for: coordKey, policy: .video)
    _ = smallStore.preparePartialSession(
      for: coordKey,
      lease: cLease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let cid = UUID()
    let registeredExp = expectation(description: "request started")
    coord.registerConsumer(
      consumerId: cid,
      cacheKey: coordKey,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/seq.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: smallStore.currentMeta(for: coordKey)!,
      needsCrossSessionValidation: false,
      callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
        loaderQueue: .main,
        onDataOrStateUpdated: { _, _ in },
        onGenerationChanged: { _ in },
        onFullStreamEOF: {},
        onFatalError: { _ in }
      )
    )
    coord.updateConsumerDemand(
      consumerId: cid,
      cacheKey: coordKey,
      generation: cLease.generation,
      demands: [ConsumerDemandRange(start: 10, end: 131082, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      registeredExp.fulfill()
    }
    wait(for: [registeredExp], timeout: 2.0)
    XCTAssertEqual(coord.activeTaskCount(for: coordKey), 1)

    coord.unregisterConsumer(consumerId: cid, cacheKey: coordKey)
    XCTAssertEqual(coord.activeTaskCount(for: coordKey), 0)
    cLease.releaseOnce()
  }

  func testLoaderCancelFollowedByImmediateDeinitCleansConsumerTaskAndLease() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 4096,
      maxVideoSingleFileBytes: 4096,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )
    let coord = StreamingCacheCoordinator(
      cache: store,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0.2,
      protocolClasses: [MockMacHTTPProtocol.self]
    )
    defer { coord.invalidate() }

    let key = "mac_loader_dealloc_regression"
    let remoteURL = URL(string: "https://media.nga.cn/mac_leak_regression.mp4")!
    let customURL = StreamingPlayerResourceLoader.customSchemeURL(for: remoteURL)!

    var loader: StreamingPlayerResourceLoader? = StreamingPlayerResourceLoader(
      originalURL: remoteURL,
      cacheKey: key,
      policy: .video,
      headers: [:],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      cache: store,
      coordinator: coord,
      onBufferedUpdated: { _, _ in },
      onFatalError: { _ in }
    )
    weak var weakLoader = loader
    let loaderQueue = loader!.loaderQueue

    var asset: AVURLAsset? = AVURLAsset(url: customURL)
    asset!.resourceLoader.setDelegate(loader, queue: loaderQueue)

    let startedExp = expectation(description: "upstream request started")
    var fulfilled = false
    MockMacHTTPProtocol.reset(
      onRequestStarted: { _ in
        if !fulfilled {
          fulfilled = true
          startedExp.fulfill()
        }
      },
      handler: { _ in
        MockMacHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: ["Content-Range": "bytes 0-131071/1048576", "Accept-Ranges": "bytes"],
          body: Data(repeating: 0x55, count: 1024),
          delaySeconds: 1.0
        )
      }
    )
    asset!.loadValuesAsynchronously(forKeys: ["playable"]) {}
    wait(for: [startedExp], timeout: 3.0)

    XCTAssertEqual(coord.activeTaskCount(for: key), 1)
    XCTAssertGreaterThanOrEqual(store.activeLeaseCount(for: key), 1)

    // 先阻塞 loaderQueue，再立即 cancel() 并释放强引用，验证 self 先析构后仍完整回收
    let gate = DispatchSemaphore(value: 0)
    loaderQueue.async {
      gate.wait()
    }

    loader?.cancel()
    loader = nil
    asset?.cancelLoading()
    asset = nil
    XCTAssertNil(weakLoader)

    gate.signal()

    let cleanedExp = expectation(description: "cleanup completed")
    DispatchQueue.global().async {
      for _ in 0..<40 {
        if coord.activeTaskCount(for: key) == 0 && store.activeLeaseCount(for: key) == 0 {
          cleanedExp.fulfill()
          return
        }
        Thread.sleep(forTimeInterval: 0.025)
      }
      cleanedExp.fulfill()
    }
    wait(for: [cleanedExp], timeout: 3.0)

    XCTAssertEqual(coord.activeTaskCount(for: key), 0)
    XCTAssertEqual(store.activeLeaseCount(for: key), 0)
  }

  func testPostPromotionWritePartialDataDoesNotRecreatePartFile() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 4096,
      maxVideoSingleFileBytes: 4096,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )

    let key = "mac_post_promote_no_part"
    let payload = Data((0..<100).map { UInt8($0) })
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    _ = store.updateSessionMetadata(
      for: key,
      lease: lease,
      contentLength: Int64(payload.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"done1\""
    )
    _ = store.writePartialData(payload, at: 0, for: key, lease: lease)
    let promotedURL = store.promoteToCompleteIfReady(for: key, lease: lease, eofReached: false)
    XCTAssertNotNil(promotedURL)

    XCTAssertNil(store.writePartialData(Data(repeating: 0xEE, count: 10), at: 0, for: key, lease: lease))
    lease.releaseOnce()

    let partURL = dir.appendingPathComponent("\(key).part")
    let completeURL = dir.appendingPathComponent("\(key).mp4")
    XCTAssertFalse(FileManager.default.fileExists(atPath: partURL.path))
    XCTAssertEqual(try Data(contentsOf: completeURL), payload)
  }

  func testNonRangeSequentialDiskWriteIncompleteRejectsEvictedBackwardSeek() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )
    let coord = StreamingCacheCoordinator(
      cache: store,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockMacHTTPProtocol.self]
    )
    defer { coord.invalidate() }

    let key = "mac_nonrange_incomplete_backseek"
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let update = store.updateSessionMetadata(
      for: key,
      lease: lease,
      contentLength: 1024,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: false,
      etag: nil
    )
    XCTAssertEqual(update?.mode, .nonRangeSequentialStreaming)

    let writeRes = store.writePartialData(Data(repeating: 0x3A, count: 600), at: 0, for: key, lease: lease)
    XCTAssertEqual(writeRes?.meta.ranges.isEmpty, true)
    XCTAssertEqual(store.maxReceivedEnd(for: key, lease: lease), 600)

    store.trimMemory()
    XCTAssertNil(store.readAvailableData(for: key, policy: .video, from: 100, maxLength: 64))
    XCTAssertTrue(
      StreamingPlayerResourceLoader.shouldRejectUnsatisfiableNonRangeSeek(
        mode: .nonRangeSequentialStreaming,
        acceptRanges: false,
        currentOffset: 100,
        ranges: writeRes?.meta.ranges ?? [],
        maxReceivedEnd: store.maxReceivedEnd(for: key, lease: lease),
        hasMoreCachedData: false
      )
    )

    MockMacHTTPProtocol.reset { _ in
      MockMacHTTPProtocol.ResponsePlan(statusCode: 200, headers: ["Content-Length": "1024"], body: Data())
    }
    let cid = UUID()
    coord.registerConsumer(
      consumerId: cid,
      cacheKey: key,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/mac_nonrange_backseek.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: store.currentMeta(for: key)!,
      needsCrossSessionValidation: false,
      callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
        loaderQueue: .main,
        onDataOrStateUpdated: { _, _ in },
        onGenerationChanged: { _ in },
        onFullStreamEOF: {},
        onFatalError: { _ in }
      )
    )
    coord.updateConsumerDemand(
      consumerId: cid,
      cacheKey: key,
      generation: lease.generation,
      demands: [ConsumerDemandRange(start: 100, end: 400, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    let waitExp = expectation(description: "wait coordinator check")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      waitExp.fulfill()
    }
    wait(for: [waitExp], timeout: 1.0)
    XCTAssertTrue(
      MockMacHTTPProtocol.snapshotRequests().filter { $0.url?.path == "/mac_nonrange_backseek.mp4" }.isEmpty
    )
    coord.unregisterConsumer(consumerId: cid, cacheKey: key)
    lease.releaseOnce()
  }

  func testMalformed206Int64MaxEndEmitsNetwork206WithoutTrapping() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
    let coord = StreamingCacheCoordinator(
      cache: store,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockMacHTTPProtocol.self]
    )
    defer { coord.invalidate() }

    MockMacHTTPProtocol.reset { _ in
      MockMacHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: ["Content-Range": "bytes 10-9223372036854775807/*"],
        body: Data(repeating: 0x22, count: 16)
      )
    }

    let key = "mac_overflow_206_int64max"
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let errExp = expectation(description: "int64 max 206 rejected")
    let cid = UUID()
    var capturedErr: PlayerStructuredError?
    coord.registerConsumer(
      consumerId: cid,
      cacheKey: key,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/mac_int64max.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: store.currentMeta(for: key)!,
      needsCrossSessionValidation: false,
      callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
        loaderQueue: .main,
        onDataOrStateUpdated: { _, _ in },
        onGenerationChanged: { _ in },
        onFullStreamEOF: {},
        onFatalError: { err in
          capturedErr = err
          coord.unregisterConsumer(consumerId: cid, cacheKey: key)
          errExp.fulfill()
        }
      )
    )
    coord.updateConsumerDemand(
      consumerId: cid,
      cacheKey: key,
      generation: lease.generation,
      demands: [ConsumerDemandRange(start: 10, end: 131082, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    wait(for: [errExp], timeout: 2.0)
    XCTAssertEqual(capturedErr, PlayerStructuredError(code: "network", httpStatus: 206))
    lease.releaseOnce()
  }

  func testCrossOriginRedirectUsesAllowlistAndStickyStripping() throws {
    let filtered = StreamingPlayerResourceLoader.filterSafeRedirectHeaders([
      "Cookie": "ngaPassportUid=1",
      "Authorization": "Bearer secret",
      "X-Custom-Token": "custom-secret",
      "X-Api-Key": "api-key",
      "Accept": "*/*",
      "Accept-Language": "zh-CN",
      "User-Agent": "FNGA-Mac/1.0",
      "Range": "bytes=0-63",
    ])
    XCTAssertNil(filtered["Cookie"])
    XCTAssertNil(filtered["Authorization"])
    XCTAssertNil(filtered["X-Custom-Token"])
    XCTAssertNil(filtered["X-Api-Key"])
    XCTAssertEqual(filtered["Accept"], "*/*")
    XCTAssertEqual(filtered["Accept-Language"], "zh-CN")
    XCTAssertEqual(filtered["User-Agent"], "FNGA-Mac/1.0")
    XCTAssertEqual(filtered["Range"], "bytes=0-63")

    let dir = try makeTempDir()
    let store = PlayerCacheStore(directory: dir, maxDiskBytes: 8192)
    let coord = StreamingCacheCoordinator(
      cache: store,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockMacHTTPProtocol.self]
    )
    defer { coord.invalidate() }

    let payload = Data(repeating: 0x6C, count: 64)
    MockMacHTTPProtocol.reset { req in
      switch req.url?.host?.lowercased() {
      case "bbs.nga.cn":
        return MockMacHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://attachments.nga.cn/mac_trusted_hop.mp4"
        )
      case "attachments.nga.cn":
        return MockMacHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://evil.example.com/mac_hop1.mp4"
        )
      case "evil.example.com":
        return MockMacHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://img.nga.cn/mac_final.mp4"
        )
      case "img.nga.cn":
        return MockMacHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: ["Content-Range": "bytes 0-63/64", "Accept-Ranges": "bytes"],
          body: payload
        )
      default:
        return MockMacHTTPProtocol.ResponsePlan(statusCode: 404)
      }
    }

    let key = "mac_sticky_redirect"
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let cid = UUID()
    let doneExp = expectation(description: "sticky redirect completed")
    var fulfilled = false
    coord.registerConsumer(
      consumerId: cid,
      cacheKey: key,
      policy: .video,
      originalURL: URL(string: "https://bbs.nga.cn/mac_start.mp4")!,
      headers: [
        "Cookie": "ngaPassportUid=99",
        "Authorization": "Bearer mac-secret",
        "Referer": "https://bbs.nga.cn/read.php?tid=200",
        "X-Custom-Token": "mac-custom-token",
        "X-Api-Key": "mac-api-key",
        "User-Agent": "FNGA-Mac/1.0",
        "Accept-Language": "zh-CN",
      ],
      allowedCredentialDomains: ["nga.cn"],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: store.currentMeta(for: key)!,
      needsCrossSessionValidation: false,
      callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
        loaderQueue: .main,
        onDataOrStateUpdated: { _, _ in
          if !fulfilled, store.readAvailableData(for: key, policy: .video, from: 0, maxLength: 64) == payload {
            fulfilled = true
            doneExp.fulfill()
          }
        },
        onGenerationChanged: { _ in },
        onFullStreamEOF: {},
        onFatalError: { _ in
          if !fulfilled {
            fulfilled = true
            doneExp.fulfill()
          }
        }
      )
    )
    coord.updateConsumerDemand(
      consumerId: cid,
      cacheKey: key,
      generation: lease.generation,
      demands: [ConsumerDemandRange(start: 0, end: 64, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    wait(for: [doneExp], timeout: 3.0)

    let requests = MockMacHTTPProtocol.snapshotRequests()
    let trustedHopReq = try XCTUnwrap(requests.first { $0.url?.host == "attachments.nga.cn" })
    let untrustedReq = try XCTUnwrap(requests.first { $0.url?.host == "evil.example.com" })
    let backToTrustedReq = try XCTUnwrap(requests.first { $0.url?.host == "img.nga.cn" })

    XCTAssertEqual(trustedHopReq.value(forHTTPHeaderField: "Cookie"), "ngaPassportUid=99")
    XCTAssertEqual(trustedHopReq.value(forHTTPHeaderField: "X-Custom-Token"), "mac-custom-token")
    XCTAssertEqual(trustedHopReq.value(forHTTPHeaderField: "X-Api-Key"), "mac-api-key")

    for stripped in ["Cookie", "Authorization", "Referer", "X-Custom-Token", "X-Api-Key"] {
      XCTAssertNil(untrustedReq.value(forHTTPHeaderField: stripped))
      XCTAssertNil(backToTrustedReq.value(forHTTPHeaderField: stripped))
    }
    XCTAssertEqual(untrustedReq.value(forHTTPHeaderField: "User-Agent"), "FNGA-Mac/1.0")
    XCTAssertEqual(untrustedReq.value(forHTTPHeaderField: "Accept-Language"), "zh-CN")
    XCTAssertEqual(untrustedReq.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
    XCTAssertEqual(backToTrustedReq.value(forHTTPHeaderField: "User-Agent"), "FNGA-Mac/1.0")
    XCTAssertEqual(backToTrustedReq.value(forHTTPHeaderField: "Accept-Encoding"), "identity")

    coord.unregisterConsumer(consumerId: cid, cacheKey: key)
    lease.releaseOnce()
  }

  func testPostLeaseReleaseEvictsOverCapAndAccountsForInFlightReservations() throws {
    let dir = try makeTempDir()
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 800,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )

    let leaseA = store.acquireLease(for: "mac_conc_a", policy: .video)
    _ = store.preparePartialSession(for: "mac_conc_a", lease: leaseA, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "mac_conc_a",
      lease: leaseA,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"ma\""
    )
    _ = store.writePartialData(Data(repeating: 0x1A, count: 400), at: 0, for: "mac_conc_a", lease: leaseA)
    XCTAssertNotNil(store.promoteToCompleteIfReady(for: "mac_conc_a", lease: leaseA, eofReached: false))

    let leaseB = store.acquireLease(for: "mac_conc_b", policy: .video)
    _ = store.preparePartialSession(for: "mac_conc_b", lease: leaseB, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "mac_conc_b",
      lease: leaseB,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"mb\""
    )
    _ = store.writePartialData(Data(repeating: 0x2B, count: 400), at: 0, for: "mac_conc_b", lease: leaseB)
    XCTAssertNotNil(store.promoteToCompleteIfReady(for: "mac_conc_b", lease: leaseB, eofReached: false))

    XCTAssertGreaterThan(store.cacheSizeBytes(), 800)

    leaseA.releaseOnce()
    XCTAssertLessThanOrEqual(store.cacheSizeBytes(), 800)
    XCTAssertNil(store.lookupComplete(for: "mac_conc_a", policy: .video))
    XCTAssertNotNil(store.lookupComplete(for: "mac_conc_b", policy: .video))

    leaseB.releaseOnce()
    let leaseC = store.acquireLease(for: "mac_conc_c", policy: .video)
    _ = store.preparePartialSession(for: "mac_conc_c", lease: leaseC, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "mac_conc_c",
      lease: leaseC,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"mc\""
    )
    XCTAssertNil(store.lookupComplete(for: "mac_conc_b", policy: .video))
    leaseC.releaseOnce()
  }

  func testEmptyResponsesAndTruncated206FailBoundedWithoutInfiniteRetry() throws {
    let cases: [(name: String, plan: MockMacHTTPProtocol.ResponsePlan, expected: PlayerStructuredError)] = [
      (
        name: "mac_http_204",
        plan: MockMacHTTPProtocol.ResponsePlan(statusCode: 204),
        expected: PlayerStructuredError(code: "invalid_content", httpStatus: 204)
      ),
      (
        name: "mac_empty_200",
        plan: MockMacHTTPProtocol.ResponsePlan(
          statusCode: 200,
          headers: ["Content-Length": "0"],
          body: Data()
        ),
        expected: PlayerStructuredError(code: "invalid_content", httpStatus: 200)
      ),
      (
        name: "mac_truncated_206",
        plan: MockMacHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: ["Content-Range": "bytes 0-127/256"],
          body: Data(repeating: 0x5A, count: 16)
        ),
        expected: PlayerStructuredError(code: "network", httpStatus: 206)
      ),
    ]

    for testCase in cases {
      let dir = try makeTempDir()
      let store = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
      let coord = StreamingCacheCoordinator(
        cache: store,
        zeroDemandGraceInterval: 0,
        protocolClasses: [MockMacHTTPProtocol.self]
      )
      defer { coord.invalidate() }

      MockMacHTTPProtocol.reset { _ in testCase.plan }

      let key = "bounded_\(testCase.name)"
      let lease = store.acquireLease(for: key, policy: .video)
      _ = store.preparePartialSession(
        for: key,
        lease: lease,
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4"
      )
      let exp = expectation(description: "bounded_\(testCase.name)")
      var observedError: PlayerStructuredError?
      let cid = UUID()
      coord.registerConsumer(
        consumerId: cid,
        cacheKey: key,
        policy: .video,
        originalURL: URL(string: "https://media.nga.cn/\(testCase.name).mp4")!,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4",
        meta: store.currentMeta(for: key)!,
        needsCrossSessionValidation: false,
        callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
          loaderQueue: .main,
          onDataOrStateUpdated: { _, _ in },
          onGenerationChanged: { _ in },
          onFullStreamEOF: {},
          onFatalError: { err in
            observedError = err
            exp.fulfill()
          }
        )
      )
      coord.updateConsumerDemand(
        consumerId: cid,
        cacheKey: key,
        generation: lease.generation,
        demands: [ConsumerDemandRange(start: 0, end: 128, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
      wait(for: [exp], timeout: 3.0)
      XCTAssertEqual(observedError, testCase.expected)
      XCTAssertEqual(MockMacHTTPProtocol.snapshotRequests().count, 1)
      coord.unregisterConsumer(consumerId: cid, cacheKey: key)
      lease.releaseOnce()
    }
  }
}
