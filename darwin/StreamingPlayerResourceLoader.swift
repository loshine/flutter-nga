import AVFoundation
import Foundation

/// 结构化播放错误信息，确保 403/404/网页防盗链等真实状态不会被 AVPlayer 吞掉；文案统一由 Dart 侧映射。
struct PlayerStructuredError: Error, Equatable {
  let code: String
  let httpStatus: Int?

  static func fromAVError(_ error: Error?) -> PlayerStructuredError {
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
}

/// 严格校验后的 RFC 9110 `206 Partial Content` 区间。
struct Validated206Range: Equatable {
  let start: Int64
  let end: Int64
  let endExclusive: Int64
  let total: Int64?

  init(start: Int64, end: Int64, endExclusive: Int64? = nil, total: Int64?) {
    self.start = start
    self.end = end
    if let endExclusive {
      self.endExclusive = endExclusive
    } else {
      let (computed, overflow) = end.addingReportingOverflow(1)
      self.endExclusive = overflow ? Int64.max : computed
    }
    self.total = total
  }

  var expectedLength: Int64 {
    let (length, overflow) = endExclusive.subtractingReportingOverflow(start)
    return overflow ? Int64.max : length
  }
}

enum StreamingRequestPriority: Int, Comparable {
  case normal = 0
  case high = 1

  static func < (lhs: StreamingRequestPriority, rhs: StreamingRequestPriority) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

struct ConsumerDemandRange: Equatable {
  let start: Int64
  let end: Int64
  let priority: StreamingRequestPriority
  let isValidation: Bool
}

/// 跨实例共享的有界 HTTP Range 上游调度器：
/// - 同一 `(cacheKey, generation)` 上游并发上限为 `maxPerContextConcurrentTasks`（默认 2），重叠区间自动去重；
/// - 全局音视频共享上游并发上限为 `maxGlobalConcurrentTasks`（默认 6）；
/// - 头/尾探针（128 KiB）赋予高优先级，支持 `non-faststart` MP4 快速嗅探 `moov`；
/// - 所有消费者取消/无需求后允许取消最后一条上游任务，杜绝后台偷跑下载；
/// - 强制使用 `URLSessionConfiguration.ephemeral` 且禁用系统 Cookie 自动存取。
final class StreamingCacheCoordinator: NSObject,
  URLSessionDataDelegate,
  URLSessionTaskDelegate,
  @unchecked Sendable
{
  static let shared = StreamingCacheCoordinator()

  static let defaultMaxGlobalConcurrentTasks = 6
  static let defaultMaxPerContextConcurrentTasks = 2
  static let defaultZeroDemandGraceInterval: TimeInterval = 0.2
  static let taskReuseWindowBytes: Int64 = 256 * 1024
  static let maxSequentialLookaheadBytes: Int64 = 2 * 1024 * 1024
  static let maxRedirects = 5

  struct ConsumerCallbacks {
    let loaderQueue: DispatchQueue
    let onDataOrStateUpdated: (_ meta: PlayerCacheMeta, _ mode: StreamingCacheMode) -> Void
    let onGenerationChanged: (_ newGeneration: Int64) -> Void
    let onFullStreamEOF: () -> Void
    let onFatalError: (_ error: PlayerStructuredError) -> Void
  }

  private final class ConsumerEntry {
    var demands: [ConsumerDemandRange] = []
    let callbacks: ConsumerCallbacks

    init(callbacks: ConsumerCallbacks) {
      self.callbacks = callbacks
    }
  }

  private final class ContextEntry {
    let cacheKey: String
    var generation: Int64
    var policy: PlayerCachePolicy
    var originalURL: URL
    var headers: [String: String]
    var allowedCredentialDomains: [String]
    var allowedCredentialExactHosts: [String]
    var preferredExtension: String?
    var preferredMimeType: String?
    var lease: CacheLease
    var meta: PlayerCacheMeta
    var mode: StreamingCacheMode
    var needsCrossSessionValidation: Bool = false
    var consumers: [UUID: ConsumerEntry] = [:]
    var zeroDemandWorkItem: DispatchWorkItem?

    init(
      cacheKey: String,
      generation: Int64,
      policy: PlayerCachePolicy,
      originalURL: URL,
      headers: [String: String],
      allowedCredentialDomains: [String],
      allowedCredentialExactHosts: [String],
      preferredExtension: String?,
      preferredMimeType: String?,
      lease: CacheLease,
      meta: PlayerCacheMeta,
      mode: StreamingCacheMode
    ) {
      self.cacheKey = cacheKey
      self.generation = generation
      self.policy = policy
      self.originalURL = originalURL
      self.headers = headers
      self.allowedCredentialDomains = allowedCredentialDomains
      self.allowedCredentialExactHosts = allowedCredentialExactHosts
      self.preferredExtension = preferredExtension
      self.preferredMimeType = preferredMimeType
      self.lease = lease
      self.meta = meta
      self.mode = mode
    }
  }

  private final class UpstreamTask {
    let task: URLSessionDataTask
    let cacheKey: String
    var generation: Int64
    var lease: CacheLease
    let originalURL: URL
    var headers: [String: String]
    let allowedCredentialDomains: [String]
    let allowedCredentialExactHosts: [String]
    let requestedStart: Int64
    let requestedEnd: Int64
    let priority: StreamingRequestPriority
    var sentIfRange: Bool
    var isValidation: Bool
    var writeOffset: Int64
    var receivedBytes: Int64 = 0
    var statusCode: Int = 0
    var validated206EndExclusive: Int64?
    var headerParsed: Bool = false
    var redirectCount: Int = 0
    var credentialsStripped: Bool = false
    var isSuspendedForBackpressure: Bool = false
    var didEmitTerminalError: Bool = false

    init(
      task: URLSessionDataTask,
      cacheKey: String,
      generation: Int64,
      lease: CacheLease,
      originalURL: URL,
      headers: [String: String],
      allowedCredentialDomains: [String],
      allowedCredentialExactHosts: [String],
      requestedStart: Int64,
      requestedEnd: Int64,
      priority: StreamingRequestPriority,
      sentIfRange: Bool,
      isValidation: Bool
    ) {
      self.task = task
      self.cacheKey = cacheKey
      self.generation = generation
      self.lease = lease
      self.originalURL = originalURL
      self.headers = headers
      self.allowedCredentialDomains = allowedCredentialDomains
      self.allowedCredentialExactHosts = allowedCredentialExactHosts
      self.requestedStart = requestedStart
      self.requestedEnd = requestedEnd
      self.priority = priority
      self.sentIfRange = sentIfRange
      self.isValidation = isValidation
      self.writeOffset = requestedStart
    }
  }

  let cache: PlayerCacheStore
  let maxGlobalConcurrentTasks: Int
  let maxPerContextConcurrentTasks: Int
  let zeroDemandGraceInterval: TimeInterval

  private let coordinatorQueue = DispatchQueue(
    label: "io.github.loshine.flutternga.player.coordinator"
  )
  private var urlSession: URLSession!
  private var contextsByKey: [String: ContextEntry] = [:]
  private var activeTasks: [Int: UpstreamTask] = [:]
  private var isInvalidated = false

  init(
    cache: PlayerCacheStore = .shared,
    maxGlobalConcurrentTasks: Int = StreamingCacheCoordinator.defaultMaxGlobalConcurrentTasks,
    maxPerContextConcurrentTasks: Int = StreamingCacheCoordinator.defaultMaxPerContextConcurrentTasks,
    zeroDemandGraceInterval: TimeInterval = StreamingCacheCoordinator.defaultZeroDemandGraceInterval,
    protocolClasses: [AnyClass]? = nil
  ) {
    self.cache = cache
    self.maxGlobalConcurrentTasks = max(1, maxGlobalConcurrentTasks)
    self.maxPerContextConcurrentTasks = max(1, maxPerContextConcurrentTasks)
    self.zeroDemandGraceInterval = max(0, zeroDemandGraceInterval)

    let opQueue = OperationQueue()
    opQueue.underlyingQueue = coordinatorQueue
    opQueue.maxConcurrentOperationCount = 1

    super.init()

    let config = Self.makeSessionConfiguration(protocolClasses: protocolClasses)
    self.urlSession = URLSession(
      configuration: config,
      delegate: self,
      delegateQueue: opQueue
    )
  }

  static func makeSessionConfiguration(
    protocolClasses: [AnyClass]? = nil
  ) -> URLSessionConfiguration {
    let config = URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 300
    if let protocolClasses {
      config.protocolClasses = protocolClasses
    }
    return config
  }

  func invalidate() {
    coordinatorQueue.sync {
      guard !isInvalidated else { return }
      isInvalidated = true
      for context in contextsByKey.values {
        context.zeroDemandWorkItem?.cancel()
        context.lease.releaseOnce()
      }
      contextsByKey.removeAll()
      activeTasks.removeAll()
      urlSession.invalidateAndCancel()
    }
  }

  func activeTaskCount(for cacheKey: String? = nil) -> Int {
    coordinatorQueue.sync {
      guard let cacheKey else { return activeTasks.count }
      return activeTasks.values.filter { $0.cacheKey == cacheKey }.count
    }
  }

  func registerConsumer(
    consumerId: UUID,
    cacheKey: String,
    policy: PlayerCachePolicy,
    originalURL: URL,
    headers: [String: String],
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String],
    preferredExtension: String?,
    preferredMimeType: String?,
    meta: PlayerCacheMeta,
    needsCrossSessionValidation: Bool,
    callbacks: ConsumerCallbacks
  ) {
    coordinatorQueue.async { [weak self] in
      guard let self, !self.isInvalidated else { return }
      let context = self.contextOrCreateLocked(
        cacheKey: cacheKey,
        policy: policy,
        originalURL: originalURL,
        headers: headers,
        allowedCredentialDomains: allowedCredentialDomains,
        allowedCredentialExactHosts: allowedCredentialExactHosts,
        preferredExtension: preferredExtension,
        preferredMimeType: preferredMimeType,
        meta: meta,
        needsCrossSessionValidation: needsCrossSessionValidation
      )
      context.zeroDemandWorkItem?.cancel()
      context.zeroDemandWorkItem = nil
      context.consumers[consumerId] = ConsumerEntry(callbacks: callbacks)
    }
  }

