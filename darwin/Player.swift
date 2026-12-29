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

/// 结构化播放错误信息，确保 403/404/网页防盗链等真实状态不会被 AVPlayer 吞掉。
struct PlayerStructuredError: Error {
  let code: String
  let httpStatus: Int?
  let message: String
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
        let slice = data.subdata(in: Int(requestedOffset)..<Int(endOffset))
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
  private static let ngaDomainSuffixes = [
    "nga.cn",
    "nga.178.com",
    "ngabbs.com",
    "ngabbs.cn",
    "ngacn.cc",
  ]

  private final class UpstreamTask {
    let task: URLSessionDataTask
    let requestedStart: Int64
    var writeOffset: Int64
    var headerParsed: Bool = false
    var redirectCount: Int = 0

    init(task: URLSessionDataTask, requestedStart: Int64) {
      self.task = task
      self.requestedStart = requestedStart
      self.writeOffset = requestedStart
    }
  }

  let loaderQueue = DispatchQueue(label: "io.github.loshine.flutternga.player.loader")
  private let sessionDelegateQueue: OperationQueue
  private var urlSession: URLSession!

  private let originalURL: URL
  private let initialHost: String
  private let cacheKey: String
  private let headers: [String: String]
  private let preferredExtension: String?
  private let preferredMimeType: String?
  private let cache: PlayerCacheStore

  private let onBufferedUpdated: (Double?, Bool) -> Void
  private let onFatalError: (PlayerStructuredError) -> Void

  private var meta: PlayerCacheMeta
  private var pendingRequests: [AVAssetResourceLoadingRequest] = []
  private var activeTasks: [Int: UpstreamTask] = [:]
  private var isCancelled = false
  private var streamEOF = false
  private var lastReportedRatio: Double = -1

