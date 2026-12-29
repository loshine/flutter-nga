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

/// 结构化播放错误信息，确保 403/404/网页防盗链等真实状态不会被 AVPlayer 吞掉；文案统一由 Dart 侧映射。
struct PlayerStructuredError: Error {
  let code: String
  let httpStatus: Int?
}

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

/// 边下边播流式资源加载器：
/// - `AVAssetResourceLoaderDelegate` 与 `URLSessionDataDelegate` 串行共享同一条 `DispatchQueue`，零锁零竞态；
/// - 优先从 `PlayerCacheStore`（L1 活跃分片 + L2 `.part` 区间）回喂 `AVPlayer`；
/// - 缺失字节精准按 `Range` 请求上游，跨域重定向自动剥离敏感头，完整后原子转正磁盘缓存并预热 L1。
final class StreamingPlayerResourceLoader: NSObject,
  AVAssetResourceLoaderDelegate,
  URLSessionDataDelegate,
  URLSessionTaskDelegate
{
  static let customHttpsScheme = "fnga-player-https"
  static let customHttpScheme = "fnga-player-http"
  private static let maxRedirects = 5
  private static let maxConcurrentTasks = 2
  private static let taskReuseWindowBytes: Int64 = 256 * 1024
  private static let responseChunkBytes = 64 * 1024

  private static let sensitiveHeaders: Set<String> = [
    "cookie",
    "authorization",
    "referer",
    "x-user-agent",
  ]

  private final class UpstreamTask {
    let task: URLSessionDataTask
    let requestedStart: Int64
    let sentIfRange: Bool
    var writeOffset: Int64
    var statusCode: Int = 0
    var headerParsed: Bool = false
    var redirectCount: Int = 0

    init(task: URLSessionDataTask, requestedStart: Int64, sentIfRange: Bool) {
      self.task = task
      self.requestedStart = requestedStart
      self.sentIfRange = sentIfRange
      self.writeOffset = requestedStart
    }
  }

  let loaderQueue = DispatchQueue(label: "io.github.loshine.flutternga.player.loader")
  private var urlSession: URLSession!

  private let originalURL: URL
  private let initialHost: String
  private let cacheKey: String
  private let headers: [String: String]
  private let allowedCredentialDomains: [String]
  private let allowedCredentialExactHosts: [String]
  private let preferredExtension: String?
  private let preferredMimeType: String?
  private let cache: PlayerCacheStore

  private let onBufferedUpdated: (Double?, Bool) -> Void
  private let onFatalError: (PlayerStructuredError) -> Void

  private var meta: PlayerCacheMeta
  /// 跨会话复用历史 `.part` 分片时，须等首个带 `If-Range` 的响应确认资源版本一致后才回喂旧字节。
  private var needsCrossSessionValidation = false
  private var pendingRequests: [AVAssetResourceLoadingRequest] = []
  private var activeTasks: [Int: UpstreamTask] = [:]
  private var isCancelled = false
  private var streamEOF = false
  private var lastReportedRatio: Double = -1

  init(
    originalURL: URL,
    cacheKey: String,
    headers: [String: String],
    allowedCredentialDomains: [String] = [],
    allowedCredentialExactHosts: [String] = [],
    preferredExtension: String?,
    preferredMimeType: String?,
    cache: PlayerCacheStore,
    onBufferedUpdated: @escaping (Double?, Bool) -> Void,
    onFatalError: @escaping (PlayerStructuredError) -> Void
  ) {
    self.originalURL = originalURL
    self.initialHost = originalURL.host?.lowercased() ?? ""
    self.cacheKey = cacheKey
    self.headers = headers
    self.allowedCredentialDomains = allowedCredentialDomains
    self.allowedCredentialExactHosts = allowedCredentialExactHosts
    self.preferredExtension = preferredExtension
    self.preferredMimeType = preferredMimeType
    self.cache = cache
    self.onBufferedUpdated = onBufferedUpdated
    self.onFatalError = onFatalError

    self.meta = cache.preparePartialSession(
      for: cacheKey,
      preferredExtension: preferredExtension,
      preferredMimeType: preferredMimeType
    )
    self.needsCrossSessionValidation =
      !self.meta.complete && !self.meta.ranges.isEmpty && self.meta.hasStrongETag

    let opQueue = OperationQueue()
    opQueue.underlyingQueue = loaderQueue
    opQueue.maxConcurrentOperationCount = 1

    super.init()

    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.urlCache = nil
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 300
    self.urlSession = URLSession(
      configuration: config,
      delegate: self,
      delegateQueue: opQueue
    )
  }

  static func customSchemeURL(for url: URL) -> URL? {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let scheme = components.scheme?.lowercased()
    else {
      return nil
    }
    if scheme == "https" {
      components.scheme = customHttpsScheme
    } else if scheme == "http" {
      components.scheme = customHttpScheme
    } else {
      return nil
    }
    return components.url
  }

  func cancel() {
    loaderQueue.async { [weak self] in
      guard let self, !self.isCancelled else { return }
      self.isCancelled = true
      for request in self.pendingRequests where !request.isFinished && !request.isCancelled {
        request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
      }
      self.pendingRequests.removeAll()
      self.activeTasks.removeAll()
      self.urlSession.invalidateAndCancel()
    }
  }

  // MARK: - AVAssetResourceLoaderDelegate

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard !isCancelled else { return false }
    pendingRequests.append(loadingRequest)
    processPendingRequests()
    return true
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    didCancel loadingRequest: AVAssetResourceLoadingRequest
  ) {
    pendingRequests.removeAll { $0 === loadingRequest }
    pruneUnneededTasks()
  }

  // MARK: - 请求调度与回喂

  private func processPendingRequests() {
    guard !isCancelled else { return }

    if needsCrossSessionValidation {
      if activeTasks.isEmpty && !pendingRequests.isEmpty {
        let validationOffset: Int64
        if meta.contentLength > 0,
          let first = meta.ranges.first,
          first.start == 0,
          first.end < meta.contentLength
        {
          validationOffset = first.end
        } else {
          validationOffset = 0
        }
        ensureUpstreamTask(covering: validationOffset, forValidation: true)
      }
      return
    }

    var remaining: [AVAssetResourceLoadingRequest] = []
    var neededOffsets: [Int64] = []

    for request in pendingRequests {
      if request.isCancelled || request.isFinished { continue }

      if let info = request.contentInformationRequest, hasKnownHeaderMetadata {
        info.contentType = meta.uti
        info.isByteRangeAccessSupported = meta.acceptRanges
        if meta.contentLength > 0 {
          info.contentLength = meta.contentLength
        }
      }

      guard let dataRequest = request.dataRequest else {
        if hasKnownHeaderMetadata {
          request.finishLoading()
        } else {
          remaining.append(request)
          neededOffsets.append(0)
        }
        continue
      }

      if fulfillDataRequest(dataRequest: dataRequest) {
        request.finishLoading()
      } else {
        remaining.append(request)
        neededOffsets.append(dataRequest.currentOffset)
      }
    }

    pendingRequests = remaining

    for offset in neededOffsets {
      ensureUpstreamTask(covering: offset)
    }
  }

  private var hasKnownHeaderMetadata: Bool {
    !needsCrossSessionValidation
      && (meta.contentLength > 0 || meta.acceptRanges || meta.complete || streamEOF || !meta.ranges.isEmpty)
  }

  private func fulfillDataRequest(dataRequest: AVAssetResourceLoadingDataRequest) -> Bool {
    let total = meta.contentLength
    let requestedEnd: Int64
    if dataRequest.requestsAllDataToEndOfResource {
      requestedEnd = total > 0 ? total : Int64.max
    } else {
      let nominalEnd = dataRequest.requestedOffset + Int64(dataRequest.requestedLength)
      requestedEnd = total > 0 ? min(total, nominalEnd) : nominalEnd
    }

    while true {
      let currentOffset = dataRequest.currentOffset
      if total > 0 && currentOffset >= total {
        return true
      }
      if !dataRequest.requestsAllDataToEndOfResource && currentOffset >= requestedEnd {
        return true
      }

      let bytesLeft = requestedEnd == Int64.max
        ? Int64(Self.responseChunkBytes)
        : (requestedEnd - currentOffset)
      let maxRead = Int(min(Int64(Self.responseChunkBytes), max(0, bytesLeft)))
      guard maxRead > 0 else { return true }

      guard
        let chunk = cache.readAvailableData(for: cacheKey, from: currentOffset, maxLength: maxRead),
        !chunk.isEmpty
      else {
        if streamEOF && activeTasks.isEmpty {
          return true
        }
        return false
      }
      dataRequest.respond(with: chunk)
    }
  }

  private func ensureUpstreamTask(covering offset: Int64, forValidation: Bool = false) {
    guard !isCancelled else { return }
    if !forValidation && meta.contentLength > 0 && offset >= meta.contentLength { return }

    for upstream in activeTasks.values {
      if upstream.writeOffset <= offset
        && (offset - upstream.writeOffset) <= Self.taskReuseWindowBytes
      {
        return
      }
      if !upstream.headerParsed
        && upstream.requestedStart <= offset
        && (offset - upstream.requestedStart) <= Self.taskReuseWindowBytes
      {
        return
      }
    }

    if activeTasks.count >= Self.maxConcurrentTasks {
      pruneUnneededTasks()
      if activeTasks.count >= Self.maxConcurrentTasks {
        if let oldest = activeTasks.values.first {
          oldest.task.cancel()
          activeTasks.removeValue(forKey: oldest.task.taskIdentifier)
        }
      }
    }

    var request = URLRequest(url: originalURL)
    request.httpMethod = "GET"
    request.cachePolicy = .reloadIgnoringLocalCacheData
    for (key, value) in headers {
      request.setValue(value, forHTTPHeaderField: key)
    }
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let shouldSendRange = forValidation || offset > 0 || meta.acceptRanges || !meta.hasStrongETag
    if shouldSendRange {
      request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
    }
    var sentIfRange = false
    if shouldSendRange, let etag = meta.etag, meta.hasStrongETag {
      request.setValue(etag, forHTTPHeaderField: "If-Range")
      sentIfRange = true
    }

    let task = urlSession.dataTask(with: request)
    activeTasks[task.taskIdentifier] = UpstreamTask(
      task: task,
      requestedStart: offset,
      sentIfRange: sentIfRange
    )
    fngaPlayerLog("HTTP upstream request key=\(fngaPlayerShortKey(cacheKey)) offset=\(offset) validate=\(forValidation) url=\(fngaPlayerSanitizeURL(originalURL))")
    task.resume()
  }

  private func pruneUnneededTasks() {
    guard activeTasks.count > 1 else { return }
    let offsets = pendingRequests.compactMap { $0.dataRequest?.currentOffset }
    for (id, upstream) in activeTasks {
      let stillNeeded = offsets.contains { offset in
        offset >= upstream.requestedStart
          && offset <= upstream.writeOffset + Self.taskReuseWindowBytes
      }
      if !stillNeeded && activeTasks.count > 1 {
        upstream.task.cancel()
        activeTasks.removeValue(forKey: id)
      }
    }
  }

  // MARK: - URLSessionDataDelegate & URLSessionTaskDelegate

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard !isCancelled, let upstream = activeTasks[task.taskIdentifier] else {
      completionHandler(nil)
      return
    }
    upstream.redirectCount += 1
    guard upstream.redirectCount <= Self.maxRedirects,
      let targetURL = request.url,
      let scheme = targetURL.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    else {
      completionHandler(nil)
      return
    }

    let targetHost = targetURL.host?.lowercased() ?? ""
    var sanitized = request
    sanitized.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if !Self.shouldKeepSensitiveHeaders(
      initialHost: initialHost,
      targetHost: targetHost,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts
    ) {
      for (key, _) in sanitized.allHTTPHeaderFields ?? [:] {
        if Self.sensitiveHeaders.contains(key.lowercased()) {
          sanitized.setValue(nil, forHTTPHeaderField: key)
        }
      }
    }
    completionHandler(sanitized)
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    guard !isCancelled, let upstream = activeTasks[dataTask.taskIdentifier] else {
      completionHandler(.cancel)
      return
    }
    guard let httpResponse = response as? HTTPURLResponse else {
      completionHandler(.allow)
      return
    }

    let status = httpResponse.statusCode
    upstream.statusCode = status
    fngaPlayerLog("HTTP upstream response key=\(fngaPlayerShortKey(cacheKey)) status=\(status) expectedLen=\(httpResponse.expectedContentLength)")
    if status == 416 {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      if needsCrossSessionValidation {
        needsCrossSessionValidation = false
        meta = cache.updateSessionMetadata(
          for: cacheKey,
          contentLength: nil,
          mimeType: nil,
          fileExtension: nil,
          acceptRanges: nil,
          etag: nil,
          forceReset: true
        )
        processPendingRequests()
        return
      }
      if meta.contentLength <= 0 {
        streamEOF = true
        if cache.promoteToCompleteIfReady(for: cacheKey, eofReached: true) != nil,
          let latest = cache.currentMeta(for: cacheKey)
        {
          meta = latest
        }
      }
      processPendingRequests()
      return
    }

    if status < 200 || status >= 300 {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      let mapped = Self.mapHTTPStatusError(status)
      failAllRequests(with: mapped)
      return
    }

    let contentType = (httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "")
      .split(separator: ";")
      .first?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? ""

    if contentType == "text/html" || contentType == "application/xhtml+xml" {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      failAllRequests(
        with: PlayerStructuredError(code: "invalid_content", httpStatus: status)
      )
      return
    }

    let contentRangeHeader = httpResponse.value(forHTTPHeaderField: "Content-Range")
    let parsedRange = Self.parseContentRange(contentRangeHeader)
    let acceptRangesHeader = (httpResponse.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
    let acceptRanges = (status == 206) || acceptRangesHeader.contains("bytes")

    let totalLength: Int64?
    if status == 206, let parsed = parsedRange {
      upstream.writeOffset = parsed.start
      totalLength = parsed.total
    } else {
      upstream.writeOffset = 0
      let expected = httpResponse.expectedContentLength
      totalLength = expected > 0 ? expected : nil
    }

    let etag = httpResponse.value(forHTTPHeaderField: "ETag")
    let effectiveExt = preferredExtension ?? httpResponse.suggestedFilename.flatMap {
      let ext = URL(fileURLWithPath: $0).pathExtension
      return ext.isEmpty ? nil : ext
    }

    let forceReset = upstream.sentIfRange && status == 200
    meta = cache.updateSessionMetadata(
      for: cacheKey,
      contentLength: totalLength,
      mimeType: contentType.isEmpty ? preferredMimeType : contentType,
      fileExtension: effectiveExt,
      acceptRanges: acceptRanges,
      etag: etag,
      forceReset: forceReset
    )
    needsCrossSessionValidation = false
    upstream.headerParsed = true

    completionHandler(.allow)
    notifyBufferedProgress(force: true)
    processPendingRequests()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard !isCancelled, let upstream = activeTasks[dataTask.taskIdentifier], !data.isEmpty else {
      return
    }
    if let updatedMeta = cache.writePartialData(data, at: upstream.writeOffset, for: cacheKey) {
      meta = updatedMeta
    }
    upstream.writeOffset += Int64(data.count)
    notifyBufferedProgress(force: false)
    processPendingRequests()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard !isCancelled else { return }
    let removed = activeTasks.removeValue(forKey: task.taskIdentifier)

    if let error = error as NSError? {
      if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
        return
      }
      if activeTasks.isEmpty {
        failAllRequests(
          with: PlayerStructuredError(code: "network", httpStatus: nil)
        )
      }
      return
    }

    let fullEOF = removed.map {
      Self.isFullStreamEOF(
        statusCode: $0.statusCode,
        requestedStart: $0.requestedStart,
        writeOffset: $0.writeOffset,
        knownContentLength: meta.contentLength
      )
    } ?? false
    if fullEOF {
      streamEOF = true
    }
    if cache.promoteToCompleteIfReady(for: cacheKey, eofReached: fullEOF) != nil {
      if let latest = cache.currentMeta(for: cacheKey) {
        meta = latest
      }
    }
    notifyBufferedProgress(force: true)
    processPendingRequests()
  }

  private func notifyBufferedProgress(force: Bool) {
    let ratio = PlayerCacheStore.cachedRatio(for: meta)
    let current = ratio ?? -1
    if force || abs(current - lastReportedRatio) >= 0.02 || current >= 1.0 {
      lastReportedRatio = current
      onBufferedUpdated(ratio, meta.acceptRanges || meta.complete)
    }
  }

  private func failAllRequests(with structured: PlayerStructuredError) {
    let nsError = NSError(
      domain: "io.github.loshine.flutternga.player",
      code: structured.httpStatus ?? -1,
      userInfo: [NSLocalizedDescriptionKey: structured.code]
    )
    for request in pendingRequests where !request.isFinished && !request.isCancelled {
      request.finishLoading(with: nsError)
    }
    pendingRequests.removeAll()
    for upstream in activeTasks.values {
      upstream.task.cancel()
    }
    activeTasks.removeAll()
    onFatalError(structured)
  }

  // MARK: - 静态解析与安全工具

  /// 仅当未知总长流收到 200 全量响应从 0 自然结束时才置全局 `streamEOF`；
  /// 已知总长时由 `meta.contentLength` 精确控制区间结束，绝不因局部 206 或尾探针结束误判全局 EOF。
  static func isFullStreamEOF(
    statusCode: Int,
    requestedStart: Int64,
    writeOffset: Int64,
    knownContentLength: Int64
  ) -> Bool {
    guard knownContentLength <= 0 else { return false }
    return statusCode == 200 && requestedStart == 0 && writeOffset > 0
  }

  static func shouldKeepSensitiveHeaders(
    initialHost: String,
    targetHost: String,
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String] = []
  ) -> Bool {
    guard !initialHost.isEmpty, !targetHost.isEmpty else { return false }
    if initialHost == targetHost { return true }
    guard !allowedCredentialDomains.isEmpty || !allowedCredentialExactHosts.isEmpty else {
      return false
    }
    return matchesAllowedHost(
      initialHost,
      domainSuffixes: allowedCredentialDomains,
      exactHosts: allowedCredentialExactHosts
    )
      && matchesAllowedHost(
        targetHost,
        domainSuffixes: allowedCredentialDomains,
        exactHosts: allowedCredentialExactHosts
      )
  }

  private static func matchesAllowedHost(
    _ host: String,
    domainSuffixes: [String],
    exactHosts: [String]
  ) -> Bool {
    exactHosts.contains(host)
      || domainSuffixes.contains { domain in
        host == domain || host.hasSuffix(".\(domain)")
      }
  }

  static func parseContentRange(_ header: String?) -> (start: Int64, end: Int64, total: Int64?)? {
    guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines),
      raw.lowercased().hasPrefix("bytes ")
    else {
      return nil
    }
    let body = raw.dropFirst(6).trimmingCharacters(in: .whitespaces)
    let slashParts = body.split(separator: "/", maxSplits: 1)
    guard slashParts.count == 2 else { return nil }
    let rangeParts = slashParts[0].split(separator: "-", maxSplits: 1)
    guard rangeParts.count == 2,
      let start = Int64(rangeParts[0]),
      let end = Int64(rangeParts[1]),
      end >= start
    else {
      return nil
    }
    let total = slashParts[1] == "*" ? nil : Int64(slashParts[1])
    return (start, end, total)
  }

  private static func mapHTTPStatusError(_ status: Int) -> PlayerStructuredError {
    switch status {
    case 401, 403:
      return PlayerStructuredError(code: "forbidden", httpStatus: status)
    case 404, 410:
      return PlayerStructuredError(code: "not_found", httpStatus: status)
    default:
      return PlayerStructuredError(code: "network", httpStatus: status)
    }
  }
}

/// iOS / macOS 共用的原生媒体播放器（AVPlayer + 三级缓存 + Flutter 通道，当前驱动音频并预留视频扩展）。
final class PlayerPlugin: NSObject, FlutterStreamHandler {
  static let methodChannelName = "io.github.loshine.flutternga/player"
  static let eventChannelName = "io.github.loshine.flutternga/player/events"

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
      configureIOSAudioSession()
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
      self.cache.pin(key: cacheKey)
      let hit = self.cache.lookupComplete(for: cacheKey)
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
          return
        }
        guard self.activeSessionId == sessionId else {
          preparedLoader?.cancel()
          if self.activeCacheKey != cacheKey {
            self.ioQueue.async { [cache = self.cache] in
              cache.unpin(key: cacheKey)
            }
          }
          return
        }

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
      headers: headers,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts,
      preferredExtension: fileExtension,
      preferredMimeType: mimeType,
      cache: cache,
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
    let previousKey = activeCacheKey
    activeSessionId = 0
    activeCacheKey = nil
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

    if let previousKey {
      ioQueue.async { [cache] in
        cache.unpin(key: previousKey)
      }
    }
    if clearSystemControls {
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