  func updateConsumerDemand(
    consumerId: UUID,
    cacheKey: String,
    generation: Int64,
    demands: [ConsumerDemandRange],
    needsCrossSessionValidation: Bool
  ) {
    coordinatorQueue.async { [weak self] in
      guard let self, !self.isInvalidated else { return }
      guard let context = self.contextsByKey[cacheKey] else { return }
      if generation != context.generation {
        return
      }
      guard let consumer = context.consumers[consumerId] else { return }
      consumer.demands = demands
      context.needsCrossSessionValidation =
        context.needsCrossSessionValidation && needsCrossSessionValidation

      if !demands.isEmpty {
        context.zeroDemandWorkItem?.cancel()
        context.zeroDemandWorkItem = nil
      }

      self.resumeBackpressuredTasksIfNeededLocked(for: context)
      self.pruneUnneededTasksLocked(for: context)
      self.scheduleNextTasksLocked()
    }
  }

  func unregisterConsumer(consumerId: UUID, cacheKey: String) {
    coordinatorQueue.async { [weak self] in
      guard let self, !self.isInvalidated else { return }
      guard let context = self.contextsByKey[cacheKey] else { return }
      context.consumers.removeValue(forKey: consumerId)

      if context.consumers.isEmpty {
        context.zeroDemandWorkItem?.cancel()
        context.zeroDemandWorkItem = nil
        self.cancelAllTasksLocked(for: cacheKey)
        context.lease.releaseOnce()
        self.contextsByKey.removeValue(forKey: cacheKey)
        self.scheduleNextTasksLocked()
      } else {
        self.pruneUnneededTasksLocked(for: context)
        self.scheduleNextTasksLocked()
      }
    }
  }

  // MARK: - 任务调度与裁剪（coordinatorQueue 串行执行）

  private func contextOrCreateLocked(
    cacheKey: String,
    policy: PlayerCachePolicy,
    originalURL: URL,
    headers: [String: String],
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String],
    preferredExtension: String?,
    preferredMimeType: String?,
    meta: PlayerCacheMeta,
    needsCrossSessionValidation: Bool
  ) -> ContextEntry {
    if let existing = contextsByKey[cacheKey] {
      if policy == .video {
        existing.policy = .video
      }
      return existing
    }
    let lease = cache.acquireLease(for: cacheKey, policy: policy)
    let mode = cache.currentMode(for: cacheKey) ?? .persistentChunkCache
    let entry = ContextEntry(
      cacheKey: cacheKey,
      generation: lease.generation,
      policy: policy,
      originalURL: originalURL,
      headers: headers,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts,
      preferredExtension: preferredExtension,
      preferredMimeType: preferredMimeType,
      lease: lease,
      meta: meta,
      mode: mode
    )
    entry.needsCrossSessionValidation = needsCrossSessionValidation
    contextsByKey[cacheKey] = entry
    return entry
  }

  private func aggregatedDemandsLocked(for context: ContextEntry) -> [ConsumerDemandRange] {
    context.consumers.values
      .flatMap { $0.demands }
      .sorted {
        if $0.priority != $1.priority { return $0.priority > $1.priority }
        if $0.start != $1.start { return $0.start < $1.start }
        return $0.end < $1.end
      }
  }

  private func resumeBackpressuredTasksIfNeededLocked(for context: ContextEntry) {
    guard context.mode == .nonRangeSequentialStreaming else { return }
    let minDemand = context.consumers.values.flatMap(\.demands).map(\.start).min() ?? 0
    for upstream in activeTasks.values
    where upstream.cacheKey == context.cacheKey && upstream.generation == context.generation {
      if upstream.isSuspendedForBackpressure
        && (upstream.writeOffset - minDemand) <= Self.maxSequentialLookaheadBytes
      {
        upstream.isSuspendedForBackpressure = false
        upstream.task.resume()
      }
    }
  }

  private func pruneUnneededTasksLocked(for context: ContextEntry) {
    let demands = aggregatedDemandsLocked(for: context)
    let keyTasks = activeTasks.filter {
      $0.value.cacheKey == context.cacheKey && $0.value.generation == context.generation
    }
    guard !keyTasks.isEmpty else { return }

    if demands.isEmpty {
      if context.consumers.isEmpty || zeroDemandGraceInterval <= 0 {
        for (id, upstream) in keyTasks {
          upstream.task.cancel()
          activeTasks.removeValue(forKey: id)
        }
      } else if context.zeroDemandWorkItem == nil {
        let key = context.cacheKey
        let generation = context.generation
        let work = DispatchWorkItem { [weak self] in
          guard let self, !self.isInvalidated else { return }
          guard let currentContext = self.contextsByKey[key],
            currentContext.generation == generation
          else {
            return
          }
          currentContext.zeroDemandWorkItem = nil
          if self.aggregatedDemandsLocked(for: currentContext).isEmpty {
            self.cancelAllTasksLocked(for: key)
            self.scheduleNextTasksLocked()
          }
        }
        context.zeroDemandWorkItem = work
        coordinatorQueue.asyncAfter(deadline: .now() + zeroDemandGraceInterval, execute: work)
      }
      return
    }

    for (id, upstream) in keyTasks {
      if upstream.isValidation {
        continue
      }
      if context.mode == .nonRangeSequentialStreaming && upstream.requestedStart == 0 {
        let hasFutureDemand = demands.contains { $0.start >= upstream.writeOffset }
        if !hasFutureDemand {
          upstream.task.cancel()
          activeTasks.removeValue(forKey: id)
        }
        continue
      }

      let stillNeeded = demands.contains { demand in
        demand.start >= upstream.requestedStart
          && demand.start < upstream.requestedEnd
          && demand.start <= max(upstream.writeOffset, upstream.requestedStart).saturatingAdd(Self.taskReuseWindowBytes)
      }
      if !stillNeeded {
        upstream.task.cancel()
        activeTasks.removeValue(forKey: id)
      }
    }
  }