  init(
    originalURL: URL,
    cacheKey: String,
    headers: [String: String],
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

    let opQueue = OperationQueue()
    opQueue.underlyingQueue = loaderQueue
    opQueue.maxConcurrentOperationCount = 1
    self.sessionDelegateQueue = opQueue

    super.init()

    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.urlCache = nil
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 300
    self.urlSession = URLSession(
      configuration: config,
      delegate: self,
      delegateQueue: sessionDelegateQueue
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

      if fulfillDataRequest(request, dataRequest: dataRequest) {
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
    meta.contentLength > 0 || meta.acceptRanges || meta.complete || streamEOF || !meta.ranges.isEmpty
  }

  private func fulfillDataRequest(
    _ request: AVAssetResourceLoadingRequest,
    dataRequest: AVAssetResourceLoadingDataRequest
  ) -> Bool {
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

      guard let chunk = cache.readAvailableData(for: cacheKey, from: currentOffset, maxLength: maxRead),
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

  private func ensureUpstreamTask(covering offset: Int64) {
    guard !isCancelled else { return }
    if meta.contentLength > 0 && offset >= meta.contentLength { return }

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
    if offset > 0 || meta.acceptRanges {
      request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
    } else if !meta.hasStrongETag {
      request.setValue("bytes=0-", forHTTPHeaderField: "Range")
    }

    let task = urlSession.dataTask(with: request)
    activeTasks[task.taskIdentifier] = UpstreamTask(task: task, requestedStart: offset)
    fngaPlayerLog("HTTP upstream request key=\(fngaPlayerShortKey(cacheKey)) offset=\(offset) url=\(fngaPlayerSanitizeURL(originalURL))")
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
    if !Self.shouldKeepSensitiveHeaders(initialHost: initialHost, targetHost: targetHost) {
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
    fngaPlayerLog("HTTP upstream response key=\(fngaPlayerShortKey(cacheKey)) status=\(status) expectedLen=\(httpResponse.expectedContentLength)")
    if status == 416 {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      streamEOF = true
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
        with: PlayerStructuredError(
          code: "invalid_content",
          httpStatus: status,
          message: "媒体内容无效，可尝试外部打开"
        )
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
    let lastModified = httpResponse.value(forHTTPHeaderField: "Last-Modified")
    let effectiveExt = preferredExtension ?? httpResponse.suggestedFilename.flatMap {
      let ext = URL(fileURLWithPath: $0).pathExtension
      return ext.isEmpty ? nil : ext
    }

    let updated = cache.updateSessionMetadata(
      for: cacheKey,
      contentLength: totalLength,
      mimeType: contentType.isEmpty ? preferredMimeType : contentType,
      fileExtension: effectiveExt,
      acceptRanges: acceptRanges,
      etag: etag,
      lastModified: lastModified
    )
    meta = updated.meta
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
          with: PlayerStructuredError(
            code: "network",
            httpStatus: nil,
            message: "网络异常，加载失败"
          )
        )
      }
      return
    }

    let eof = (removed?.requestedStart == 0)
      || (meta.contentLength > 0 && (removed?.writeOffset ?? 0) >= meta.contentLength)
    if eof {
      streamEOF = true
    }
    if cache.promoteToCompleteIfReady(for: cacheKey, eofReached: eof) != nil {
      if let latest = cache.currentMeta(for: cacheKey) {
        meta = latest
      }
    }
    notifyBufferedProgress(force: true)
    processPendingRequests()
  }

  private func notifyBufferedProgress(force: Bool) {
    let ratio = cache.cachedRatio(for: cacheKey)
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
      userInfo: [NSLocalizedDescriptionKey: structured.message]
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

  static func shouldKeepSensitiveHeaders(initialHost: String, targetHost: String) -> Bool {
    guard !initialHost.isEmpty, !targetHost.isEmpty else { return false }
    if initialHost == targetHost { return true }
    return isNgaHost(initialHost) && isNgaHost(targetHost)
  }

  private static func isNgaHost(_ host: String) -> Bool {
    ngaDomainSuffixes.contains { suffix in
      host == suffix || host.hasSuffix(".\(suffix)")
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
      return PlayerStructuredError(
        code: "forbidden",
        httpStatus: status,
        message: "播放被拦截，可尝试外部打开"
      )
    case 404, 410:
      return PlayerStructuredError(
        code: "not_found",
        httpStatus: status,
        message: "媒体文件不存在"
      )
    default:
      return PlayerStructuredError(
        code: "network",
        httpStatus: status,
        message: "网络异常（HTTP \(status)），加载失败"
      )
    }
  }
}

/// iOS / macOS 共用的原生媒体播放器（AVPlayer + 三级缓存 + Flutter 通道，当前驱动音频并预留视频扩展）。
final class PlayerPlugin: NSObject, FlutterStreamHandler {
  static let methodChannelName = "io.github.loshine.flutternga/player"
  static let eventChannelName = "io.github.loshine.flutternga/player/events"

  private let cache: PlayerCacheStore
  private let ioQueue = DispatchQueue(label: "io.github.loshine.flutternga.player.plugin.io")
  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var eventSink: FlutterEventSink?

  private var player: AVPlayer?
  private var timeObserver: Any?
  private var statusObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?
  private var loadedRangesObservation: NSKeyValueObservation?
  private var durationObservation: NSKeyValueObservation?
  private var endObserver: NSObjectProtocol?
  private var failedEndObserver: NSObjectProtocol?
  #if os(iOS)
    private var memoryWarningObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
  #endif

  private var inMemoryLoader: InMemoryPlayerResourceLoader?
  private var streamingLoader: StreamingPlayerResourceLoader?
  private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []

  private var activeSessionId: Int = 0
  private var activeCacheKey: String?
  private var activeTitle: String = "音频"
  private var activeSubtitle: String = "FNGA"
  private var isFullyCachedSession: Bool = false
  private var loaderBufferedRatio: Double?
  private var loaderSupportsRange: Bool = false
  private var structuredError: PlayerStructuredError?
  private var hasReportedReady: Bool = false
  private var isCompleted: Bool = false
  private var wantPlaying: Bool = false

  init(cache: PlayerCacheStore = .shared) {
    self.cache = cache
    super.init()
    #if os(iOS)
      memoryWarningObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.cache.trimMemory()
      }
      interruptionObserver = NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        self?.handleAudioSessionInterruption(notification)
      }
      routeChangeObserver = NotificationCenter.default.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        self?.handleAudioRouteChange(notification)
      }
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
      if let observer = memoryWarningObserver {
        NotificationCenter.default.removeObserver(observer)
        memoryWarningObserver = nil
      }
      if let observer = interruptionObserver {
        NotificationCenter.default.removeObserver(observer)
        interruptionObserver = nil
      }
      if let observer = routeChangeObserver {
        NotificationCenter.default.removeObserver(observer)
        routeChangeObserver = nil
      }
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

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "play":
      handlePlay(args: args, result: result)
    case "pause":
      let sessionId = (args?["sessionId"] as? NSNumber)?.intValue
      if sessionId == nil || sessionId == activeSessionId {
        pauseActivePlayback()
      }
      result(nil)
    case "resume":
      let sessionId = (args?["sessionId"] as? NSNumber)?.intValue
      if sessionId == nil || sessionId == activeSessionId {
        resumeActivePlayback()
      }
      result(nil)
    case "seek":
      let sessionId = (args?["sessionId"] as? NSNumber)?.intValue
      let positionMs = (args?["positionMs"] as? NSNumber)?.int64Value ?? 0
      if sessionId == nil || sessionId == activeSessionId {
        seekActivePlayback(toMs: positionMs, keepPausedIfCompleted: true)
      }
      result(nil)
    case "stop":
      let sessionId = (args?["sessionId"] as? NSNumber)?.intValue
      if sessionId == nil || sessionId == activeSessionId {
        stopInternal(emitStopped: true)
      }
      result(nil)
    case "getCacheSize":
      ioQueue.async { [weak self] in
        let size = self?.cache.cacheSizeBytes() ?? 0
        DispatchQueue.main.async { result(NSNumber(value: size)) }
      }
    case "clearCache":
      let activeKey = activeCacheKey
      ioQueue.async { [weak self] in
        self?.cache.clearCache(excluding: activeKey)
        DispatchQueue.main.async { result(nil) }
      }
    case "trimMemory":
      ioQueue.async { [weak self] in
        self?.cache.trimMemory()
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
    hasReportedReady = false
    isCompleted = false
    wantPlaying = true
    structuredError = nil
    loaderBufferedRatio = nil
    loaderSupportsRange = false
    isFullyCachedSession = false
    cache.pin(key: cacheKey)
    fngaPlayerLog("play session=\(sessionId) key=\(fngaPlayerShortKey(cacheKey)) title=\(activeTitle) url=\(fngaPlayerSanitizeURL(remoteURL))")

    emitState("loading")
    setupRemoteCommands()
    updateNowPlayingInfo(isPlaying: false)

    let asset: AVURLAsset
    if let hit = cache.lookupComplete(for: cacheKey) {
      isFullyCachedSession = true
      loaderBufferedRatio = 1.0
      loaderSupportsRange = true

      if let memoryData = hit.memoryData {
        let ext = hit.meta.fileExtension
        let memURL = URL(string: "\(InMemoryPlayerResourceLoader.scheme)://\(cacheKey).\(ext)")!
        let memAsset = AVURLAsset(url: memURL)
        let loader = InMemoryPlayerResourceLoader(data: memoryData, uti: hit.meta.uti)
        inMemoryLoader = loader
        memAsset.resourceLoader.setDelegate(loader, queue: .main)
        asset = memAsset
      } else if let localURL = hit.fileURL {
        asset = AVURLAsset(url: localURL)
      } else {
        asset = makeStreamingAsset(
          sessionId: sessionId,
          remoteURL: remoteURL,
          cacheKey: cacheKey,
          headers: headers,
          fileExtension: fileExtension,
          mimeType: mimeType
        )
      }

      emitEvent([
        "type": "progress",
        "sessionId": sessionId,
        "positionMs": 0,
        "bufferedMs": 0,
        "durationMs": 0,
        "bufferedRatio": 1.0,
        "canSeek": true,
      ])
    } else {
      asset = makeStreamingAsset(
        sessionId: sessionId,
        remoteURL: remoteURL,
        cacheKey: cacheKey,
        headers: headers,
        fileExtension: fileExtension,
        mimeType: mimeType
      )
    }

    let item = AVPlayerItem(asset: asset)
    let avPlayer = AVPlayer(playerItem: item)
    avPlayer.automaticallyWaitsToMinimizeStalling = true
    player = avPlayer

    observe(player: avPlayer, item: item, sessionId: sessionId)
    avPlayer.play()
    result(nil)
  }

  private func makeStreamingAsset(
    sessionId: Int,
    remoteURL: URL,
    cacheKey: String,
    headers: [String: String],
    fileExtension: String?,
    mimeType: String?
  ) -> AVURLAsset {
    guard let customURL = StreamingPlayerResourceLoader.customSchemeURL(for: remoteURL) else {
      return AVURLAsset(url: remoteURL)
    }
    let loader = StreamingPlayerResourceLoader(
      originalURL: remoteURL,
      cacheKey: cacheKey,
      headers: headers,
      preferredExtension: fileExtension,
      preferredMimeType: mimeType,
      cache: cache,
      onBufferedUpdated: { [weak self] ratio, supportsRange in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          self.loaderBufferedRatio = ratio
          self.loaderSupportsRange = supportsRange
          if (ratio ?? 0) >= 1.0 {
            self.isFullyCachedSession = true
          }
          self.emitProgress()
        }
      },
      onFatalError: { [weak self] error in
        DispatchQueue.main.async {
          guard let self, self.activeSessionId == sessionId else { return }
          if self.structuredError == nil {
            self.structuredError = error
            self.emitError(error, sessionId: sessionId)
          }
        }
      }
    )
    streamingLoader = loader
    let asset = AVURLAsset(url: customURL)
    asset.resourceLoader.setDelegate(loader, queue: loader.loaderQueue)
    return asset
  }

