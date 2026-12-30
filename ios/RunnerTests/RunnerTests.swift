import AVFoundation
import Flutter
import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import Runner

private final class MockHTTPProtocol: URLProtocol, @unchecked Sendable {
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
      client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse))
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

@Suite(.serialized)
struct RunnerTests {

  private func makeTempDir(_ prefix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("\(prefix)_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  @Test func playerByteRangeMerging() {
    let merged = PlayerByteRange.merge([
      PlayerByteRange(start: 100, end: 200),
      PlayerByteRange(start: 0, end: 120),
      PlayerByteRange(start: 300, end: 400),
    ])
    #expect(merged == [
      PlayerByteRange(start: 0, end: 200),
      PlayerByteRange(start: 300, end: 400),
    ])
    #expect(PlayerByteRange.firstCoveredLength(in: merged, from: 20) == 180)
    #expect(PlayerByteRange.firstCoveredLength(in: merged, from: 250) == 0)
  }

  @Test func playerCachePolicyBudgetsAndVideoBypassL1() throws {
    #expect(PlayerCachePolicy.sharedMaxDiskBytes == 512 * 1024 * 1024)
    #expect(PlayerCachePolicy.audioMaxSingleFileBytes == 64 * 1024 * 1024)
    #expect(PlayerCachePolicy.videoMaxSingleFileBytes == 100 * 1024 * 1024)
    #expect(PlayerCachePolicy.audio.allowsMemoryCache)
    #expect(!PlayerCachePolicy.video.allowsMemoryCache)

    let dir = try makeTempDir("fnga_ios_policy")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 4096,
      maxSingleFileBytes: 1024,
      maxVideoSingleFileBytes: 2048,
      maxMemoryBytes: 1024,
      maxMemoryEntryBytes: 512,
      maxActiveChunkBytes: 1024
    )

    // 1. 视频策略写入、转正与读取均完全绕过 L1 整文件内存缓存
    let videoBytes = Data((0..<300).map { UInt8($0 & 0xFF) })
    let videoKey = "video_bypass_l1"
    let vLease = store.acquireLease(for: videoKey, policy: .video)
    _ = store.preparePartialSession(for: videoKey, lease: vLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: videoKey,
      lease: vLease,
      contentLength: Int64(videoBytes.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"v1\""
    )
    _ = store.writePartialData(videoBytes, at: 0, for: videoKey, lease: vLease)
    #expect(store.promoteToCompleteIfReady(for: videoKey, lease: vLease, eofReached: true) != nil)
    #expect(store.activeMemoryCacheBytes() == 0)
    vLease.releaseOnce()

    let videoHit = store.lookupComplete(for: videoKey, policy: .video)
    #expect(videoHit?.memoryData == nil)
    #expect(videoHit?.fileURL != nil)
    #expect(store.activeMemoryCacheBytes() == 0)

    // 2. 音频策略正常命中并预热 L1 内存缓存
    let audioBytes = Data((0..<80).map { UInt8($0) })
    let audioKey = "audio_l1_hit"
    let aLease = store.acquireLease(for: audioKey, policy: .audio)
    _ = store.preparePartialSession(for: audioKey, lease: aLease, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
    _ = store.updateSessionMetadata(
      for: audioKey,
      lease: aLease,
      contentLength: Int64(audioBytes.count),
      mimeType: "audio/mpeg",
      fileExtension: "mp3",
      acceptRanges: true,
      etag: "\"a1\""
    )
    _ = store.writePartialData(audioBytes, at: 0, for: audioKey, lease: aLease)
    #expect(store.promoteToCompleteIfReady(for: audioKey, lease: aLease, eofReached: true) != nil)
    aLease.releaseOnce()

    let memHit = store.lookupComplete(for: audioKey, policy: .audio)
    #expect(memHit?.memoryData == audioBytes)
    #expect(store.activeMemoryCacheBytes() == audioBytes.count)

    // 即使音频已缓存到 L1，按 .video 策略查询仍跳过 L1 仅走磁盘
    let crossPolicyHit = store.lookupComplete(for: audioKey, policy: .video)
    #expect(crossPolicyHit?.memoryData == nil)
    #expect(crossPolicyHit?.fileURL != nil)

    store.trimMemory()
    let diskHit = store.lookupComplete(for: audioKey, policy: .audio)
    #expect(diskHit?.memoryData == nil)
    #expect(diskHit?.fileURL != nil)
  }

  @Test func cacheLeaseIdempotencyMultiConsumerAndGenerationIsolation() throws {
    let dir = try makeTempDir("fnga_ios_lease")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 1024,
      maxVideoSingleFileBytes: 2048,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 512
    )

    let key = "shared_video_key"
    let lease1 = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(for: key, lease: lease1, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: key,
      lease: lease1,
      contentLength: 200,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: nil // 无强 ETag
    )
    let firstHalf = Data(repeating: 0x11, count: 100)
    _ = store.writePartialData(firstHalf, at: 0, for: key, lease: lease1)

    // 第二个消费者接入同 key，不得重置已有 writeHandle / 删除 .part
    let lease2 = store.acquireLease(for: key, policy: .video)
    #expect(store.activeLeaseCount(for: key) == 2)
    let meta2 = store.preparePartialSession(for: key, lease: lease2, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    #expect(meta2?.ranges == [PlayerByteRange(start: 0, end: 100)])
    #expect(store.readAvailableData(for: key, policy: .video, from: 0, maxLength: 100) == firstHalf)

    // lease1 幂等释放 3 次不得耗尽 lease2 计数
    lease1.releaseOnce()
    lease1.releaseOnce()
    lease1.releaseOnce()
    #expect(store.activeLeaseCount(for: key) == 1)
    store.clearCache()
    #expect(store.readAvailableData(for: key, policy: .video, from: 0, maxLength: 100) == firstHalf)

    // ETag 变更触发 generation 递增，旧世代租约写入被拦截
    let updateResult = store.updateSessionMetadata(
      for: key,
      lease: lease2,
      contentLength: 160,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"etag-v2\""
    )
    #expect(updateResult?.didBumpGeneration == true)
    #expect(updateResult?.generation == 2)

    // lease2 仍持有旧 generation=1，写入必须被拒绝
    let staleWrite = store.writePartialData(Data(repeating: 0x22, count: 50), at: 0, for: key, lease: lease2)
    #expect(staleWrite == nil)

    // 换发新世代租约后可正常写入与转正
    let lease2Renewed = store.renewLease(lease2)
    #expect(lease2Renewed.generation == 2)
    #expect(store.activeLeaseCount(for: key) == 1)
    let v2Payload = Data(repeating: 0x33, count: 160)
    #expect(store.writePartialData(v2Payload, at: 0, for: key, lease: lease2Renewed) != nil)
    #expect(store.promoteToCompleteIfReady(for: key, lease: lease2Renewed, eofReached: false) != nil)

    // 完整文件在持有租约期间受 clearCache 保护
    store.clearCache()
    #expect(store.lookupComplete(for: key, policy: .video)?.fileURL != nil)
    lease2Renewed.releaseOnce()
    #expect(store.activeLeaseCount(for: key) == 0)
  }

  @Test func sparsePartAccountingTruncationPromotionAndAtomicExport() throws {
    let dir = try makeTempDir("fnga_ios_sparse_export")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 128 * 1024 * 1024,
      maxSingleFileBytes: 64 * 1024 * 1024,
      maxVideoSingleFileBytes: 100 * 1024 * 1024,
      maxMemoryBytes: 1024,
      maxMemoryEntryBytes: 512,
      maxActiveChunkBytes: 1024
    )

    // 1. 稀疏 .part 尾部写入 4 KiB（偏移 64 MiB）时，统计磁盘占用不得虚报为 64 MiB
    let sparseKey = "sparse_tail_probe"
    let sparseLease = store.acquireLease(for: sparseKey, policy: .video)
    _ = store.preparePartialSession(for: sparseKey, lease: sparseLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: sparseKey,
      lease: sparseLease,
      contentLength: 65 * 1024 * 1024,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"sparse1\""
    )
    let tailChunk = Data(repeating: 0x5A, count: 4096)
    _ = store.writePartialData(tailChunk, at: 64 * 1024 * 1024, for: sparseKey, lease: sparseLease)
    let diskUsed = store.cacheSizeBytes()
    #expect(diskUsed > 0 && diskUsed < 1024 * 1024)
    sparseLease.releaseOnce()

    // 2. 转正截断校验 + 无锁原子导出（失败保留原目标文件）
    let exportKey = "atomic_export_key"
    let payload = Data((0..<256).map { UInt8($0) })
    let lease = store.acquireLease(for: exportKey, policy: .video)
    _ = store.preparePartialSession(for: exportKey, lease: lease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: exportKey,
      lease: lease,
      contentLength: Int64(payload.count),
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"exp1\""
    )
    _ = store.writePartialData(payload, at: 0, for: exportKey, lease: lease)

    // 人为拉长 .part 尾部多余字节，验证转正时截断并精确校验 actualSize == contentLength
    let partURL = dir.appendingPathComponent("\(exportKey).part")
    let handle = try FileHandle(forUpdating: partURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(repeating: 0xFF, count: 64))
    try handle.close()

    let promotedURL = store.promoteToCompleteIfReady(for: exportKey, lease: lease, eofReached: false)
    #expect(promotedURL != nil)
    #expect(try Data(contentsOf: promotedURL!) == payload)
    lease.releaseOnce()

    let destURL = dir.appendingPathComponent("dest.mp4")
    let sentinel = Data("keep-me".utf8)
    try sentinel.write(to: destURL)

    // 未命中键导出失败且必须保留原目标文件
    #expect(!store.exportCachedFile(for: "missing_key", to: destURL))
    #expect(try Data(contentsOf: destURL) == sentinel)

    // 命中导出成功并原子替换
    #expect(store.exportCachedFile(for: exportKey, to: destURL))
    #expect(try Data(contentsOf: destURL) == payload)
  }

  @Test func rfc9110ValidationSecurityAndBoundedDemand() {
    // 严格 206 校验
    let valid = StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-99/500", expectedStart: 0)
    #expect(valid == Validated206Range(start: 0, end: 99, total: 500))
    #expect(StreamingPlayerResourceLoader.validate206ContentRange(nil, expectedStart: 0) == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 10-99/500", expectedStart: 0) == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 50-10/500", expectedStart: 50) == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-500/500", expectedStart: 0) == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-10/0", expectedStart: 0) == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 0-9223372036854775807/*", expectedStart: 0) == nil)
    #expect(StreamingPlayerResourceLoader.parseContentRange("bytes 10-9223372036854775807/*") == nil)
    #expect(StreamingPlayerResourceLoader.validate206ContentRange("bytes 10-9223372036854775807/*", expectedStart: 10) == nil)
    #expect(
      StreamingPlayerResourceLoader.validate206ContentRange(
        "bytes 9223372036854775807-9223372036854775807/*",
        expectedStart: Int64.max
      ) == nil
    )
    let nearMax = StreamingPlayerResourceLoader.validate206ContentRange(
      "bytes 10-9223372036854775806/*",
      expectedStart: 10
    )
    #expect(nearMax == Validated206Range(start: 10, end: Int64.max - 1, total: nil))

    // 416 解析
    #expect(StreamingPlayerResourceLoader.parse416ContentRange("bytes */500") == 500)
    #expect(StreamingPlayerResourceLoader.parse416ContentRange("bytes */*") == nil)
    #expect(StreamingPlayerResourceLoader.parse416ContentRange("bytes */0") == nil)

    // 有界 Range 窗口（永远不无上界）
    let headDemand = StreamingPlayerResourceLoader.computeBoundedDemand(
      currentOffset: 0,
      requestedOffset: 0,
      requestedLength: 50 * 1024 * 1024,
      requestsAllToEnd: true,
      knownContentLength: -1,
      cachedRanges: []
    )
    #expect(headDemand?.start == 0)
    #expect(headDemand?.end == StreamingPlayerResourceLoader.initialProbeBytes)
    #expect(headDemand?.priority == .high)

    let seqDemand = StreamingPlayerResourceLoader.computeBoundedDemand(
      currentOffset: 128 * 1024,
      requestedOffset: 0,
      requestedLength: 50 * 1024 * 1024,
      requestsAllToEnd: true,
      knownContentLength: 50 * 1024 * 1024,
      cachedRanges: []
    )
    #expect(seqDemand?.start == Int64(128 * 1024))
    #expect(seqDemand?.end == Int64(128 * 1024) + StreamingPlayerResourceLoader.sequentialWindowBytes)

    // 协议、端口与 HTTPS 降级校验
    let domains = ["nga.cn", "ngabbs.com"]
    let exactHosts = ["forum.example.com"]
    #expect(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialURL: URL(string: "https://img.nga.cn/a.mp4")!,
        targetURL: URL(string: "https://bbs.nga.cn:443/b.mp4")!,
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialURL: URL(string: "https://img.nga.cn/a.mp4")!,
        targetURL: URL(string: "http://bbs.nga.cn/b.mp4")!,
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialURL: URL(string: "https://forum.example.com/a.mp4")!,
        targetURL: URL(string: "https://forum.example.com:8443/b.mp4")!,
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      StreamingPlayerResourceLoader.shouldRejectInsecureDowngrade(
        initialURL: URL(string: "https://bbs.nga.cn/a.mp4")!,
        targetURL: URL(string: "http://cdn.nga.cn/a.mp4")!,
        headers: ["Cookie": "ngaPassportUid=1"]
      )
    )

    let cfg = StreamingCacheCoordinator.makeSessionConfiguration()
    #expect(cfg.httpShouldSetCookies == false)
    #expect(cfg.httpCookieStorage == nil)
  }

  @Test func coordinatorBoundedRequestsDeduplicationLastCancelAndModes() async throws {
    let dir = try makeTempDir("fnga_ios_coord")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 4096,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )
    let coordinator = StreamingCacheCoordinator(
      cache: store,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockHTTPProtocol.self]
    )
    defer { coordinator.invalidate() }

    // 1. 畸形 206 严禁写入缓存且上抛错误
    MockHTTPProtocol.reset { _ in
      MockHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: ["Content-Range": "bytes 10-19/100"],
        body: Data(repeating: 0xAB, count: 10)
      )
    }

    let badKey = "malformed_206_key"
    let badLease = store.acquireLease(for: badKey, policy: .video)
    _ = store.preparePartialSession(for: badKey, lease: badLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    let badError = await withCheckedContinuation { continuation in
      let cid = UUID()
      coordinator.registerConsumer(
        consumerId: cid,
        cacheKey: badKey,
        policy: .video,
        originalURL: URL(string: "https://media.nga.cn/bad206.mp4")!,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4",
        meta: store.currentMeta(for: badKey)!,
        needsCrossSessionValidation: false,
        callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
          loaderQueue: .main,
          onDataOrStateUpdated: { _, _ in },
          onGenerationChanged: { _ in },
          onFullStreamEOF: {},
          onFatalError: { err in
            coordinator.unregisterConsumer(consumerId: cid, cacheKey: badKey)
            continuation.resume(returning: err)
          }
        )
      )
      coordinator.updateConsumerDemand(
        consumerId: cid,
        cacheKey: badKey,
        generation: badLease.generation,
        demands: [ConsumerDemandRange(start: 0, end: 131072, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
    }
    #expect(badError.httpStatus == 206)
    #expect(store.readAvailableData(for: badKey, policy: .video, from: 0, maxLength: 100) == nil)
    for _ in 0..<40 {
      if coordinator.activeTaskCount(for: badKey) == 0 { break }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    #expect(coordinator.activeTaskCount(for: badKey) == 0)
    badLease.releaseOnce()

    // 2. 同 key 多消费者去重 + 有界 Range 头 + nonCachedRangeStreaming 淘汰后补拉 + 最后消费者取消
    let largePayload = Data((0..<800).map { UInt8($0 & 0xFF) })
    MockHTTPProtocol.reset { req in
      let rangeHeader = req.value(forHTTPHeaderField: "Range") ?? ""
      #expect(rangeHeader.hasPrefix("bytes="))
      #expect(!rangeHeader.hasSuffix("-"))
      return MockHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: [
          "Content-Range": "bytes 0-399/800",
          "Accept-Ranges": "bytes",
          "ETag": "\"large-v1\"",
        ],
        body: largePayload.subdata(in: 0..<400),
        delaySeconds: 0.02
      )
    }

    let largeKey = "large_non_cached_video"
    let c1 = UUID()
    let c2 = UUID()
    let l1 = store.acquireLease(for: largeKey, policy: .video)
    _ = store.preparePartialSession(for: largeKey, lease: l1, preferredExtension: "mp4", preferredMimeType: "video/mp4")

    let cb1 = StreamingCacheCoordinator.ConsumerCallbacks(
      loaderQueue: .main,
      onDataOrStateUpdated: { _, mode in
        #expect(mode == .nonCachedRangeStreaming)
      },
      onGenerationChanged: { _ in },
      onFullStreamEOF: {},
      onFatalError: { _ in }
    )
    let cb2 = StreamingCacheCoordinator.ConsumerCallbacks(
      loaderQueue: .main,
      onDataOrStateUpdated: { _, _ in },
      onGenerationChanged: { _ in },
      onFullStreamEOF: {},
      onFatalError: { _ in }
    )
    coordinator.registerConsumer(
      consumerId: c1,
      cacheKey: largeKey,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/large.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: store.currentMeta(for: largeKey)!,
      needsCrossSessionValidation: false,
      callbacks: cb1
    )
    coordinator.registerConsumer(
      consumerId: c2,
      cacheKey: largeKey,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/large.mp4")!,
      headers: [:],
      allowedCredentialDomains: [],
      allowedCredentialExactHosts: [],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      meta: store.currentMeta(for: largeKey)!,
      needsCrossSessionValidation: false,
      callbacks: cb2
    )
    let demand = [ConsumerDemandRange(start: 0, end: 400, priority: .high, isValidation: false)]
    coordinator.updateConsumerDemand(
      consumerId: c1,
      cacheKey: largeKey,
      generation: l1.generation,
      demands: demand,
      needsCrossSessionValidation: false
    )
    coordinator.updateConsumerDemand(
      consumerId: c2,
      cacheKey: largeKey,
      generation: l1.generation,
      demands: demand,
      needsCrossSessionValidation: false
    )

    for _ in 0..<80 {
      if store.readAvailableData(for: largeKey, policy: .video, from: 0, maxLength: 400)
        == largePayload.subdata(in: 0..<400)
        && coordinator.activeTaskCount(for: largeKey) == 0
      {
        break
      }
      try await Task.sleep(nanoseconds: 15_000_000)
    }

    #expect(
      store.readAvailableData(for: largeKey, policy: .video, from: 0, maxLength: 400)
        == largePayload.subdata(in: 0..<400)
    )
    #expect(MockHTTPProtocol.snapshotRequests().filter { $0.url?.path == "/large.mp4" }.count == 1)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(largeKey).part").path))

    // 内存分片被 trim 后，nonCachedRangeStreaming 仍可再次发起有界 Range 补拉而非卡死
    store.trimMemory()
    #expect(store.readAvailableData(for: largeKey, policy: .video, from: 0, maxLength: 100) == nil)
    coordinator.updateConsumerDemand(
      consumerId: c1,
      cacheKey: largeKey,
      generation: l1.generation,
      demands: demand,
      needsCrossSessionValidation: false
    )
    for _ in 0..<80 {
      if store.readAvailableData(for: largeKey, policy: .video, from: 0, maxLength: 400)
        == largePayload.subdata(in: 0..<400)
        && coordinator.activeTaskCount(for: largeKey) == 0
      {
        break
      }
      try await Task.sleep(nanoseconds: 15_000_000)
    }
    #expect(
      store.readAvailableData(for: largeKey, policy: .video, from: 0, maxLength: 400)
        == largePayload.subdata(in: 0..<400)
    )
    #expect(MockHTTPProtocol.snapshotRequests().filter { $0.url?.path == "/large.mp4" }.count == 2)

    coordinator.unregisterConsumer(consumerId: c1, cacheKey: largeKey)
    coordinator.unregisterConsumer(consumerId: c2, cacheKey: largeKey)
    l1.releaseOnce()
    for _ in 0..<40 {
      if coordinator.activeTaskCount(for: largeKey) == 0 && store.activeLeaseCount(for: largeKey) == 0 {
        break
      }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    #expect(coordinator.activeTaskCount(for: largeKey) == 0)
    #expect(store.activeLeaseCount(for: largeKey) == 0)

    // 3. HTTPS -> HTTP 携带凭据降级重定向必须被拦截，且不得泄露凭据头
    MockHTTPProtocol.reset { _ in
      MockHTTPProtocol.ResponsePlan(
        statusCode: 302,
        headers: [:],
        body: Data(),
        redirectLocation: "http://cdn.nga.cn/downgraded.mp4"
      )
    }
    let dgKey = "downgrade_block_key"
    let dgLease = store.acquireLease(for: dgKey, policy: .video)
    _ = store.preparePartialSession(for: dgKey, lease: dgLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    let dgError = await withCheckedContinuation { continuation in
      let cid = UUID()
      coordinator.registerConsumer(
        consumerId: cid,
        cacheKey: dgKey,
        policy: .video,
        originalURL: URL(string: "https://bbs.nga.cn/video.mp4")!,
        headers: ["Cookie": "ngaPassportUid=42"],
        allowedCredentialDomains: ["nga.cn"],
        allowedCredentialExactHosts: [],
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4",
        meta: store.currentMeta(for: dgKey)!,
        needsCrossSessionValidation: false,
        callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
          loaderQueue: .main,
          onDataOrStateUpdated: { _, _ in },
          onGenerationChanged: { _ in },
          onFullStreamEOF: {},
          onFatalError: { err in
            coordinator.unregisterConsumer(consumerId: cid, cacheKey: dgKey)
            continuation.resume(returning: err)
          }
        )
      )
      coordinator.updateConsumerDemand(
        consumerId: cid,
        cacheKey: dgKey,
        generation: dgLease.generation,
        demands: [ConsumerDemandRange(start: 0, end: 131072, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
    }
    #expect(dgError.code == "network")
    #expect(MockHTTPProtocol.snapshotRequests().filter { $0.url?.path == "/video.mp4" }.count == 1)
    for _ in 0..<40 {
      if coordinator.activeTaskCount(for: dgKey) == 0 { break }
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    #expect(coordinator.activeTaskCount(for: dgKey) == 0)
    dgLease.releaseOnce()

    // 4. Seek 抢占取消无关预取任务（即使只剩最后 1 条上游任务）
    MockHTTPProtocol.reset { req in
      let range = req.value(forHTTPHeaderField: "Range") ?? ""
      if range.hasPrefix("bytes=0-") {
        return MockHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: ["Content-Range": "bytes 0-131071/10485760", "Accept-Ranges": "bytes"],
          body: Data(repeating: 0x1A, count: 1024),
          delaySeconds: 0.4
        )
      }
      return MockHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: ["Content-Range": "bytes 5242880-5373951/10485760", "Accept-Ranges": "bytes"],
        body: Data(repeating: 0x2B, count: 1024)
      )
    }
    let seekKey = "seek_preempt_key"
    let sLease = store.acquireLease(for: seekKey, policy: .video)
    _ = store.preparePartialSession(for: seekKey, lease: sLease, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    let seekCid = UUID()
    let seekDone = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      var resumed = false
      coordinator.registerConsumer(
        consumerId: seekCid,
        cacheKey: seekKey,
        policy: .video,
        originalURL: URL(string: "https://media.nga.cn/seek.mp4")!,
        headers: [:],
        allowedCredentialDomains: [],
        allowedCredentialExactHosts: [],
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4",
        meta: store.currentMeta(for: seekKey)!,
        needsCrossSessionValidation: false,
        callbacks: StreamingCacheCoordinator.ConsumerCallbacks(
          loaderQueue: .main,
          onDataOrStateUpdated: { _, _ in
            if !resumed, store.readAvailableData(for: seekKey, policy: .video, from: 5_242_880, maxLength: 64) != nil {
              resumed = true
              continuation.resume(returning: true)
            }
          },
          onGenerationChanged: { _ in },
          onFullStreamEOF: {},
          onFatalError: { _ in }
        )
      )
      coordinator.updateConsumerDemand(
        consumerId: seekCid,
        cacheKey: seekKey,
        generation: sLease.generation,
        demands: [ConsumerDemandRange(start: 0, end: 131072, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
        coordinator.updateConsumerDemand(
          consumerId: seekCid,
          cacheKey: seekKey,
          generation: sLease.generation,
          demands: [ConsumerDemandRange(start: 5_242_880, end: 5_242_880 + 131_072, priority: .high, isValidation: false)],
          needsCrossSessionValidation: false
        )
      }
    }
    #expect(seekDone)
    coordinator.unregisterConsumer(consumerId: seekCid, cacheKey: seekKey)
    #expect(coordinator.activeTaskCount(for: seekKey) == 0)
    sLease.releaseOnce()
  }

  @Test func loaderCancelFollowedByImmediateDeinitCleansConsumerTaskAndLease() async throws {
    let dir = try makeTempDir("fnga_ios_loader_dealloc")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 4096,
      maxVideoSingleFileBytes: 4096,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )
    let coordinator = StreamingCacheCoordinator(
      cache: store,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0.2,
      protocolClasses: [MockHTTPProtocol.self]
    )
    defer { coordinator.invalidate() }

    let key = "loader_dealloc_regression_key"
    let remoteURL = URL(string: "https://media.nga.cn/leak_regression.mp4")!
    let customURL = StreamingPlayerResourceLoader.customSchemeURL(for: remoteURL)!

    var loader: StreamingPlayerResourceLoader? = StreamingPlayerResourceLoader(
      originalURL: remoteURL,
      cacheKey: key,
      policy: .video,
      headers: [:],
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4",
      cache: store,
      coordinator: coordinator,
      onBufferedUpdated: { _, _ in },
      onFatalError: { _ in }
    )
    weak var weakLoader = loader
    let loaderQueue = loader!.loaderQueue

    var asset: AVURLAsset? = AVURLAsset(url: customURL)
    asset!.resourceLoader.setDelegate(loader, queue: loaderQueue)

    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      var resumed = false
      MockHTTPProtocol.reset(
        onRequestStarted: { _ in
          if !resumed {
            resumed = true
            continuation.resume()
          }
        },
        handler: { _ in
          MockHTTPProtocol.ResponsePlan(
            statusCode: 206,
            headers: ["Content-Range": "bytes 0-131071/1048576", "Accept-Ranges": "bytes"],
            body: Data(repeating: 0x55, count: 1024),
            delaySeconds: 1.0
          )
        }
      )
      asset!.loadValuesAsynchronously(forKeys: ["playable"]) {}
    }

    #expect(coordinator.activeTaskCount(for: key) == 1)
    #expect(store.activeLeaseCount(for: key) >= 1)

    // 先在 loaderQueue 上占位 50ms，确保 cancel() 的异步清理块在 self 释放之后才执行
    let gate = DispatchSemaphore(value: 0)
    loaderQueue.async {
      gate.wait()
    }

    loader?.cancel()
    loader = nil
    asset?.cancelLoading()
    asset = nil
    #expect(weakLoader == nil)

    gate.signal()

    for _ in 0..<40 {
      if coordinator.activeTaskCount(for: key) == 0 && store.activeLeaseCount(for: key) == 0 {
        break
      }
      try await Task.sleep(nanoseconds: 25_000_000)
    }

    #expect(coordinator.activeTaskCount(for: key) == 0)
    #expect(store.activeLeaseCount(for: key) == 0)
  }

  @Test func postPromotionWritePartialDataDoesNotRecreatePartFile() throws {
    let dir = try makeTempDir("fnga_ios_post_promote_part")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 4096,
      maxVideoSingleFileBytes: 4096,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )

    let key = "post_promote_no_part"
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
    #expect(promotedURL != nil)

    // 转正后再调用 writePartialData 不得重新创建孤立 .part 文件
    #expect(store.writePartialData(Data(repeating: 0xEE, count: 10), at: 0, for: key, lease: lease) == nil)
    lease.releaseOnce()

    let partURL = dir.appendingPathComponent("\(key).part")
    let completeURL = dir.appendingPathComponent("\(key).mp4")
    #expect(!FileManager.default.fileExists(atPath: partURL.path))
    #expect(try Data(contentsOf: completeURL) == payload)
  }

  @Test func nonRangeSequentialDiskWriteIncompleteRejectsEvictedBackwardSeek() async throws {
    let dir = try makeTempDir("fnga_ios_nonrange_backseek")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 8192,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )
    let coordinator = StreamingCacheCoordinator(
      cache: store,
      maxGlobalConcurrentTasks: 6,
      maxPerContextConcurrentTasks: 2,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockHTTPProtocol.self]
    )
    defer { coordinator.invalidate() }

    let key = "nonrange_incomplete_backseek"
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
      contentLength: 1024, // 超过 maxVideoSingleFileBytes=512 -> diskWriteIncomplete=true
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: false,
      etag: nil
    )
    #expect(update?.mode == .nonRangeSequentialStreaming)

    // 写入 600B：meta.ranges 因 diskWriteIncomplete 被清空，但 maxReceivedEnd 仍保留为 600
    let writeRes = store.writePartialData(Data(repeating: 0x3A, count: 600), at: 0, for: key, lease: lease)
    #expect(writeRes?.meta.ranges.isEmpty == true)
    #expect(store.maxReceivedEnd(for: key, lease: lease) == 600)

    // 内存分片被 trim 淘汰后，100..<600 偏移倒退 Seek 必须被拒绝
    store.trimMemory()
    #expect(store.readAvailableData(for: key, policy: .video, from: 100, maxLength: 64) == nil)
    #expect(
      StreamingPlayerResourceLoader.shouldRejectUnsatisfiableNonRangeSeek(
        mode: .nonRangeSequentialStreaming,
        acceptRanges: false,
        currentOffset: 100,
        ranges: writeRes?.meta.ranges ?? [],
        maxReceivedEnd: store.maxReceivedEnd(for: key, lease: lease),
        hasMoreCachedData: false
      )
    )

    // 同时验证 Coordinator 也不会向非 Range 服务端发送 Range: bytes=100-... 请求
    MockHTTPProtocol.reset { _ in
      MockHTTPProtocol.ResponsePlan(statusCode: 200, headers: ["Content-Length": "1024"], body: Data())
    }
    let cid = UUID()
    coordinator.registerConsumer(
      consumerId: cid,
      cacheKey: key,
      policy: .video,
      originalURL: URL(string: "https://media.nga.cn/nonrange_backseek.mp4")!,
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
    coordinator.updateConsumerDemand(
      consumerId: cid,
      cacheKey: key,
      generation: lease.generation,
      demands: [ConsumerDemandRange(start: 100, end: 400, priority: .high, isValidation: false)],
      needsCrossSessionValidation: false
    )
    try await Task.sleep(nanoseconds: 50_000_000)
    let backseekRequests = MockHTTPProtocol.snapshotRequests().filter {
      $0.url?.path == "/nonrange_backseek.mp4"
    }
    #expect(backseekRequests.isEmpty)
    coordinator.unregisterConsumer(consumerId: cid, cacheKey: key)
    lease.releaseOnce()
  }

  @Test func malformed206Int64MaxEndEmitsNetwork206WithoutTrapping() async throws {
    let dir = try makeTempDir("fnga_ios_206_int64max")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
    let coordinator = StreamingCacheCoordinator(
      cache: store,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockHTTPProtocol.self]
    )
    defer { coordinator.invalidate() }

    MockHTTPProtocol.reset { _ in
      MockHTTPProtocol.ResponsePlan(
        statusCode: 206,
        headers: ["Content-Range": "bytes 10-9223372036854775807/*"],
        body: Data(repeating: 0x11, count: 16)
      )
    }

    let key = "overflow_206_int64max"
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let error = await withCheckedContinuation { continuation in
      let cid = UUID()
      coordinator.registerConsumer(
        consumerId: cid,
        cacheKey: key,
        policy: .video,
        originalURL: URL(string: "https://media.nga.cn/int64max.mp4")!,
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
            coordinator.unregisterConsumer(consumerId: cid, cacheKey: key)
            continuation.resume(returning: err)
          }
        )
      )
      coordinator.updateConsumerDemand(
        consumerId: cid,
        cacheKey: key,
        generation: lease.generation,
        demands: [ConsumerDemandRange(start: 10, end: 131082, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
    }
    #expect(error == PlayerStructuredError(code: "network", httpStatus: 206))
    lease.releaseOnce()
  }

  @Test func crossOriginRedirectUsesAllowlistAndStickyStripping() async throws {
    // 1. 静态白名单过滤验证：剥离任意自定义鉴权头并仅保留安全头
    let filtered = StreamingPlayerResourceLoader.filterSafeRedirectHeaders([
      "Cookie": "ngaPassportUid=1",
      "Authorization": "Bearer secret",
      "Referer": "https://bbs.nga.cn/read.php?tid=1",
      "X-User-Agent": "Nga_Official",
      "X-Custom-Token": "top-secret-token",
      "X-Api-Key": "api-key-999",
      "Accept": "*/*",
      "Accept-Language": "zh-CN",
      "User-Agent": "FNGA/1.0",
      "Range": "bytes=0-1023",
      "If-Range": "\"v1\"",
      "If-Match": "\"m1\"",
      "If-None-Match": "\"nm1\"",
      "Cache-Control": "no-cache",
      "Pragma": "no-cache",
    ])
    #expect(filtered["Cookie"] == nil)
    #expect(filtered["Authorization"] == nil)
    #expect(filtered["Referer"] == nil)
    #expect(filtered["X-User-Agent"] == nil)
    #expect(filtered["X-Custom-Token"] == nil)
    #expect(filtered["X-Api-Key"] == nil)
    #expect(filtered["Accept"] == "*/*")
    #expect(filtered["Accept-Language"] == "zh-CN")
    #expect(filtered["User-Agent"] == "FNGA/1.0")
    #expect(filtered["Range"] == "bytes=0-1023")
    #expect(filtered["If-Range"] == "\"v1\"")
    #expect(filtered["If-Match"] == "\"m1\"")
    #expect(filtered["If-None-Match"] == "\"nm1\"")
    #expect(filtered["Cache-Control"] == "no-cache")
    #expect(filtered["Pragma"] == "no-cache")

    // 2. 端到端链路：trusted (bbs.nga.cn) -> trusted (attachments.nga.cn) -> untrusted (evil.example.com) -> trusted (img.nga.cn)
    // 验证：受信域之间重定向正常保留凭据；首次跳出受信源即剥离 Cookie / Authorization / X-Custom-Token / X-Api-Key 等非白名单头；
    // 随后即使重定向回受信域 img.nga.cn，粘滞标记 credentialsStripped 确保敏感头与自定义头永不恢复。
    let dir = try makeTempDir("fnga_ios_redirect_sticky")
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(directory: dir, maxDiskBytes: 8192)
    let coordinator = StreamingCacheCoordinator(
      cache: store,
      zeroDemandGraceInterval: 0,
      protocolClasses: [MockHTTPProtocol.self]
    )
    defer { coordinator.invalidate() }

    let payload = Data(repeating: 0x7A, count: 64)
    MockHTTPProtocol.reset { req in
      switch req.url?.host?.lowercased() {
      case "bbs.nga.cn":
        return MockHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://attachments.nga.cn/trusted_hop.mp4"
        )
      case "attachments.nga.cn":
        return MockHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://evil.example.com/hop1.mp4"
        )
      case "evil.example.com":
        return MockHTTPProtocol.ResponsePlan(
          statusCode: 302,
          redirectLocation: "https://img.nga.cn/final.mp4"
        )
      case "img.nga.cn":
        return MockHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: [
            "Content-Range": "bytes 0-63/64",
            "Accept-Ranges": "bytes",
          ],
          body: payload
        )
      default:
        return MockHTTPProtocol.ResponsePlan(statusCode: 404)
      }
    }

    let key = "sticky_redirect_key"
    let lease = store.acquireLease(for: key, policy: .video)
    _ = store.preparePartialSession(
      for: key,
      lease: lease,
      preferredExtension: "mp4",
      preferredMimeType: "video/mp4"
    )
    let cid = UUID()
    let done = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      var resumed = false
      coordinator.registerConsumer(
        consumerId: cid,
        cacheKey: key,
        policy: .video,
        originalURL: URL(string: "https://bbs.nga.cn/start.mp4")!,
        headers: [
          "Cookie": "ngaPassportUid=42",
          "Authorization": "Bearer secret-jwt",
          "Referer": "https://bbs.nga.cn/read.php?tid=100",
          "X-Custom-Token": "custom-secret-1",
          "X-Api-Key": "api-secret-2",
          "User-Agent": "FNGA-Test/1.0",
          "Accept-Language": "zh-CN",
          "Cache-Control": "no-store",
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
            if !resumed, store.readAvailableData(for: key, policy: .video, from: 0, maxLength: 64) == payload {
              resumed = true
              continuation.resume(returning: true)
            }
          },
          onGenerationChanged: { _ in },
          onFullStreamEOF: {},
          onFatalError: { _ in
            if !resumed {
              resumed = true
              continuation.resume(returning: false)
            }
          }
        )
      )
      coordinator.updateConsumerDemand(
        consumerId: cid,
        cacheKey: key,
        generation: lease.generation,
        demands: [ConsumerDemandRange(start: 0, end: 64, priority: .high, isValidation: false)],
        needsCrossSessionValidation: false
      )
    }
    #expect(done)

    let requests = MockHTTPProtocol.snapshotRequests()
    let initialReq = try #require(requests.first { $0.url?.host == "bbs.nga.cn" })
    let trustedHopReq = try #require(requests.first { $0.url?.host == "attachments.nga.cn" })
    let untrustedReq = try #require(requests.first { $0.url?.host == "evil.example.com" })
    let backToTrustedReq = try #require(requests.first { $0.url?.host == "img.nga.cn" })

    // 初始请求及同受信域重定向保留所有认证与自定义头
    for req in [initialReq, trustedHopReq] {
      #expect(req.value(forHTTPHeaderField: "Cookie") == "ngaPassportUid=42")
      #expect(req.value(forHTTPHeaderField: "X-Custom-Token") == "custom-secret-1")
      #expect(req.value(forHTTPHeaderField: "X-Api-Key") == "api-secret-2")
    }

    // 非受信跳：所有非白名单头均被剥离，安全白名单头保留
    for stripped in ["Cookie", "Authorization", "Referer", "X-Custom-Token", "X-Api-Key"] {
      #expect(untrustedReq.value(forHTTPHeaderField: stripped) == nil)
      #expect(backToTrustedReq.value(forHTTPHeaderField: stripped) == nil)
    }
    #expect(untrustedReq.value(forHTTPHeaderField: "User-Agent") == "FNGA-Test/1.0")
    #expect(untrustedReq.value(forHTTPHeaderField: "Accept-Language") == "zh-CN")
    #expect(untrustedReq.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    #expect(untrustedReq.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
    #expect(untrustedReq.value(forHTTPHeaderField: "Range") == "bytes=0-63")

    // 跳回受信域：粘滞剥离持续生效，安全头仍正常透传
    #expect(backToTrustedReq.value(forHTTPHeaderField: "User-Agent") == "FNGA-Test/1.0")
    #expect(backToTrustedReq.value(forHTTPHeaderField: "Accept-Language") == "zh-CN")
    #expect(backToTrustedReq.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
    #expect(backToTrustedReq.value(forHTTPHeaderField: "Range") == "bytes=0-63")

    coordinator.unregisterConsumer(consumerId: cid, cacheKey: key)
    lease.releaseOnce()
  }

  @Test func postLeaseReleaseEvictsOverCapAndAccountsForInFlightReservations() throws {
    let dir = try makeTempDir("fnga_ios_lease_evict")
    defer { try? FileManager.default.removeItem(at: dir) }

    // 每个 key 写入 400B 数据 + ~180B .meta ≈ 580B；maxDiskBytes=800 仅容得下 1 个 key
    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 800,
      maxSingleFileBytes: 512,
      maxVideoSingleFileBytes: 512,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 1024
    )

    let payloadA = Data(repeating: 0x1A, count: 400)
    let payloadB = Data(repeating: 0x2B, count: 400)

    let leaseA = store.acquireLease(for: "concurrent_a", policy: .video)
    _ = store.preparePartialSession(for: "concurrent_a", lease: leaseA, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "concurrent_a",
      lease: leaseA,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"a\""
    )
    _ = store.writePartialData(payloadA, at: 0, for: "concurrent_a", lease: leaseA)
    #expect(store.promoteToCompleteIfReady(for: "concurrent_a", lease: leaseA, eofReached: false) != nil)

    let leaseB = store.acquireLease(for: "concurrent_b", policy: .video)
    _ = store.preparePartialSession(for: "concurrent_b", lease: leaseB, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "concurrent_b",
      lease: leaseB,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"b\""
    )
    _ = store.writePartialData(payloadB, at: 0, for: "concurrent_b", lease: leaseB)
    #expect(store.promoteToCompleteIfReady(for: "concurrent_b", lease: leaseB, eofReached: false) != nil)

    // 并发播放期间两份租约均活跃受保护，磁盘总量暂时超出上限 800B
    #expect(store.cacheSizeBytes() > 800)

    // 释放 leaseA 后，异步淘汰任务在串行队列上立即回收超出上限的 unprotected key（concurrent_a）
    leaseA.releaseOnce()
    #expect(store.cacheSizeBytes() <= 800)
    #expect(store.lookupComplete(for: "concurrent_a", policy: .video) == nil)
    #expect(store.lookupComplete(for: "concurrent_b", policy: .video) != nil)

    // 释放 leaseB 后开启新流 concurrent_c，仅声明在途写盘长度 400B（尚未落盘）即触发预留预算淘汰 concurrent_b
    leaseB.releaseOnce()
    let leaseC = store.acquireLease(for: "concurrent_c", policy: .video)
    _ = store.preparePartialSession(for: "concurrent_c", lease: leaseC, preferredExtension: "mp4", preferredMimeType: "video/mp4")
    _ = store.updateSessionMetadata(
      for: "concurrent_c",
      lease: leaseC,
      contentLength: 400,
      mimeType: "video/mp4",
      fileExtension: "mp4",
      acceptRanges: true,
      etag: "\"c\""
    )
    #expect(store.lookupComplete(for: "concurrent_b", policy: .video) == nil)
    leaseC.releaseOnce()
  }

  @Test func emptyResponsesAndTruncated206FailBoundedWithoutInfiniteRetry() async throws {
    let cases: [(name: String, plan: MockHTTPProtocol.ResponsePlan, expected: PlayerStructuredError)] = [
      (
        name: "http_204",
        plan: MockHTTPProtocol.ResponsePlan(statusCode: 204),
        expected: PlayerStructuredError(code: "invalid_content", httpStatus: 204)
      ),
      (
        name: "empty_200",
        plan: MockHTTPProtocol.ResponsePlan(
          statusCode: 200,
          headers: ["Content-Length": "0"],
          body: Data()
        ),
        expected: PlayerStructuredError(code: "invalid_content", httpStatus: 200)
      ),
      (
        name: "truncated_206",
        plan: MockHTTPProtocol.ResponsePlan(
          statusCode: 206,
          headers: ["Content-Range": "bytes 0-127/256"],
          body: Data(repeating: 0x5A, count: 16)
        ),
        expected: PlayerStructuredError(code: "network", httpStatus: 206)
      ),
    ]

    for testCase in cases {
      let dir = try makeTempDir("fnga_ios_empty_\(testCase.name)")
      defer { try? FileManager.default.removeItem(at: dir) }

      let store = PlayerCacheStore(directory: dir, maxDiskBytes: 4096)
      let coordinator = StreamingCacheCoordinator(
        cache: store,
        zeroDemandGraceInterval: 0,
        protocolClasses: [MockHTTPProtocol.self]
      )
      defer { coordinator.invalidate() }

      MockHTTPProtocol.reset { _ in testCase.plan }

      let key = "bounded_\(testCase.name)"
      let lease = store.acquireLease(for: key, policy: .video)
      _ = store.preparePartialSession(
        for: key,
        lease: lease,
        preferredExtension: "mp4",
        preferredMimeType: "video/mp4"
      )
      let error = await withCheckedContinuation { continuation in
        let cid = UUID()
        coordinator.registerConsumer(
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
              coordinator.unregisterConsumer(consumerId: cid, cacheKey: key)
              continuation.resume(returning: err)
            }
          )
        )
        coordinator.updateConsumerDemand(
          consumerId: cid,
          cacheKey: key,
          generation: lease.generation,
          demands: [ConsumerDemandRange(start: 0, end: 128, priority: .high, isValidation: false)],
          needsCrossSessionValidation: false
        )
      }
      #expect(error == testCase.expected)
      #expect(MockHTTPProtocol.snapshotRequests().count == 1)
      lease.releaseOnce()
    }
  }
}