  private func scheduleNextTasksLocked() {
    guard !isInvalidated else { return }

    struct PendingCandidate {
      let context: ContextEntry
      let demand: ConsumerDemandRange
    }

    var candidates: [PendingCandidate] = []
    for context in contextsByKey.values {
      let demands = aggregatedDemandsLocked(for: context)
      for demand in demands {
        if !demand.isValidation
          && context.meta.contentLength > 0
          && demand.start >= context.meta.contentLength
        {
          continue
        }
        if !demand.isValidation
          && context.mode == .nonRangeSequentialStreaming
          && !context.meta.acceptRanges
          && demand.start > 0
          && demand.start < max(
            context.meta.ranges.map(\.end).max() ?? 0,
            cache.maxReceivedEnd(for: context.cacheKey, lease: context.lease)
          )
        {
          continue
        }
        if isDemandCoveredLocked(demand, in: context) {
          continue
        }
        if !demand.isValidation
          && cache.hasAvailableData(
            for: context.cacheKey,
            policy: context.policy,
            at: demand.start
          )
        {
          continue
        }
        candidates.append(PendingCandidate(context: context, demand: demand))
      }
    }

    candidates.sort {
      if $0.demand.priority != $1.demand.priority {
        return $0.demand.priority > $1.demand.priority
      }
      return $0.demand.start < $1.demand.start
    }

    for candidate in candidates {
      let context = candidate.context
      if isDemandCoveredLocked(candidate.demand, in: context) {
        continue
      }

      let contextTaskCount = activeTasks.values.filter {
        $0.cacheKey == context.cacheKey && $0.generation == context.generation
      }.count
      if contextTaskCount >= maxPerContextConcurrentTasks {
        continue
      }

      if activeTasks.count >= maxGlobalConcurrentTasks {
        if candidate.demand.priority == .high,
          let victim = activeTasks.values.first(where: { $0.priority == .normal })
        {
          victim.task.cancel()
          activeTasks.removeValue(forKey: victim.task.taskIdentifier)
        } else {
          break
        }
      }

      startUpstreamTaskLocked(for: context, demand: candidate.demand)
    }
  }

  private func isDemandCoveredLocked(
    _ demand: ConsumerDemandRange,
    in context: ContextEntry
  ) -> Bool {
    for upstream in activeTasks.values
    where upstream.cacheKey == context.cacheKey && upstream.generation == context.generation {
      if context.mode == .nonRangeSequentialStreaming && upstream.requestedStart == 0 {
        if demand.start >= upstream.writeOffset {
          return true
        }
      }
      if upstream.requestedStart <= demand.start
        && demand.start < upstream.requestedEnd
        && demand.start <= max(upstream.writeOffset, upstream.requestedStart).saturatingAdd(Self.taskReuseWindowBytes)
      {
        return true
      }
      if !upstream.headerParsed
        && upstream.requestedStart <= demand.start
        && demand.start < upstream.requestedEnd
      {
        return true
      }
    }
    return false
  }

  private func startUpstreamTaskLocked(
    for context: ContextEntry,
    demand: ConsumerDemandRange
  ) {
    var request = URLRequest(url: context.originalURL)
    request.httpMethod = "GET"
    request.cachePolicy = .reloadIgnoringLocalCacheData
    for (key, value) in context.headers {
      request.setValue(value, forHTTPHeaderField: key)
    }
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

    let isSequentialWithoutRange =
      context.mode == .nonRangeSequentialStreaming && !context.meta.acceptRanges && demand.start == 0
    var sentIfRange = false
    if !isSequentialWithoutRange {
      let inclusiveEnd = max(demand.start, demand.end - 1)
      request.setValue("bytes=\(demand.start)-\(inclusiveEnd)", forHTTPHeaderField: "Range")
      if let etag = context.meta.etag, context.meta.hasStrongETag {
        request.setValue(etag, forHTTPHeaderField: "If-Range")
        sentIfRange = true
      }
    }

    let task = urlSession.dataTask(with: request)
    task.priority =
      demand.priority == .high ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
    activeTasks[task.taskIdentifier] = UpstreamTask(
      task: task,
      cacheKey: context.cacheKey,
      generation: context.generation,
      lease: context.lease,
      originalURL: context.originalURL,
      headers: request.allHTTPHeaderFields ?? context.headers,
      allowedCredentialDomains: context.allowedCredentialDomains,
      allowedCredentialExactHosts: context.allowedCredentialExactHosts,
      requestedStart: demand.start,
      requestedEnd: demand.end,
      priority: demand.priority,
      sentIfRange: sentIfRange,
      isValidation: demand.isValidation
    )
    fngaPlayerLog(
      "HTTP upstream request key=\(fngaPlayerShortKey(context.cacheKey)) gen=\(context.generation) range=\(demand.start)-\(max(demand.start, demand.end - 1)) validate=\(demand.isValidation) url=\(fngaPlayerSanitizeURL(context.originalURL))"
    )
    task.resume()
  }

  private func cancelAllTasksLocked(for cacheKey: String, excludingTaskId: Int? = nil) {
    let ids = activeTasks.compactMap { id, upstream -> Int? in
      guard upstream.cacheKey == cacheKey else { return nil }
      if let excludingTaskId, id == excludingTaskId { return nil }
      return id
    }
    for id in ids {
      if let upstream = activeTasks.removeValue(forKey: id) {
        upstream.task.cancel()
      }
    }
  }

  private func notifyConsumersDataUpdatedLocked(for context: ContextEntry) {
    let meta = context.meta
    let mode = context.mode
    for consumer in context.consumers.values {
      consumer.callbacks.loaderQueue.async {
        consumer.callbacks.onDataOrStateUpdated(meta, mode)
      }
    }
  }

  private func notifyConsumersGenerationChangedLocked(
    for context: ContextEntry,
    newGeneration: Int64
  ) {
    for consumer in context.consumers.values {
      consumer.demands.removeAll()
      consumer.callbacks.loaderQueue.async {
        consumer.callbacks.onGenerationChanged(newGeneration)
      }
    }
  }

  private func notifyConsumersFullEOFLocked(for context: ContextEntry) {
    for consumer in context.consumers.values {
      consumer.callbacks.loaderQueue.async {
        consumer.callbacks.onFullStreamEOF()
      }
    }
  }