  private func observe(player: AVPlayer, item: AVPlayerItem, sessionId: Int) {
    statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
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
          if self.structuredError == nil {
            let err = self.mapAVError(observedItem.error)
            self.structuredError = err
            self.emitError(err, sessionId: sessionId)
          }
        case .unknown:
          break
        @unknown default:
          break
        }
      }
    }

    timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) {
      [weak self] observedPlayer, _ in
      DispatchQueue.main.async {
        guard let self, self.activeSessionId == sessionId, self.hasReportedReady, !self.isCompleted
        else { return }
        switch observedPlayer.timeControlStatus {
        case .playing:
          self.emitState("playing")
          self.updateNowPlayingInfo(isPlaying: true)
        case .paused:
          self.emitState("paused")
          self.updateNowPlayingInfo(isPlaying: false)
        case .waitingToPlayAtSpecifiedRate:
          self.emitProgress()
        @unknown default:
          break
        }
      }
    }

    loadedRangesObservation = item.observe(\.loadedTimeRanges, options: [.new]) {
      [weak self] _, _ in
      DispatchQueue.main.async {
        guard let self, self.activeSessionId == sessionId else { return }
        self.emitProgress()
      }
    }

    durationObservation = item.observe(\.duration, options: [.new]) { [weak self] _, _ in
      DispatchQueue.main.async {
        guard let self, self.activeSessionId == sessionId else { return }
        self.emitProgress()
        self.updateNowPlayingInfo(isPlaying: self.wantPlaying && !self.isCompleted)
      }
    }

    endObserver = NotificationCenter.default.addObserver(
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
    }

    failedEndObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemFailedToPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] notification in
      guard let self, self.activeSessionId == sessionId else { return }
      if self.structuredError == nil {
        let nsError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        let mapped = self.mapAVError(nsError)
        self.structuredError = mapped
        self.emitError(mapped, sessionId: sessionId)
      }
    }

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
    structuredError = nil
    loaderBufferedRatio = nil
    loaderSupportsRange = false
    isFullyCachedSession = false

    statusObservation?.invalidate()
    statusObservation = nil
    timeControlObservation?.invalidate()
    timeControlObservation = nil
    loadedRangesObservation?.invalidate()
    loadedRangesObservation = nil
    durationObservation?.invalidate()
    durationObservation = nil

    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
      self.endObserver = nil
    }
    if let failedEndObserver {
      NotificationCenter.default.removeObserver(failedEndObserver)
      self.failedEndObserver = nil
    }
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
      cache.unpin(key: previousKey)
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

  private func pauseActivePlayback() {
    guard activeSessionId > 0 else { return }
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
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    center.stopCommand.isEnabled = true
    center.changePlaybackPositionCommand.isEnabled = true

    let playTarget = center.playCommand.addTarget { [weak self] _ in
      guard let self, self.activeSessionId > 0 else { return .noActionableNowPlayingItem }
      self.resumeActivePlayback()
      return .success
    }
    let pauseTarget = center.pauseCommand.addTarget { [weak self] _ in
      guard let self, self.activeSessionId > 0 else { return .noActionableNowPlayingItem }
      self.pauseActivePlayback()
      return .success
    }
    let toggleTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
      guard let self, self.activeSessionId > 0 else { return .noActionableNowPlayingItem }
      if self.wantPlaying && !self.isCompleted {
        self.pauseActivePlayback()
      } else {
        self.resumeActivePlayback()
      }
      return .success
    }
    let stopTarget = center.stopCommand.addTarget { [weak self] _ in
      guard let self, self.activeSessionId > 0 else { return .noActionableNowPlayingItem }
      self.stopInternal(emitStopped: true)
      return .success
    }
    let seekTarget = center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let self,
        self.activeSessionId > 0,
        let positionEvent = event as? MPChangePlaybackPositionCommandEvent
      else {
        return .noActionableNowPlayingItem
      }
      self.seekActivePlayback(
        toMs: Int64(max(0, positionEvent.positionTime) * 1000.0),
        keepPausedIfCompleted: false
      )
      return .success
    }

    remoteCommandTargets = [
      (center.playCommand, playTarget),
      (center.pauseCommand, pauseTarget),
      (center.togglePlayPauseCommand, toggleTarget),
      (center.stopCommand, stopTarget),
      (center.changePlaybackPositionCommand, seekTarget),
    ]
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

    var loadedSec: Double = 0
    for value in item.loadedTimeRanges {
      let range = value.timeRangeValue
      let start = cmTimeSeconds(range.start)
      let end = start + cmTimeSeconds(range.duration)
      if end > loadedSec {
        loadedSec = end
      }
    }

    let bufferedMs: Int64
    if isFullyCachedSession && durationMs > 0 {
      bufferedMs = durationMs
    } else if durationMs > 0 {
      bufferedMs = min(durationMs, max(positionMs, Int64(loadedSec * 1000.0)))
    } else {
      bufferedMs = max(0, Int64(loadedSec * 1000.0))
    }

    let bufferedRatio: Double?
    if isFullyCachedSession {
      bufferedRatio = 1.0
    } else if durationMs > 0 {
      let timeRatio = min(1.0, max(0.0, Double(bufferedMs) / Double(durationMs)))
      bufferedRatio = max(timeRatio, loaderBufferedRatio ?? 0.0)
    } else {
      bufferedRatio = loaderBufferedRatio
    }

    let seekableByItem = !item.seekableTimeRanges.isEmpty
    let canSeek = durationMs > 0 && (isFullyCachedSession || loaderSupportsRange || seekableByItem)

    var payload: [String: Any] = [
      "type": "progress",
      "sessionId": activeSessionId,
      "positionMs": positionMs,
      "bufferedMs": bufferedMs,
      "durationMs": durationMs,
      "canSeek": canSeek,
    ]
    if let bufferedRatio {
      payload["bufferedRatio"] = bufferedRatio
    }
    emitEvent(payload)
  }

  private func emitCompletedProgress(sessionId: Int) {
    let durationSec = player?.currentItem.map { cmTimeSeconds($0.duration) } ?? 0
    let currentSec = player.map { cmTimeSeconds($0.currentTime()) } ?? 0
    let finalMs = Int64(max(durationSec, currentSec) * 1000.0)
    emitEvent([
      "type": "progress",
      "sessionId": sessionId,
      "positionMs": finalMs,
      "bufferedMs": finalMs,
      "durationMs": finalMs,
      "bufferedRatio": 1.0,
      "canSeek": finalMs > 0,
    ])
  }

  private func emitState(_ state: String) {
    guard activeSessionId > 0 else { return }
    emitEvent([
      "type": "state",
      "sessionId": activeSessionId,
      "state": state,
    ])
  }

  private func emitError(_ error: PlayerStructuredError, sessionId: Int) {
    var payload: [String: Any] = [
      "type": "error",
      "sessionId": sessionId,
      "code": error.code,
      "message": error.message,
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
      return PlayerStructuredError(
        code: "playback_failed",
        httpStatus: nil,
        message: "无法播放，可尝试外部打开"
      )
    }
    if nsError.domain == NSURLErrorDomain {
      return PlayerStructuredError(
        code: "network",
        httpStatus: nil,
        message: "网络异常，加载失败"
      )
    }
    if nsError.domain == AVFoundationErrorDomain {
      switch nsError.code {
      case AVError.fileFormatNotRecognized.rawValue,
        AVError.failedToParse.rawValue,
        AVError.decoderNotFound.rawValue,
        AVError.decodeFailed.rawValue:
        return PlayerStructuredError(
          code: "unsupported_format",
          httpStatus: nil,
          message: "不支持此媒体格式，可尝试外部打开"
        )
      default:
        break
      }
    }
    return PlayerStructuredError(
      code: "playback_failed",
      httpStatus: nil,
      message: "无法播放，可尝试外部打开"
    )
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
        fngaPlayerLog("iOS audio interruption began")
        pauseActivePlayback()
      case .ended:
        let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
        fngaPlayerLog("iOS audio interruption ended shouldResume=\(options.contains(.shouldResume))")
        if options.contains(.shouldResume) {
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