  private func failContextLocked(
    _ context: ContextEntry,
    with error: PlayerStructuredError
  ) {
    cancelAllTasksLocked(for: context.cacheKey)
    for consumer in context.consumers.values {
      consumer.demands.removeAll()
      consumer.callbacks.loaderQueue.async {
        consumer.callbacks.onFatalError(error)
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
    guard !isInvalidated, let upstream = activeTasks[task.taskIdentifier],
      let context = contextsByKey[upstream.cacheKey],
      upstream.generation == context.generation
    else {
      completionHandler(nil)
      return
    }

    upstream.redirectCount += 1
    guard upstream.redirectCount <= Self.maxRedirects,
      let targetURL = request.url,
      let scheme = targetURL.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let targetHost = targetURL.host,
      !targetHost.isEmpty
    else {
      completionHandler(nil)
      return
    }

    if StreamingPlayerResourceLoader.shouldRejectInsecureDowngrade(
      initialURL: upstream.originalURL,
      targetURL: targetURL,
      headers: upstream.headers
    ) {
      upstream.didEmitTerminalError = true
      activeTasks.removeValue(forKey: task.taskIdentifier)
      completionHandler(nil)
      failContextLocked(
        context,
        with: PlayerStructuredError(code: "network", httpStatus: response.statusCode)
      )
      return
    }

    let targetIsTrusted = StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
      initialURL: upstream.originalURL,
      targetURL: targetURL,
      allowedCredentialDomains: upstream.allowedCredentialDomains,
      allowedCredentialExactHosts: upstream.allowedCredentialExactHosts
    )
    if !targetIsTrusted {
      // 单调（粘滞）剥离：一旦重定向链命中非受信源，立即永久收敛为安全头白名单，后续即使跳回受信域也不得恢复。
      upstream.credentialsStripped = true
      upstream.headers = StreamingPlayerResourceLoader.filterSafeRedirectHeaders(upstream.headers)
    }

    var sanitized: URLRequest
    if upstream.credentialsStripped {
      // Foundation 的 `URLRequest.allHTTPHeaderFields = ...` 为合并语义而非清空替换；
      // 命中非受信源后必须重建干净的 URLRequest，仅写入白名单头与 Accept-Encoding: identity，彻底杜绝任何凭据/自定义头残留。
      sanitized = URLRequest(
        url: targetURL,
        cachePolicy: .reloadIgnoringLocalCacheData,
        timeoutInterval: request.timeoutInterval
      )
      sanitized.httpMethod = request.httpMethod ?? "GET"
      let filteredFromRequest = StreamingPlayerResourceLoader.filterSafeRedirectHeaders(
        request.allHTTPHeaderFields ?? [:]
      )
      for (key, value) in filteredFromRequest {
        sanitized.setValue(value, forHTTPHeaderField: key)
      }
    } else {
      sanitized = request
    }
    for (key, value) in upstream.headers {
      if sanitized.value(forHTTPHeaderField: key) == nil {
        sanitized.setValue(value, forHTTPHeaderField: key)
      }
    }
    sanitized.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    completionHandler(sanitized)
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    guard !isInvalidated, let upstream = activeTasks[dataTask.taskIdentifier],
      let context = contextsByKey[upstream.cacheKey],
      upstream.generation == context.generation
    else {
      completionHandler(.cancel)
      return
    }
    guard let httpResponse = response as? HTTPURLResponse else {
      completionHandler(.allow)
      return
    }

    let status = httpResponse.statusCode
    upstream.statusCode = status
    fngaPlayerLog(
      "HTTP upstream response key=\(fngaPlayerShortKey(context.cacheKey)) gen=\(upstream.generation) status=\(status) expectedLen=\(httpResponse.expectedContentLength)"
    )

    if status == 416 {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      handle416ResponseLocked(
        httpResponse: httpResponse,
        upstream: upstream,
        context: context
      )
      scheduleNextTasksLocked()
      return
    }

    if status < 200 || status >= 300 {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      failContextLocked(context, with: StreamingPlayerResourceLoader.mapHTTPStatusError(status))
      scheduleNextTasksLocked()
      return
    }

    if status == 204 || (status != 206 && httpResponse.expectedContentLength == 0) {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      failContextLocked(
        context,
        with: PlayerStructuredError(code: "invalid_content", httpStatus: status)
      )
      scheduleNextTasksLocked()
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
      failContextLocked(
        context,
        with: PlayerStructuredError(code: "invalid_content", httpStatus: status)
      )
      scheduleNextTasksLocked()
      return
    }

    let contentRangeHeader = httpResponse.value(forHTTPHeaderField: "Content-Range")
    let acceptRangesHeader =
      (httpResponse.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()

    let totalLength: Int64?
    let acceptRanges: Bool
    if status == 206 {
      guard
        let validated = StreamingPlayerResourceLoader.validate206ContentRange(
          contentRangeHeader,
          expectedStart: upstream.requestedStart
        )
      else {
        fngaPlayerLog(
          "Reject malformed 206 Content-Range for key=\(fngaPlayerShortKey(context.cacheKey))"
        )
        completionHandler(.cancel)
        activeTasks.removeValue(forKey: dataTask.taskIdentifier)
        failContextLocked(context, with: PlayerStructuredError(code: "network", httpStatus: 206))
        scheduleNextTasksLocked()
        return
      }
      upstream.writeOffset = validated.start
      upstream.validated206EndExclusive = validated.endExclusive
      totalLength = validated.total
      acceptRanges = true
    } else {
      upstream.writeOffset = 0
      upstream.validated206EndExclusive = nil
      let expected = httpResponse.expectedContentLength
      totalLength = expected > 0 ? expected : nil
      acceptRanges = upstream.requestedStart > 0 ? false : acceptRangesHeader.contains("bytes")
    }

    let etag = httpResponse.value(forHTTPHeaderField: "ETag")
    let effectiveExt = context.preferredExtension ?? httpResponse.suggestedFilename.flatMap {
      let ext = URL(fileURLWithPath: $0).pathExtension
      return ext.isEmpty ? nil : ext
    }

    let forceReset =
      (upstream.sentIfRange && status == 200)
      || (upstream.requestedStart > 0 && status == 200 && !context.meta.ranges.isEmpty)

    guard
      let updateResult = cache.updateSessionMetadata(
        for: context.cacheKey,
        lease: upstream.lease,
        contentLength: totalLength,
        mimeType: contentType.isEmpty ? context.preferredMimeType : contentType,
        fileExtension: effectiveExt,
        acceptRanges: acceptRanges,
        etag: etag,
        forceReset: forceReset
      )
    else {
      completionHandler(.cancel)
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      scheduleNextTasksLocked()
      return
    }

    context.meta = updateResult.meta
    context.mode = updateResult.mode
    context.needsCrossSessionValidation = false

    if updateResult.didBumpGeneration {
      let newGen = updateResult.generation
      context.generation = newGen
      context.lease = cache.renewLease(context.lease)
      if status == 200 && upstream.writeOffset == 0 {
        cancelAllTasksLocked(for: context.cacheKey, excludingTaskId: dataTask.taskIdentifier)
        upstream.generation = newGen
        upstream.lease = context.lease
        notifyConsumersGenerationChangedLocked(for: context, newGeneration: newGen)
      } else {
        completionHandler(.cancel)
        activeTasks.removeValue(forKey: dataTask.taskIdentifier)
        cancelAllTasksLocked(for: context.cacheKey)
        notifyConsumersGenerationChangedLocked(for: context, newGeneration: newGen)
        scheduleNextTasksLocked()
        return
      }
    }

    upstream.headerParsed = true
    upstream.isValidation = false
    completionHandler(.allow)
    notifyConsumersDataUpdatedLocked(for: context)
  }

  private func handle416ResponseLocked(
    httpResponse: HTTPURLResponse,
    upstream: UpstreamTask,
    context: ContextEntry
  ) {
    let rangeTotal = StreamingPlayerResourceLoader.parse416ContentRange(
      httpResponse.value(forHTTPHeaderField: "Content-Range")
    )

    if context.needsCrossSessionValidation || upstream.isValidation {
      context.needsCrossSessionValidation = false
      if let reset = cache.updateSessionMetadata(
        for: context.cacheKey,
        lease: upstream.lease,
        contentLength: nil,
        mimeType: nil,
        fileExtension: nil,
        acceptRanges: nil,
        etag: nil,
        forceReset: true
      ) {
        context.generation = reset.generation
        context.meta = reset.meta
        context.mode = reset.mode
        context.lease = cache.renewLease(context.lease)
        cancelAllTasksLocked(for: context.cacheKey)
        notifyConsumersGenerationChangedLocked(for: context, newGeneration: reset.generation)
      }
      return
    }

    if let totalN = rangeTotal, totalN > 0 {
      if context.meta.contentLength > 0 && context.meta.contentLength != totalN {
        if let reset = cache.bumpGeneration(
          for: context.cacheKey,
          expectedGeneration: context.generation
        ) {
          context.generation = reset.generation
          context.meta = reset.meta
          context.mode = reset.mode
          context.lease = cache.renewLease(context.lease)
          cancelAllTasksLocked(for: context.cacheKey)
          notifyConsumersGenerationChangedLocked(for: context, newGeneration: reset.generation)
        }
        return
      }

      if upstream.requestedStart >= totalN && context.meta.contentLength == totalN {
        if cache.promoteToCompleteIfReady(
          for: context.cacheKey,
          lease: upstream.lease,
          eofReached: false
        ) != nil, let latest = cache.currentMeta(for: context.cacheKey) {
          context.meta = latest
        }
        notifyConsumersDataUpdatedLocked(for: context)
        return
      }
    }

    let remainingForContext = activeTasks.values.contains {
      $0.cacheKey == context.cacheKey && $0.generation == context.generation
    }
    if !remainingForContext {
      failContextLocked(context, with: PlayerStructuredError(code: "network", httpStatus: 416))
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard !isInvalidated,
      let upstream = activeTasks[dataTask.taskIdentifier],
      let context = contextsByKey[upstream.cacheKey],
      upstream.generation == context.generation,
      !data.isEmpty
    else {
      return
    }

    let (nextWriteOffset, writeOverflow) = upstream.writeOffset.addingReportingOverflow(
      Int64(data.count)
    )
    if writeOverflow {
      fngaPlayerLog(
        "Stream writeOffset overflow key=\(fngaPlayerShortKey(context.cacheKey)) offset=\(upstream.writeOffset) count=\(data.count)"
      )
      dataTask.cancel()
      activeTasks.removeValue(forKey: dataTask.taskIdentifier)
      failContextLocked(
        context,
        with: PlayerStructuredError(code: "network", httpStatus: upstream.statusCode > 0 ? upstream.statusCode : nil)
      )
      scheduleNextTasksLocked()
      return
    }

    if upstream.statusCode == 206, let maxEnd = upstream.validated206EndExclusive {
      if nextWriteOffset > maxEnd {
        fngaPlayerLog(
          "206 payload overflow key=\(fngaPlayerShortKey(context.cacheKey)) offset=\(nextWriteOffset) maxEnd=\(maxEnd)"
        )
        dataTask.cancel()
        activeTasks.removeValue(forKey: dataTask.taskIdentifier)
        failContextLocked(context, with: PlayerStructuredError(code: "network", httpStatus: 206))
        scheduleNextTasksLocked()
        return
      }
    }

    if let writeResult = cache.writePartialData(
      data,
      at: upstream.writeOffset,
      for: context.cacheKey,
      lease: upstream.lease
    ) {
      context.meta = writeResult.meta
      context.mode = writeResult.mode
    }
    upstream.writeOffset = nextWriteOffset
    upstream.receivedBytes += Int64(data.count)

    if context.mode == .nonRangeSequentialStreaming {
      let minDemand = context.consumers.values.flatMap(\.demands).map(\.start).min()
      if let minDemand,
        (upstream.writeOffset - minDemand) > Self.maxSequentialLookaheadBytes,
        !upstream.isSuspendedForBackpressure
      {
        upstream.isSuspendedForBackpressure = true
        upstream.task.suspend()
      }
    }

    notifyConsumersDataUpdatedLocked(for: context)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard !isInvalidated else { return }
    guard let removed = activeTasks.removeValue(forKey: task.taskIdentifier) else {
      scheduleNextTasksLocked()
      return
    }
    guard let context = contextsByKey[removed.cacheKey],
      removed.generation == context.generation
    else {
      scheduleNextTasksLocked()
      return
    }

    if removed.didEmitTerminalError {
      scheduleNextTasksLocked()
      return
    }

    if let nsError = error as NSError? {
      if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
        scheduleNextTasksLocked()
        return
      }
      let hasRemaining = activeTasks.values.contains {
        $0.cacheKey == context.cacheKey && $0.generation == context.generation
      }
      if !hasRemaining {
        failContextLocked(context, with: PlayerStructuredError(code: "network", httpStatus: nil))
      }
      scheduleNextTasksLocked()
      return
    }

    if removed.receivedBytes == 0 {
      failContextLocked(
        context,
        with: PlayerStructuredError(
          code: "invalid_content",
          httpStatus: removed.statusCode > 0 ? removed.statusCode : nil
        )
      )
      scheduleNextTasksLocked()
      return
    }

    if removed.statusCode == 206,
      let expectedEnd = removed.validated206EndExclusive,
      removed.writeOffset < expectedEnd
    {
      failContextLocked(context, with: PlayerStructuredError(code: "network", httpStatus: 206))
      scheduleNextTasksLocked()
      return
    }

    let fullEOF = StreamingPlayerResourceLoader.isFullStreamEOF(
      statusCode: removed.statusCode,
      requestedStart: removed.requestedStart,
      writeOffset: removed.writeOffset,
      knownContentLength: context.meta.contentLength
    )
    if fullEOF {
      notifyConsumersFullEOFLocked(for: context)
    }
    if cache.promoteToCompleteIfReady(
      for: context.cacheKey,
      lease: removed.lease,
      eofReached: fullEOF
    ) != nil, let latest = cache.currentMeta(for: context.cacheKey) {
      context.meta = latest
    }
    notifyConsumersDataUpdatedLocked(for: context)
    scheduleNextTasksLocked()
  }
}

/// 音视频共用的边下边播 `AVAssetResourceLoaderDelegate`：
/// - 持有独立 `CacheLease` 并接入 `StreamingCacheCoordinator` 共享上游调度；
/// - 严格采用有界 HTTP Range 窗口（初探 128 KiB / 顺序 1 MiB），禁止发送无上界 `bytes=<offset>-`；
/// - 单轮 `fulfillDataRequest` 限制字节预算并主动 `loaderQueue.async` 让出执行权，确保取消与 Seek 及时响应；
/// - 支持 `persistentChunkCache`、`nonCachedRangeStreaming`（超限/写盘失败补拉防卡死）、`nonRangeSequentialStreaming`。
final class StreamingPlayerResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
  static let customHttpsScheme = "fnga-player-https"
  static let customHttpScheme = "fnga-player-http"

  static let initialProbeBytes: Int64 = 128 * 1024
  static let sequentialWindowBytes: Int64 = 1024 * 1024
  static let tailProbeThresholdBytes: Int64 = 512 * 1024
  static let responseChunkBytes = 64 * 1024
  static let maxPerRequestFulfillBytes = 512 * 1024
  static let maxPerRoundFulfillBytes = 1024 * 1024

  let loaderQueue = DispatchQueue(label: "io.github.loshine.flutternga.player.loader")

  private let consumerId = UUID()
  private let cacheKey: String
  private let policy: PlayerCachePolicy
  private let cache: PlayerCacheStore
  private let coordinator: StreamingCacheCoordinator

  private let onBufferedUpdated: (Double?, Bool) -> Void
  private let onFatalError: (PlayerStructuredError) -> Void

  private let leaseLock = NSLock()
  private var _lease: CacheLease
  private var lease: CacheLease {
    get {
      leaseLock.lock()
      defer { leaseLock.unlock() }
      return _lease
    }
    set {
      leaseLock.lock()
      defer { leaseLock.unlock() }
      _lease = newValue
    }
  }
  private var meta: PlayerCacheMeta
  private var mode: StreamingCacheMode
  private var needsCrossSessionValidation = false
  private var pendingRequests: [AVAssetResourceLoadingRequest] = []
  private var isCancelled = false
  private var streamEOF = false
  private var isYieldProcessScheduled = false
  private var lastReportedRatio: Double = -1

  init(
    originalURL: URL,
    cacheKey: String,
    policy: PlayerCachePolicy = .audio,
    headers: [String: String],
    allowedCredentialDomains: [String] = [],
    allowedCredentialExactHosts: [String] = [],
    preferredExtension: String?,
    preferredMimeType: String?,
    cache: PlayerCacheStore = .shared,
    coordinator: StreamingCacheCoordinator = .shared,
    onBufferedUpdated: @escaping (Double?, Bool) -> Void,
    onFatalError: @escaping (PlayerStructuredError) -> Void
  ) {
    self.cacheKey = cacheKey
    self.policy = policy
    self.cache = cache
    self.coordinator = coordinator
    self.onBufferedUpdated = onBufferedUpdated
    self.onFatalError = onFatalError

    let acquiredLease = cache.acquireLease(for: cacheKey, policy: policy)
    self._lease = acquiredLease
    let preparedMeta =
      cache.preparePartialSession(
        for: cacheKey,
        lease: acquiredLease,
        preferredExtension: preferredExtension,
        preferredMimeType: preferredMimeType
      )
      ?? PlayerCacheMeta(
        uti: PlayerCacheStore.resolveUTI(
          mimeType: preferredMimeType,
          fileExtension: preferredExtension
        ),
        fileExtension: PlayerCacheStore.sanitizeExtension(preferredExtension)
      )
    self.meta = preparedMeta
    self.mode = cache.currentMode(for: cacheKey) ?? .persistentChunkCache
    self.needsCrossSessionValidation =
      !preparedMeta.complete && !preparedMeta.ranges.isEmpty && preparedMeta.hasStrongETag

    super.init()

    let callbacks = StreamingCacheCoordinator.ConsumerCallbacks(
      loaderQueue: loaderQueue,
      onDataOrStateUpdated: { [weak self] latestMeta, latestMode in
        guard let self, !self.isCancelled else { return }
        self.meta = latestMeta
        self.mode = latestMode
        self.needsCrossSessionValidation = false
        self.notifyBufferedProgress(force: false)
        self.processPendingRequests(refreshFromStore: false)
      },
      onGenerationChanged: { [weak self] _ in
        guard let self, !self.isCancelled else { return }
        self.lease = self.cache.renewLease(self.lease)
        if let latest = self.cache.currentMeta(for: self.cacheKey) {
          self.meta = latest
        }
        self.mode = self.cache.currentMode(for: self.cacheKey) ?? .persistentChunkCache
        self.needsCrossSessionValidation = false
        self.streamEOF = false
        self.processPendingRequests()
      },
      onFullStreamEOF: { [weak self] in
        guard let self, !self.isCancelled else { return }
        self.streamEOF = true
        self.notifyBufferedProgress(force: true)
        self.processPendingRequests()
      },
      onFatalError: { [weak self] error in
        guard let self, !self.isCancelled else { return }
        self.failAllRequests(with: error)
      }
    )

    coordinator.registerConsumer(
      consumerId: consumerId,
      cacheKey: cacheKey,
      policy: policy,
      originalURL: originalURL,
      headers: headers,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts,
      preferredExtension: preferredExtension,
      preferredMimeType: preferredMimeType,
      meta: preparedMeta,
      needsCrossSessionValidation: needsCrossSessionValidation,
      callbacks: callbacks
    )
  }

  deinit {
    coordinator.unregisterConsumer(consumerId: consumerId, cacheKey: cacheKey)
    lease.releaseOnce()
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
    let coordinator = self.coordinator
    let consumerId = self.consumerId
    let cacheKey = self.cacheKey
    let capturedLease = self.lease
    loaderQueue.async { [weak self] in
      if let self {
        guard !self.isCancelled else { return }
        self.isCancelled = true
        for request in self.pendingRequests where !request.isFinished && !request.isCancelled {
          request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
        }
        self.pendingRequests.removeAll()
        coordinator.unregisterConsumer(consumerId: consumerId, cacheKey: cacheKey)
        self.lease.releaseOnce()
      } else {
        coordinator.unregisterConsumer(consumerId: consumerId, cacheKey: cacheKey)
        capturedLease.releaseOnce()
      }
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
    pushCurrentDemands()
  }

  // MARK: - 请求调度与预算化回喂

  private func processPendingRequests(refreshFromStore: Bool = true) {
    guard !isCancelled else { return }

    if refreshFromStore {
      if let latestMeta = cache.currentMeta(for: cacheKey) {
        meta = latestMeta
      }
      if let latestMode = cache.currentMode(for: cacheKey) {
        mode = latestMode
      }
    }

    if needsCrossSessionValidation {
      if !pendingRequests.isEmpty {
        let validationOffset: Int64
        if meta.contentLength > 0,
          let first = meta.ranges.first,
          first.start == 0,
          first.end >= 0,
          first.end < meta.contentLength
        {
          validationOffset = first.end
        } else {
          validationOffset = 0
        }
        let end = validationOffset.saturatingAdd(Self.initialProbeBytes)
        guard end > validationOffset else { return }
        coordinator.updateConsumerDemand(
          consumerId: consumerId,
          cacheKey: cacheKey,
          generation: lease.generation,
          demands: [
            ConsumerDemandRange(
              start: validationOffset,
              end: end,
              priority: .high,
              isValidation: true
            )
          ],
          needsCrossSessionValidation: true
        )
      }
      return
    }

    var remaining: [AVAssetResourceLoadingRequest] = []
    var demands: [ConsumerDemandRange] = []
    var roundBudgetRemaining = Self.maxPerRoundFulfillBytes
    var needsYieldForMoreCachedData = false

    for request in pendingRequests {
      if request.isCancelled || request.isFinished { continue }

      if let info = request.contentInformationRequest, hasKnownHeaderMetadata {
        info.contentType = meta.uti
        info.isByteRangeAccessSupported =
          mode == .nonRangeSequentialStreaming ? false : meta.acceptRanges
        if meta.contentLength > 0 {
          info.contentLength = meta.contentLength
        }
      }

      guard let dataRequest = request.dataRequest else {
        if hasKnownHeaderMetadata {
          request.finishLoading()
        } else {
          remaining.append(request)
          demands.append(
            ConsumerDemandRange(
              start: 0,
              end: Self.initialProbeBytes,
              priority: .high,
              isValidation: false
            )
          )
        }
        continue
      }

      let budgetForRequest = min(Self.maxPerRequestFulfillBytes, max(0, roundBudgetRemaining))
      if budgetForRequest <= 0 {
        remaining.append(request)
        needsYieldForMoreCachedData = true
        if let demand = makeBoundedDemand(for: dataRequest) {
          demands.append(demand)
        }
        continue
      }

      let outcome = fulfillDataRequest(dataRequest: dataRequest, maxBudget: budgetForRequest)
      roundBudgetRemaining -= outcome.bytesFed
      if outcome.finished {
        request.finishLoading()
      } else {
        if mode == .nonRangeSequentialStreaming
          && !meta.acceptRanges
          && !outcome.hasMoreCachedData
          && Self.shouldRejectUnsatisfiableNonRangeSeek(
            mode: mode,
            acceptRanges: meta.acceptRanges,
            currentOffset: dataRequest.currentOffset,
            ranges: meta.ranges,
            maxReceivedEnd: cache.maxReceivedEnd(for: cacheKey, lease: lease),
            hasMoreCachedData: outcome.hasMoreCachedData
          )
        {
          // 无 Range 顺序流中已淘汰的历史偏移无法倒退补拉，及时拒绝避免无限从 0 重拉
          request.finishLoading(
            with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotLoadFromNetwork)
          )
          continue
        }
        remaining.append(request)
        if outcome.hasMoreCachedData {
          needsYieldForMoreCachedData = true
        } else if let demand = makeBoundedDemand(for: dataRequest) {
          demands.append(demand)
        }
      }
    }

    pendingRequests = remaining
    coordinator.updateConsumerDemand(
      consumerId: consumerId,
      cacheKey: cacheKey,
      generation: lease.generation,
      demands: demands,
      needsCrossSessionValidation: false
    )

    if needsYieldForMoreCachedData && !isYieldProcessScheduled && !isCancelled {
      isYieldProcessScheduled = true
      loaderQueue.async { [weak self] in
        guard let self else { return }
        self.isYieldProcessScheduled = false
        self.processPendingRequests()
      }
    }
  }

  private func pushCurrentDemands() {
    guard !isCancelled else { return }
    if needsCrossSessionValidation {
      if pendingRequests.isEmpty {
        coordinator.updateConsumerDemand(
          consumerId: consumerId,
          cacheKey: cacheKey,
          generation: lease.generation,
          demands: [],
          needsCrossSessionValidation: true
        )
      }
      return
    }
    let demands = pendingRequests.compactMap { request -> ConsumerDemandRange? in
      guard !request.isCancelled, !request.isFinished else { return nil }
      guard let dataRequest = request.dataRequest else {
        return ConsumerDemandRange(
          start: 0,
          end: Self.initialProbeBytes,
          priority: .high,
          isValidation: false
        )
      }
      return makeBoundedDemand(for: dataRequest)
    }
    coordinator.updateConsumerDemand(
      consumerId: consumerId,
      cacheKey: cacheKey,
      generation: lease.generation,
      demands: demands,
      needsCrossSessionValidation: needsCrossSessionValidation
    )
  }

  private func makeBoundedDemand(
    for dataRequest: AVAssetResourceLoadingDataRequest
  ) -> ConsumerDemandRange? {
    Self.computeBoundedDemand(
      currentOffset: dataRequest.currentOffset,
      requestedOffset: dataRequest.requestedOffset,
      requestedLength: Int64(dataRequest.requestedLength),
      requestsAllToEnd: dataRequest.requestsAllDataToEndOfResource,
      knownContentLength: meta.contentLength,
      cachedRanges: meta.ranges
    )
  }

  private var hasKnownHeaderMetadata: Bool {
    !needsCrossSessionValidation
      && (meta.contentLength > 0 || meta.acceptRanges || meta.complete || streamEOF || !meta.ranges.isEmpty)
  }

  private func fulfillDataRequest(
    dataRequest: AVAssetResourceLoadingDataRequest,
    maxBudget: Int
  ) -> (finished: Bool, bytesFed: Int, hasMoreCachedData: Bool) {
    let total = meta.contentLength
    let requestedEnd: Int64
    if dataRequest.requestsAllDataToEndOfResource {
      requestedEnd = total > 0 ? total : Int64.max
    } else {
      let safeOffset = max(Int64(0), dataRequest.requestedOffset)
      let safeLength = max(Int64(0), Int64(dataRequest.requestedLength))
      let nominalEnd = safeOffset.saturatingAdd(safeLength)
      requestedEnd = total > 0 ? min(total, nominalEnd) : nominalEnd
    }

    var fedTotal = 0
    while fedTotal < maxBudget {
      let currentOffset = dataRequest.currentOffset
      guard currentOffset >= 0 else {
        return (false, fedTotal, false)
      }
      if total > 0 && currentOffset >= total {
        return (true, fedTotal, false)
      }
      if !dataRequest.requestsAllDataToEndOfResource && currentOffset >= requestedEnd {
        return (true, fedTotal, false)
      }

      let bytesLeftInRequest =
        requestedEnd == Int64.max
        ? Int64(Self.responseChunkBytes)
        : max(Int64(0), requestedEnd - currentOffset)
      let remainingBudget = maxBudget - fedTotal
      let maxRead = Int(
        min(
          Int64(Self.responseChunkBytes),
          min(Int64(remainingBudget), max(0, bytesLeftInRequest))
        )
      )
      guard maxRead > 0 else {
        return (currentOffset >= requestedEnd, fedTotal, false)
      }

      guard
        let chunk = cache.readAvailableData(
          for: cacheKey,
          policy: policy,
          from: currentOffset,
          maxLength: maxRead
        ),
        !chunk.isEmpty
      else {
        if streamEOF && coordinator.activeTaskCount(for: cacheKey) == 0 {
          return (true, fedTotal, false)
        }
        return (false, fedTotal, false)
      }

      dataRequest.respond(with: chunk)
      fedTotal += chunk.count
    }

    let nextOffset = dataRequest.currentOffset
    if total > 0 && nextOffset >= total {
      return (true, fedTotal, false)
    }
    if !dataRequest.requestsAllDataToEndOfResource && nextOffset >= requestedEnd {
      return (true, fedTotal, false)
    }
    let hasMore = cache.readAvailableData(
      for: cacheKey,
      policy: policy,
      from: nextOffset,
      maxLength: 1
    ) != nil
    return (false, fedTotal, hasMore)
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
    onFatalError(structured)
  }

  // MARK: - 静态策略、RFC 9110 解析与安全工具

  static func shouldRejectUnsatisfiableNonRangeSeek(
    mode: StreamingCacheMode,
    acceptRanges: Bool,
    currentOffset: Int64,
    ranges: [PlayerByteRange],
    maxReceivedEnd: Int64,
    hasMoreCachedData: Bool
  ) -> Bool {
    guard mode == .nonRangeSequentialStreaming, !acceptRanges, !hasMoreCachedData else {
      return false
    }
    let highWater = max(ranges.map(\.end).max() ?? 0, maxReceivedEnd)
    return currentOffset < highWater
  }

  /// 计算有界 HTTP Range 窗口（绝不发出 `bytes=<offset>-` 无上界请求）。
  static func computeBoundedDemand(
    currentOffset: Int64,
    requestedOffset: Int64,
    requestedLength: Int64,
    requestsAllToEnd: Bool,
    knownContentLength: Int64,
    cachedRanges: [PlayerByteRange]
  ) -> ConsumerDemandRange? {
    guard currentOffset >= 0 else { return nil }
    if knownContentLength > 0 && currentOffset >= knownContentLength {
      return nil
    }

    let isHeadProbe = knownContentLength <= 0 && currentOffset == 0
    let isTailProbe =
      knownContentLength > 0
      && currentOffset >= max(0, knownContentLength - tailProbeThresholdBytes)
      && !requestsAllToEnd
    let nominalEnd = max(Int64(0), requestedOffset).saturatingAdd(max(0, requestedLength))
    let remainingInRequest = max(0, nominalEnd - currentOffset)
    let isSmallProbe = !requestsAllToEnd && remainingInRequest <= initialProbeBytes

    let windowLength: Int64
    if isHeadProbe {
      windowLength = initialProbeBytes
    } else if !requestsAllToEnd {
      windowLength = min(max(remainingInRequest, initialProbeBytes), sequentialWindowBytes)
    } else {
      windowLength = sequentialWindowBytes
    }

    var endExclusive = currentOffset.saturatingAdd(windowLength)
    if knownContentLength > 0 {
      endExclusive = min(endExclusive, knownContentLength)
    }
    // 跳过紧邻后续已缓存片段，避免重复拉取（例如顺序播接近已预取尾部 `moov`）
    if let nextCached = cachedRanges.first(where: { $0.start > currentOffset && $0.start < endExclusive }) {
      endExclusive = nextCached.start
    }
    guard endExclusive > currentOffset else { return nil }

    let priority: StreamingRequestPriority =
      (isHeadProbe || isTailProbe || isSmallProbe) ? .high : .normal
    return ConsumerDemandRange(
      start: currentOffset,
      end: endExclusive,
      priority: priority,
      isValidation: false
    )
  }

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

  static func normalizedPort(for url: URL) -> Int? {
    if let explicit = url.port { return explicit }
    switch url.scheme?.lowercased() {
    case "https":
      return 443
    case "http":
      return 80
    default:
      return nil
    }
  }

  static func shouldRejectInsecureDowngrade(
    initialURL: URL,
    targetURL: URL,
    headers: [String: String]
  ) -> Bool {
    let initialScheme = initialURL.scheme?.lowercased() ?? ""
    let targetScheme = targetURL.scheme?.lowercased() ?? ""
    guard initialScheme == "https", targetScheme == "http" else { return false }
    return headers.keys.contains { key in
      let lower = key.lowercased()
      return lower == "cookie" || lower == "authorization"
    }
  }

  /// 跨非受信源重定向时仅允许透传的安全 HTTP 请求头白名单（小写）。
  static let safeCrossOriginRedirectHeaders: Set<String> = [
    "accept",
    "accept-language",
    "user-agent",
    "range",
    "if-range",
    "if-match",
    "if-none-match",
    "cache-control",
    "pragma",
  ]

  /// 按跨源重定向安全白名单过滤请求头，剥离包括 Cookie/Authorization/Referer 及任意自定义鉴权头在内的一切非白名单字段。
  static func filterSafeRedirectHeaders(_ headers: [String: String]) -> [String: String] {
    var filtered: [String: String] = [:]
    for (key, value) in headers {
      if safeCrossOriginRedirectHeaders.contains(key.lowercased()) {
        filtered[key] = value
      }
    }
    return filtered
  }

  static func shouldKeepSensitiveHeaders(
    initialURL: URL,
    targetURL: URL,
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String] = []
  ) -> Bool {
    guard let initialScheme = initialURL.scheme?.lowercased(),
      let targetScheme = targetURL.scheme?.lowercased(),
      let initialHost = initialURL.host?.lowercased(), !initialHost.isEmpty,
      let targetHost = targetURL.host?.lowercased(), !targetHost.isEmpty,
      let initialPort = normalizedPort(for: initialURL),
      let targetPort = normalizedPort(for: targetURL)
    else {
      return false
    }

    // 禁止 HTTPS -> HTTP 降级以及跨 scheme / 跨端口继承敏感头
    if initialScheme == "https" && targetScheme != "https" {
      return false
    }
    if initialScheme != targetScheme || initialPort != targetPort {
      return false
    }

    if initialHost == targetHost {
      return true
    }
    guard !allowedCredentialDomains.isEmpty || !allowedCredentialExactHosts.isEmpty else {
      return false
    }
    return matchesAllowedTarget(
      host: initialHost,
      scheme: initialScheme,
      port: initialPort,
      domainSuffixes: allowedCredentialDomains,
      exactHosts: allowedCredentialExactHosts
    )
      && matchesAllowedTarget(
        host: targetHost,
        scheme: targetScheme,
        port: targetPort,
        domainSuffixes: allowedCredentialDomains,
        exactHosts: allowedCredentialExactHosts
      )
  }

  static func shouldKeepSensitiveHeaders(
    initialHost: String,
    targetHost: String,
    allowedCredentialDomains: [String],
    allowedCredentialExactHosts: [String] = []
  ) -> Bool {
    guard let initialURL = URL(string: "https://\(initialHost)"),
      let targetURL = URL(string: "https://\(targetHost)")
    else {
      return false
    }
    return shouldKeepSensitiveHeaders(
      initialURL: initialURL,
      targetURL: targetURL,
      allowedCredentialDomains: allowedCredentialDomains,
      allowedCredentialExactHosts: allowedCredentialExactHosts
    )
  }

  private static func matchesAllowedTarget(
    host: String,
    scheme: String,
    port: Int,
    domainSuffixes: [String],
    exactHosts: [String]
  ) -> Bool {
    for entry in exactHosts {
      let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !trimmed.isEmpty else { continue }
      if trimmed.contains("://"), let entryURL = URL(string: trimmed) {
        if entryURL.host?.lowercased() == host
          && entryURL.scheme?.lowercased() == scheme
          && normalizedPort(for: entryURL) == port
        {
          return true
        }
      } else if trimmed.contains(":") {
        let parts = trimmed.split(separator: ":", maxSplits: 1)
        if parts.count == 2,
          let entryPort = Int(parts[1]),
          String(parts[0]) == host,
          entryPort == port
        {
          return true
        }
      } else if trimmed == host {
        return true
      }
    }

    return domainSuffixes.contains { domain in
      host == domain || host.hasSuffix(".\(domain)")
    }
  }

  static func parseContentRange(
    _ header: String?
  ) -> (start: Int64, end: Int64, endExclusive: Int64, total: Int64?)? {
    guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines),
      raw.lowercased().hasPrefix("bytes ")
    else {
      return nil
    }
    let body = raw.dropFirst(6).trimmingCharacters(in: .whitespaces)
    let slashParts = body.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    guard slashParts.count == 2 else { return nil }
    let rangePart = String(slashParts[0])
    let totalPart = String(slashParts[1])
    guard !rangePart.isEmpty, !totalPart.isEmpty else { return nil }

    let rangeParts = rangePart.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    guard rangeParts.count == 2 else { return nil }
    let startStr = String(rangeParts[0])
    let endStr = String(rangeParts[1])
    guard startStr.allSatisfy(\.isASCII) && startStr.allSatisfy(\.isNumber) && !startStr.isEmpty,
      endStr.allSatisfy(\.isASCII) && endStr.allSatisfy(\.isNumber) && !endStr.isEmpty,
      let start = Int64(startStr),
      let end = Int64(endStr),
      start >= 0,
      end >= start
    else {
      return nil
    }

    let total: Int64?
    if totalPart == "*" {
      total = nil
    } else {
      guard totalPart.allSatisfy(\.isASCII) && totalPart.allSatisfy(\.isNumber) && !totalPart.isEmpty,
        let parsedTotal = Int64(totalPart),
        parsedTotal > 0,
        end < parsedTotal
      else {
        return nil
      }
      total = parsedTotal
    }

    let (endExclusive, endExclusiveOverflow) = end.addingReportingOverflow(1)
    guard !endExclusiveOverflow else { return nil }
    let (length, lengthOverflow) = endExclusive.subtractingReportingOverflow(start)
    guard !lengthOverflow, length > 0 else { return nil }

    return (start, end, endExclusive, total)
  }

  /// RFC 9110 严格校验 206 `Content-Range`：要求 `start == expectedStart`、无整数溢出且满足边界约束。
  static func validate206ContentRange(
    _ header: String?,
    expectedStart: Int64
  ) -> Validated206Range? {
    guard expectedStart >= 0, let parsed = parseContentRange(header),
      parsed.start == expectedStart
    else {
      return nil
    }
    return Validated206Range(
      start: parsed.start,
      end: parsed.end,
      endExclusive: parsed.endExclusive,
      total: parsed.total
    )
  }

  /// 解析 416 `Content-Range: bytes */<N>`，返回合法正整数 `N`；`bytes */*` 或非法值返回 `nil`。
  static func parse416ContentRange(_ header: String?) -> Int64? {
    guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines),
      raw.lowercased().hasPrefix("bytes ")
    else {
      return nil
    }
    let body = raw.dropFirst(6).trimmingCharacters(in: .whitespaces)
    let slashParts = body.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    guard slashParts.count == 2, slashParts[0] == "*" else {
      return nil
    }
    let totalStr = String(slashParts[1])
    guard !totalStr.isEmpty,
      totalStr != "*",
      totalStr.allSatisfy(\.isASCII) && totalStr.allSatisfy(\.isNumber),
      let total = Int64(totalStr),
      total > 0
    else {
      return nil
    }
    return total
  }

  static func mapHTTPStatusError(_ status: Int) -> PlayerStructuredError {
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

private extension Int64 {
  func saturatingAdd(_ other: Int64) -> Int64 {
    let (value, overflow) = addingReportingOverflow(other)
    return overflow ? Int64.max : value
  }
}
