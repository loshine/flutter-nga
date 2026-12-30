import Darwin
import Foundation
import UniformTypeIdentifiers
import os

#if DEBUG
  private let fngaPlayerOSLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "io.github.loshine.flutterNga",
    category: "FngaPlayer"
  )
#endif

@inline(__always)
func fngaPlayerLog(_ message: @autoclosure () -> String) {
  #if DEBUG
    let text = message()
    print("[FngaPlayer] \(text)")
    fngaPlayerOSLogger.notice("\(text, privacy: .public)")
  #endif
}

func fngaPlayerShortKey(_ key: String?) -> String {
  guard let key, !key.isEmpty else { return "-" }
  return String(key.prefix(8))
}

func fngaPlayerSanitizeURL(_ url: URL) -> String {
  let scheme = url.scheme ?? "unknown"
  let host = url.host ?? "unknown"
  return "\(scheme)://\(host)\(url.path)"
}

/// 音视频共享缓存策略，严格隔离内存预算与单文件磁盘准入上限。
enum PlayerCachePolicy: String, Codable, Sendable, Equatable, Hashable {
  case audio
  case video

  static let sharedMaxDiskBytes: Int64 = 512 * 1024 * 1024
  static let audioMaxSingleFileBytes: Int64 = 64 * 1024 * 1024
  static let videoMaxSingleFileBytes: Int64 = 100 * 1024 * 1024
  static let audioMaxMemoryBytes: Int = 16 * 1024 * 1024
  static let audioMaxMemoryEntryBytes: Int = 4 * 1024 * 1024
  static let sharedMaxActiveChunkBytes: Int = 4 * 1024 * 1024

  var allowsMemoryCache: Bool {
    switch self {
    case .audio:
      return true
    case .video:
      return false
    }
  }
}

/// Darwin 边下边播的显式三种流式运行模式。
enum StreamingCacheMode: String, Equatable, Sendable {
  /// 总长 <= 策略上限且磁盘可写：写入 `.part` + 4 MiB 热分片，转正后可读完整文件。
  case persistentChunkCache
  /// 资源 > 上限或磁盘写失败，且服务端支持 Range：不写 `.part`，由有界内存缓冲回喂并在淘汰后自动补拉。
  case nonCachedRangeStreaming
  /// 服务端不支持 Range（如 Range>0 返回 200）：顺序消费并在有界前瞻窗口内背压控制。
  case nonRangeSequentialStreaming
}

/// 共享缓存消费租约：通过锁保护实现幂等 `releaseOnce()`，防止重复释放消耗其他实例计数。
final class CacheLease: @unchecked Sendable {
  let leaseId: UUID
  let cacheKey: String
  let generation: Int64
  let policy: PlayerCachePolicy

  private let lock = NSLock()
  private var released = false
  private weak var store: PlayerCacheStore?

  init(
    leaseId: UUID = UUID(),
    cacheKey: String,
    generation: Int64,
    policy: PlayerCachePolicy,
    store: PlayerCacheStore
  ) {
    self.leaseId = leaseId
    self.cacheKey = cacheKey
    self.generation = generation
    self.policy = policy
    self.store = store
  }

  var isReleased: Bool {
    lock.lock()
    defer { lock.unlock() }
    return released
  }

  func releaseOnce() {
    lock.lock()
    if released {
      lock.unlock()
      return
    }
    released = true
    let targetStore = store
    store = nil
    lock.unlock()
    targetStore?.releaseLease(self)
  }

  /// 在 `PlayerCacheStore.queue` 内部用于原子换发新世代租约，避免外层重复回调。
  fileprivate func markReleasedForRenewal() {
    lock.lock()
    released = true
    store = nil
    lock.unlock()
  }

  deinit {
    releaseOnce()
  }
}

/// 半开字节区间 `[start, end)`，用于追踪磁盘 `.part` 的已落盘有效范围。
struct PlayerByteRange: Codable, Equatable {
  var start: Int64
  var end: Int64

  var length: Int64 { max(0, end - start) }

  static func merge(_ input: [PlayerByteRange]) -> [PlayerByteRange] {
    let valid = input.filter { $0.end > $0.start }.sorted {
      if $0.start != $1.start { return $0.start < $1.start }
      return $0.end < $1.end
    }
    guard !valid.isEmpty else { return [] }
    var merged: [PlayerByteRange] = [valid[0]]
    for range in valid.dropFirst() {
      let lastIndex = merged.count - 1
      if range.start <= merged[lastIndex].end {
        if range.end > merged[lastIndex].end {
          merged[lastIndex].end = range.end
        }
      } else {
        merged.append(range)
      }
    }
    return merged
  }

  static func firstCoveredLength(in ranges: [PlayerByteRange], from offset: Int64) -> Int64 {
    for range in ranges {
      if offset < range.start { return 0 }
      if offset >= range.start && offset < range.end {
        return range.end - offset
      }
    }
    return 0
  }

  static func totalCoveredBytes(in ranges: [PlayerByteRange]) -> Int64 {
    ranges.reduce(0) { $0 + $1.length }
  }
}

/// 播放器缓存元数据（每资源旁路 `.meta` JSON，自包含于 `Caches/player_cache/v1/`）。
struct PlayerCacheMeta: Codable, Equatable {
  var schema: Int = 1
  var contentLength: Int64 = -1
  var mimeType: String?
  var uti: String
  var fileExtension: String
  var acceptRanges: Bool = false
  var etag: String?
  var complete: Bool = false
  var ranges: [PlayerByteRange] = []
  var lastAccessMs: Int64 = 0

  var hasStrongETag: Bool {
    Self.isStrongETag(etag)
  }

  static func isStrongETag(_ raw: String?) -> Bool {
    guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
      return false
    }
    return !value.hasPrefix("W/") && !value.hasPrefix("w/")
  }
}

/// 统一按字节上限淘汰的轻量内存 LRU 容器，供音频 L1 完整缓存与活跃流分片缓冲共用。
private struct ByteBoundedLRU<Key: Hashable, Value> {
  private(set) var entries: [Key: Value] = [:]
  private var order: [Key] = []
  private(set) var totalBytes: Int = 0
  let maxBytes: Int
  private let byteCount: (Value) -> Int

  init(maxBytes: Int, byteCount: @escaping (Value) -> Int) {
    self.maxBytes = maxBytes
    self.byteCount = byteCount
  }

  subscript(key: Key) -> Value? {
    entries[key]
  }

  mutating func touch(_ key: Key) {
    guard entries[key] != nil else { return }
    if order.last == key { return }
    order.removeAll { $0 == key }
    order.append(key)
  }

  mutating func set(_ value: Value, forKey key: Key, keepInserted: Bool) {
    if let old = entries[key] {
      totalBytes -= byteCount(old)
      if order.last != key {
        order.removeAll { $0 == key }
        order.append(key)
      }
    } else {
      order.append(key)
    }
    entries[key] = value
    totalBytes += byteCount(value)
    evictIfNeeded(keepKey: keepInserted ? key : nil)
  }

  mutating func removeAll(where shouldRemove: (Key) -> Bool) {
    order.removeAll { key in
      guard shouldRemove(key) else { return false }
      if let removed = entries.removeValue(forKey: key) {
        totalBytes -= byteCount(removed)
      }
      return true
    }
  }

  mutating func removeAll() {
    entries.removeAll()
    order.removeAll()
    totalBytes = 0
  }

  fileprivate mutating func evictIfNeeded(keepKey: Key?) {
    while totalBytes > maxBytes, !order.isEmpty {
      let oldest = order.removeFirst()
      if let keepKey, oldest == keepKey {
        order.append(oldest)
        break
      }
      if let removed = entries.removeValue(forKey: oldest) {
        totalBytes -= byteCount(removed)
      }
    }
  }
}

private struct ActiveChunk {
  var startOffsetInBlock: Int
  var data: Data

  var endOffsetInBlock: Int { startOffsetInBlock + data.count }
}

private extension ByteBoundedLRU where Value == ActiveChunk {
  /// 写入块内任意偏移的分片：顺序追加时就地 append（零 CoW 整块拷贝），非对齐偏移也可直接驻留内存。
  mutating func writeSlice(
    _ slice: Data.SubSequence,
    at inBlockOffset: Int,
    forKey key: Key
  ) {
    if let existing = entries[key] {
      if existing.endOffsetInBlock == inBlockOffset {
        entries[key]?.data.append(slice)
        totalBytes += slice.count
        touch(key)
        evictIfNeeded(keepKey: nil)
        return
      }
      if inBlockOffset >= existing.startOffsetInBlock,
        inBlockOffset + slice.count <= existing.endOffsetInBlock
      {
        touch(key)
        return
      }
    }
    set(
      ActiveChunk(startOffsetInBlock: inBlockOffset, data: Data(slice)),
      forKey: key,
      keepInserted: false
    )
  }
}

struct PlayerCompleteCacheHit {
  let memoryData: Data?
  let fileURL: URL?
  let meta: PlayerCacheMeta
}

struct PlayerCacheSessionUpdateResult {
  let meta: PlayerCacheMeta
  let generation: Int64
  let mode: StreamingCacheMode
  let didBumpGeneration: Bool
}

struct PlayerCacheWriteResult {
  let meta: PlayerCacheMeta
  let mode: StreamingCacheMode
}

/// iOS / macOS 音视频共享的分级缓存存储：
/// - 共享磁盘目录 `Caches/player_cache/v1/`，总磁盘上限 512 MiB；
/// - `.audio`：单文件上限 64 MiB，启用 L1 整文件内存缓存（16 MiB / 单条 4 MiB）；
/// - `.video`：单文件上限 100 MiB，完全绕过 L1 整文件内存缓存（预算为 0）；
/// - 活跃热分片池（4 MiB，64 KiB 块）仅作可丢弃加速层，由音视频共享；
/// - 同一 `cacheKey` 共享单一 `StreamingCacheContext` 与 `CacheLease` 集合，并通过 `generation` 隔离世代写盘。
final class PlayerCacheStore: @unchecked Sendable {
  static let shared = PlayerCacheStore()

  static let defaultMaxDiskBytes: Int64 = PlayerCachePolicy.sharedMaxDiskBytes
  static let defaultMaxSingleFileBytes: Int64 = PlayerCachePolicy.audioMaxSingleFileBytes
  static let defaultVideoMaxSingleFileBytes: Int64 = PlayerCachePolicy.videoMaxSingleFileBytes
  static let defaultMaxMemoryBytes: Int = PlayerCachePolicy.audioMaxMemoryBytes
  static let defaultMaxMemoryEntryBytes: Int = PlayerCachePolicy.audioMaxMemoryEntryBytes
  static let defaultMaxActiveChunkBytes: Int = PlayerCachePolicy.sharedMaxActiveChunkBytes

  private struct MemoryEntry {
    let data: Data
    let meta: PlayerCacheMeta
  }

  private struct ChunkKey: Hashable {
    let cacheKey: String
    let blockIndex: Int64
  }

  private final class StreamingCacheContext {
    var leases: [UUID: PlayerCachePolicy] = [:]
    var generation: Int64 = 1
    var meta: PlayerCacheMeta
    var writeHandle: FileHandle?
    var diskWriteIncomplete: Bool = false
    var hasServerRangeDecision: Bool = false
    var mode: StreamingCacheMode = .persistentChunkCache
    var maxReceivedEnd: Int64 = 0
    var lastMetaFlushMs: Int64 = 0
    var sessionPrepared: Bool = false

    init(meta: PlayerCacheMeta) {
      self.meta = meta
    }

    var effectivePolicy: PlayerCachePolicy {
      if leases.values.contains(.video) {
        return .video
      }
      return .audio
    }
  }

  private let chunkBlockSize: Int64 = 64 * 1024

  let rootDirectory: URL
  let maxDiskBytes: Int64
  let maxAudioSingleFileBytes: Int64
  let maxVideoSingleFileBytes: Int64
  let maxMemoryBytes: Int
  let maxMemoryEntryBytes: Int
  let maxActiveChunkBytes: Int

  private let queue = DispatchQueue(label: "io.github.loshine.flutternga.player.cache")
  private let fileManager = FileManager.default
  private let jsonEncoder = JSONEncoder()
  private let jsonDecoder = JSONDecoder()

  private var memoryCache: ByteBoundedLRU<String, MemoryEntry>
  private var activeChunkCache: ByteBoundedLRU<ChunkKey, ActiveChunk>
  private var contextsByKey: [String: StreamingCacheContext] = [:]
  private var uncompactedDiskWriteBytes: Int64 = 0
  private var trackedDiskBytes: Int64?
  private var isAsyncEvictionScheduled = false
  private var evictionStalledOnPinnedLeases = false

  init(
    directory: URL? = nil,
    maxDiskBytes: Int64 = PlayerCacheStore.defaultMaxDiskBytes,
    maxSingleFileBytes: Int64 = PlayerCacheStore.defaultMaxSingleFileBytes,
    maxVideoSingleFileBytes: Int64? = nil,
    maxMemoryBytes: Int = PlayerCacheStore.defaultMaxMemoryBytes,
    maxMemoryEntryBytes: Int = PlayerCacheStore.defaultMaxMemoryEntryBytes,
    maxActiveChunkBytes: Int = PlayerCacheStore.defaultMaxActiveChunkBytes
  ) {
    if let directory {
      self.rootDirectory = directory
    } else {
      let caches =
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      self.rootDirectory = caches
        .appendingPathComponent("player_cache", isDirectory: true)
        .appendingPathComponent("v1", isDirectory: true)
    }
    self.maxDiskBytes = maxDiskBytes
    self.maxAudioSingleFileBytes = maxSingleFileBytes
    self.maxVideoSingleFileBytes = maxVideoSingleFileBytes ?? PlayerCacheStore.defaultVideoMaxSingleFileBytes
    self.maxMemoryBytes = maxMemoryBytes
    self.maxMemoryEntryBytes = maxMemoryEntryBytes
    self.maxActiveChunkBytes = maxActiveChunkBytes
    self.memoryCache = ByteBoundedLRU(maxBytes: maxMemoryBytes) { $0.data.count }
    self.activeChunkCache = ByteBoundedLRU(maxBytes: maxActiveChunkBytes) { $0.data.count }
  }

  func maxSingleFileBytes(for policy: PlayerCachePolicy) -> Int64 {
    switch policy {
    case .audio:
      return maxAudioSingleFileBytes
    case .video:
      return maxVideoSingleFileBytes
    }
  }

  // MARK: - UTI 与安全扩展名推导

  static func sanitizeExtension(_ raw: String?) -> String {
    let trimmed = (raw ?? "")
      .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
      .lowercased()
    let allowed = trimmed.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    guard !allowed.isEmpty, allowed.count <= 8 else { return "media" }
    return allowed
  }

  static func resolveUTI(mimeType: String?, fileExtension: String?) -> String {
    if let mime = mimeType?.split(separator: ";").first?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased(),
      !mime.isEmpty,
      mime != "application/octet-stream",
      mime != "binary/octet-stream"
    {
      if let utType = UTType(mimeType: mime),
        utType.conforms(to: .audio) || utType.conforms(to: .audiovisualContent)
      {
        return utType.identifier
      }
      switch mime {
      case "audio/mpeg", "audio/mp3":
        return UTType.mp3.identifier
      case "audio/mp4", "audio/x-m4a", "audio/m4a":
        return UTType.mpeg4Audio.identifier
      case "video/mp4":
        return UTType.mpeg4Movie.identifier
      case "video/quicktime":
        return UTType.quickTimeMovie.identifier
      case "audio/wav", "audio/x-wav":
        return UTType.wav.identifier
      case "audio/aac", "audio/aacp":
        if let aac = UTType(filenameExtension: "aac") { return aac.identifier }
      case "audio/flac", "audio/x-flac":
        if let flac = UTType(filenameExtension: "flac") { return flac.identifier }
      default:
        break
      }
    }

    let ext = sanitizeExtension(fileExtension)
    if ext != "media", let utType = UTType(filenameExtension: ext) {
      return utType.identifier
    }
    return UTType.audiovisualContent.identifier
  }

  // MARK: - CacheLease 生命周期管理

  func acquireLease(for key: String, policy: PlayerCachePolicy) -> CacheLease {
    queue.sync {
      acquireLeaseLocked(for: key, policy: policy)
    }
  }

  func renewLease(_ oldLease: CacheLease) -> CacheLease {
    queue.sync {
      let context = contextOrCreateLocked(
        for: oldLease.cacheKey,
        preferredExtension: nil,
        preferredMimeType: nil
      )
      context.leases.removeValue(forKey: oldLease.leaseId)
      oldLease.markReleasedForRenewal()
      let newLease = CacheLease(
        cacheKey: oldLease.cacheKey,
        generation: context.generation,
        policy: oldLease.policy,
        store: self
      )
      context.leases[newLease.leaseId] = oldLease.policy
      return newLease
    }
  }

  func activeLeaseCount(for key: String) -> Int {
    queue.sync {
      contextsByKey[key]?.leases.count ?? 0
    }
  }

  func currentGeneration(for key: String) -> Int64? {
    queue.sync {
      contextsByKey[key]?.generation
    }
  }

  func currentMode(for key: String) -> StreamingCacheMode? {
    queue.sync {
      contextsByKey[key]?.mode
    }
  }

  func activeMemoryCacheBytes() -> Int {
    queue.sync {
      memoryCache.totalBytes
    }
  }

  func activeChunkCacheBytes() -> Int {
    queue.sync {
      activeChunkCache.totalBytes
    }
  }

  fileprivate func releaseLease(_ lease: CacheLease) {
    queue.sync {
      let key = lease.cacheKey
      guard let context = contextsByKey[key] else { return }
      context.leases.removeValue(forKey: lease.leaseId)
      guard context.leases.isEmpty else { return }

      contextsByKey.removeValue(forKey: key)
      closeWriteHandleLocked(in: context)
      activeChunkCache.removeAll { $0.cacheKey == key }

      var retainedDiskData = false
      if context.meta.complete {
        retainedDiskData = true
        removeTrackedFileLocked(at: partFileURL(for: key))
      } else {
        if context.diskWriteIncomplete || !context.meta.hasStrongETag || context.meta.ranges.isEmpty {
          let covered = PlayerByteRange.totalCoveredBytes(in: context.meta.ranges)
          removeKeyFilesLocked(key: key, coveredBytesHint: covered > 0 ? covered : nil)
        } else {
          retainedDiskData = true
          writeMetaAtomicallyLocked(context.meta, for: key)
        }
      }

      // 最后一个活跃租约释放后，若保留了可淘汰磁盘文件（或仍有待检查预算）且磁盘总占用可能超限，异步安排淘汰检查，
      // 避免多路并发期间因受租约保护未能及时淘汰而长期停留在 512 MiB 上限之上；
      // 若本次未写入/保留任何字节且当前跟踪占用已在预算内，则跳过无效目录扫描。
      if retainedDiskData {
        evictionStalledOnPinnedLeases = false
        if shouldCheckDiskEvictionLocked() {
          scheduleAsyncDiskEvictionCheckLocked()
        }
      } else if let tracked = trackedDiskBytes {
        if !exceedsDiskBudgetLocked(tracked, reserved: activeInFlightWriteReservationBytesLocked()) {
          evictionStalledOnPinnedLeases = false
        } else if !evictionStalledOnPinnedLeases {
          scheduleAsyncDiskEvictionCheckLocked()
        }
      }
    }
  }

  // MARK: - L1 / L2 完整命中查询

  /// 优先按策略检查 L1 内存完整缓存（仅 `.audio`），其次检查 L2 磁盘完整缓存（`.video` 完全绕过 L1）。
  func lookupComplete(
    for key: String,
    policy: PlayerCachePolicy = .audio
  ) -> PlayerCompleteCacheHit? {
    queue.sync {
      let now = Self.nowMs()
      if policy.allowsMemoryCache, let mem = memoryCache[key] {
        memoryCache.touch(key)
        var updatedMeta = mem.meta
        updatedMeta.lastAccessMs = now
        let completeURL = completeFileURL(for: key, ext: updatedMeta.fileExtension)
        let existingURL = fileManager.fileExists(atPath: completeURL.path) ? completeURL : nil
        fngaPlayerLog(
          "lookupComplete HIT L1_MEMORY policy=\(policy.rawValue) key=\(fngaPlayerShortKey(key)) bytes=\(mem.data.count)"
        )
        return PlayerCompleteCacheHit(memoryData: mem.data, fileURL: existingURL, meta: updatedMeta)
      }

      guard var meta = contextsByKey[key]?.meta ?? readMetaLocked(for: key), meta.complete else {
        return nil
      }
      let fileURL = completeFileURL(for: key, ext: meta.fileExtension)
      guard let fileSize = regularFileSizeLocked(at: fileURL), fileSize > 0 else {
        removeKeyFilesLocked(key: key)
        return nil
      }
      if meta.contentLength > 0 && fileSize != meta.contentLength {
        removeKeyFilesLocked(key: key)
        return nil
      }
      if meta.contentLength <= 0 {
        meta.contentLength = fileSize
      }
      meta.lastAccessMs = now
      contextsByKey[key]?.meta = meta
      writeMetaAtomicallyLocked(meta, for: key)

      if policy.allowsMemoryCache && fileSize <= Int64(maxMemoryEntryBytes) {
        let warmMeta = meta
        DispatchQueue.global(qos: .utility).async { [weak self] in
          guard let data = try? Data(contentsOf: fileURL), Int64(data.count) == fileSize else {
            return
          }
          self?.queue.async { [weak self] in
            guard let self, self.memoryCache[key] == nil else { return }
            self.storeMemoryLocked(data, meta: warmMeta, for: key, policy: policy)
          }
        }
      }

      fngaPlayerLog(
        "lookupComplete HIT L2_DISK_FULL policy=\(policy.rawValue) key=\(fngaPlayerShortKey(key)) bytes=\(fileSize)"
      )
      return PlayerCompleteCacheHit(memoryData: nil, fileURL: fileURL, meta: meta)
    }
  }

  // MARK: - 边下边播共享上下文读写

  @discardableResult
  func preparePartialSession(
    for key: String,
    lease: CacheLease,
    preferredExtension: String?,
    preferredMimeType: String?
  ) -> PlayerCacheMeta? {
    queue.sync {
      guard !lease.isReleased, lease.cacheKey == key else { return nil }
      ensureDirectoryLocked()
      let context = contextOrCreateLocked(
        for: key,
        preferredExtension: preferredExtension,
        preferredMimeType: preferredMimeType
      )
      guard lease.generation == context.generation else { return nil }

      // 第二个消费者接入共享上下文时，严禁重置已在写盘的 writeHandle 或删除已有 `.part`。
      if context.sessionPrepared {
        context.meta.lastAccessMs = Self.nowMs()
        return context.meta
      }

      let safeExt = Self.sanitizeExtension(preferredExtension)
      let defaultUTI = Self.resolveUTI(mimeType: preferredMimeType, fileExtension: safeExt)

      if var existing = readMetaLocked(for: key),
        !existing.complete,
        existing.hasStrongETag,
        fileManager.fileExists(atPath: partFileURL(for: key).path)
      {
        existing.ranges = PlayerByteRange.merge(existing.ranges)
        existing.lastAccessMs = Self.nowMs()
        context.meta = existing
        context.diskWriteIncomplete = false
        context.hasServerRangeDecision = existing.acceptRanges
        context.maxReceivedEnd = existing.ranges.map(\.end).max() ?? 0
        context.mode = resolveModeLocked(
          meta: existing,
          policy: context.effectivePolicy,
          diskWriteIncomplete: false,
          hasServerRangeDecision: context.hasServerRangeDecision
        )
        context.sessionPrepared = true
        return existing
      }

      closeWriteHandleLocked(in: context)
      removeTrackedFileLocked(at: partFileURL(for: key))
      let fresh = PlayerCacheMeta(
        contentLength: -1,
        mimeType: preferredMimeType,
        uti: defaultUTI,
        fileExtension: safeExt,
        acceptRanges: false,
        etag: nil,
        complete: false,
        ranges: [],
        lastAccessMs: Self.nowMs()
      )
      context.meta = fresh
      context.diskWriteIncomplete = false
      context.hasServerRangeDecision = false
      context.maxReceivedEnd = 0
      context.mode = .persistentChunkCache
      context.sessionPrepared = true
      return fresh
    }
  }

  @discardableResult
  func updateSessionMetadata(
    for key: String,
    lease: CacheLease,
    contentLength: Int64?,
    mimeType: String?,
    fileExtension: String?,
    acceptRanges: Bool?,
    etag: String?,
    forceReset: Bool = false
  ) -> PlayerCacheSessionUpdateResult? {
    queue.sync {
      guard !lease.isReleased, lease.cacheKey == key else { return nil }
      ensureDirectoryLocked()
      let context = contextOrCreateLocked(
        for: key,
        preferredExtension: fileExtension,
        preferredMimeType: mimeType
      )
      guard lease.generation == context.generation else { return nil }

      var meta = context.meta
      var shouldBumpGeneration = forceReset

      if let incomingETag = etag?.trimmingCharacters(in: .whitespacesAndNewlines),
        !incomingETag.isEmpty,
        let existingETag = meta.etag?.trimmingCharacters(in: .whitespacesAndNewlines),
        !existingETag.isEmpty,
        existingETag != incomingETag
      {
        shouldBumpGeneration = true
      } else if let incomingLength = contentLength,
        incomingLength > 0,
        meta.contentLength > 0,
        meta.contentLength != incomingLength
      {
        shouldBumpGeneration = true
      }

      if shouldBumpGeneration {
        resetContextForNewGenerationLocked(for: key, context: context, meta: &meta)
      }

      if let incomingLength = contentLength, incomingLength > 0 {
        meta.contentLength = incomingLength
      }
      if let mimeType, !mimeType.isEmpty {
        meta.mimeType = mimeType
      }
      if let fileExtension, !fileExtension.isEmpty {
        let sanitized = Self.sanitizeExtension(fileExtension)
        if sanitized != "media" || meta.fileExtension == "media" {
          meta.fileExtension = sanitized
        }
      }
      meta.uti = Self.resolveUTI(mimeType: meta.mimeType, fileExtension: meta.fileExtension)
      if let acceptRanges {
        context.hasServerRangeDecision = true
        if shouldBumpGeneration {
          meta.acceptRanges = acceptRanges
        } else if acceptRanges == false {
          meta.acceptRanges = false
        } else {
          meta.acceptRanges = meta.acceptRanges || acceptRanges
        }
      }
      if let trimmedETag = etag?.trimmingCharacters(in: .whitespacesAndNewlines),
        !trimmedETag.isEmpty
      {
        meta.etag = trimmedETag
      } else if shouldBumpGeneration {
        meta.etag = nil
      }

      let maxAllowedBytes = maxSingleFileBytes(for: context.effectivePolicy)
      if meta.contentLength > maxAllowedBytes {
        markDiskWriteIncompleteLocked(for: key, context: context, meta: &meta)
      }

      context.mode = resolveModeLocked(
        meta: meta,
        policy: context.effectivePolicy,
        diskWriteIncomplete: context.diskWriteIncomplete,
        hasServerRangeDecision: context.hasServerRangeDecision
      )
      if context.mode == .nonCachedRangeStreaming {
        markDiskWriteIncompleteLocked(for: key, context: context, meta: &meta)
      }

      meta.lastAccessMs = Self.nowMs()
      context.meta = meta
      context.sessionPrepared = true
      writeMetaAtomicallyLocked(meta, for: key)

      if context.mode == .persistentChunkCache && meta.contentLength > 0 {
        evictDiskIfNeededLocked()
      }

      return PlayerCacheSessionUpdateResult(
        meta: meta,
        generation: context.generation,
        mode: context.mode,
        didBumpGeneration: shouldBumpGeneration
      )
    }
  }

  /// 外部检测到世代冲突（如 416 `bytes */N` 与已知总长矛盾）时显式递增世代并清理旧分片，
  /// 原子返回重置后的完整会话状态以避免调用方多轮回读。
  @discardableResult
  func bumpGeneration(
    for key: String,
    expectedGeneration: Int64
  ) -> PlayerCacheSessionUpdateResult? {
    queue.sync {
      guard let context = contextsByKey[key], context.generation == expectedGeneration else {
        return nil
      }
      var meta = context.meta
      resetContextForNewGenerationLocked(for: key, context: context, meta: &meta)
      context.meta = meta
      context.mode = .persistentChunkCache
      writeMetaAtomicallyLocked(meta, for: key)
      return PlayerCacheSessionUpdateResult(
        meta: meta,
        generation: context.generation,
        mode: context.mode,
        didBumpGeneration: true
      )
    }
  }

  private func resetContextForNewGenerationLocked(
    for key: String,
    context: StreamingCacheContext,
    meta: inout PlayerCacheMeta
  ) {
    context.generation += 1
    closeWriteHandleLocked(in: context)
    activeChunkCache.removeAll { $0.cacheKey == key }
    context.diskWriteIncomplete = false
    context.hasServerRangeDecision = false
    context.maxReceivedEnd = 0
    context.lastMetaFlushMs = 0
    let covered = PlayerByteRange.totalCoveredBytes(in: meta.ranges)
    removeTrackedFileLocked(
      at: partFileURL(for: key),
      coveredBytesHint: covered > 0 ? covered : nil
    )
    meta.ranges = []
    meta.complete = false
    meta.contentLength = -1
    meta.etag = nil
    meta.acceptRanges = false
  }

  func maxReceivedEnd(for key: String, lease: CacheLease) -> Int64 {
    queue.sync {
      guard !lease.isReleased,
        lease.cacheKey == key,
        let context = contextsByKey[key],
        lease.generation == context.generation
      else {
        return 0
      }
      return context.maxReceivedEnd
    }
  }

  /// 写入边下边播到达的字节块到 L1 活跃分片缓冲 + L2 磁盘 `.part`（校验 `lease.generation == context.generation`）。
  func writePartialData(
    _ data: Data,
    at offset: Int64,
    for key: String,
    lease: CacheLease
  ) -> PlayerCacheWriteResult? {
    guard !data.isEmpty, offset >= 0 else { return nil }
    return queue.sync {
      guard !lease.isReleased,
        lease.cacheKey == key,
        let context = contextsByKey[key],
        lease.generation == context.generation,
        !context.meta.complete
      else {
        return nil
      }

      var meta = context.meta
      let (endOffset, overflow) = offset.addingReportingOverflow(Int64(data.count))
      guard !overflow else { return nil }

      context.maxReceivedEnd = max(context.maxReceivedEnd, endOffset)
      let maxAllowedBytes = maxSingleFileBytes(for: context.effectivePolicy)
      let allowDisk =
        context.mode != .nonCachedRangeStreaming
        && !context.diskWriteIncomplete
        && (meta.contentLength <= 0 || meta.contentLength <= maxAllowedBytes)
        && endOffset <= maxAllowedBytes

      storeActiveChunksLocked(data: data, at: offset, for: key)

      if allowDisk {
        if let handle = openWriteHandleLocked(for: key, context: context) {
          do {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
            if let lastIndex = meta.ranges.indices.last, meta.ranges[lastIndex].end == offset {
              meta.ranges[lastIndex].end = endOffset
            } else {
              meta.ranges = PlayerByteRange.merge(
                meta.ranges + [PlayerByteRange(start: offset, end: endOffset)]
              )
            }
            let now = Self.nowMs()
            meta.lastAccessMs = now
            if meta.hasStrongETag {
              if now - context.lastMetaFlushMs >= 1000 {
                try handle.synchronize()
                writeMetaAtomicallyLocked(meta, for: key)
                context.lastMetaFlushMs = now
              }
            }
            uncompactedDiskWriteBytes += Int64(data.count)
            if let tracked = trackedDiskBytes {
              trackedDiskBytes = tracked + Int64(data.count)
            }
            let evictionStep = min(Int64(1024 * 1024), max(Int64(1), maxDiskBytes / 4))
            if !evictionStalledOnPinnedLeases && uncompactedDiskWriteBytes >= evictionStep {
              evictDiskIfNeededLocked()
            }
          } catch {
            markDiskWriteIncompleteLocked(for: key, context: context, meta: &meta)
          }
        } else {
          markDiskWriteIncompleteLocked(for: key, context: context, meta: &meta)
        }
      } else {
        markDiskWriteIncompleteLocked(for: key, context: context, meta: &meta)
      }

      context.mode = resolveModeLocked(
        meta: meta,
        policy: context.effectivePolicy,
        diskWriteIncomplete: context.diskWriteIncomplete,
        hasServerRangeDecision: context.hasServerRangeDecision
      )
      context.meta = meta
      return PlayerCacheWriteResult(meta: meta, mode: context.mode)
    }
  }

  /// 轻量检测指定偏移是否存在已缓存字节（仅查内存/元数据区间，不做字节拷贝或文件读取）。
  func hasAvailableData(
    for key: String,
    policy: PlayerCachePolicy = .audio,
    at offset: Int64
  ) -> Bool {
    guard offset >= 0 else { return false }
    return queue.sync {
      if policy.allowsMemoryCache, let mem = memoryCache[key], offset < Int64(mem.data.count) {
        return true
      }
      let blockIndex = offset / chunkBlockSize
      let inBlockOffset = Int(offset % chunkBlockSize)
      if let chunk = activeChunkCache[ChunkKey(cacheKey: key, blockIndex: blockIndex)],
        inBlockOffset >= chunk.startOffsetInBlock,
        inBlockOffset < chunk.endOffsetInBlock
      {
        return true
      }
      guard let context = contextsByKey[key] else { return false }
      return PlayerByteRange.firstCoveredLength(in: context.meta.ranges, from: offset) > 0
    }
  }

  /// 从 L1 内存（仅 `.audio`）或活跃分片池或 L2（`.part` / 完整文件）读取自 `offset` 起的连续可用字节。
  func readAvailableData(
    for key: String,
    policy: PlayerCachePolicy = .audio,
    from offset: Int64,
    maxLength: Int
  ) -> Data? {
    guard offset >= 0, maxLength > 0 else { return nil }
    return queue.sync {
      if policy.allowsMemoryCache, let mem = memoryCache[key] {
        guard offset < Int64(mem.data.count) else { return nil }
        let start = Int(offset)
        let end = min(mem.data.count, start + maxLength)
        return mem.data.subdata(in: start..<end)
      }

      if let chunkData = readActiveChunkLocked(for: key, from: offset, maxLength: maxLength) {
        return chunkData
      }

      guard let context = contextsByKey[key] else { return nil }
      let meta = context.meta
      let covered = PlayerByteRange.firstCoveredLength(in: meta.ranges, from: offset)
      guard covered > 0 else { return nil }

      let toRead = Int(min(covered, Int64(maxLength)))
      if !meta.complete, let writeHandle = context.writeHandle {
        var buffer = Data(count: toRead)
        let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
          guard let baseAddress = rawBuffer.baseAddress else { return -1 }
          return pread(writeHandle.fileDescriptor, baseAddress, toRead, off_t(offset))
        }
        guard bytesRead > 0 else { return nil }
        if bytesRead < toRead {
          buffer.count = bytesRead
        }
        return buffer
      }

      let path = meta.complete
        ? completeFileURL(for: key, ext: meta.fileExtension)
        : partFileURL(for: key)
      guard let readHandle = try? FileHandle(forReadingFrom: path) else { return nil }
      defer { try? readHandle.close() }
      do {
        try readHandle.seek(toOffset: UInt64(offset))
        let data = try readHandle.read(upToCount: toRead)
        return (data?.isEmpty == false) ? data : nil
      } catch {
        return nil
      }
    }
  }

  func currentMeta(for key: String) -> PlayerCacheMeta? {
    queue.sync {
      contextsByKey[key]?.meta ?? memoryCache[key]?.meta ?? readMetaLocked(for: key)
    }
  }

  func cachedRatio(for key: String, policy: PlayerCachePolicy = .audio) -> Double? {
    queue.sync {
      if policy.allowsMemoryCache, memoryCache[key] != nil { return 1.0 }
      guard let meta = contextsByKey[key]?.meta ?? readMetaLocked(for: key) else { return nil }
      return Self.cachedRatio(for: meta)
    }
  }

  static func cachedRatio(for meta: PlayerCacheMeta) -> Double? {
    if meta.complete { return 1.0 }
    guard meta.contentLength > 0 else { return nil }
    let covered = PlayerByteRange.totalCoveredBytes(in: meta.ranges)
    return min(1.0, max(0.0, Double(covered) / Double(meta.contentLength)))
  }

  /// 严格校验 `.part` 覆盖区间与物理字节数；若完整则截断多余尾部并原子转正，仅音频策略预热 L1。
  @discardableResult
  func promoteToCompleteIfReady(
    for key: String,
    lease: CacheLease,
    eofReached: Bool
  ) -> URL? {
    queue.sync {
      guard !lease.isReleased,
        lease.cacheKey == key,
        let context = contextsByKey[key],
        lease.generation == context.generation
      else {
        return nil
      }

      var meta = context.meta
      if meta.complete {
        return completeFileURL(for: key, ext: meta.fileExtension)
      }
      if context.diskWriteIncomplete {
        removeKeyFilesLocked(key: key)
        meta.ranges = []
        context.meta = meta
        return nil
      }

      let maxAllowedBytes = maxSingleFileBytes(for: context.effectivePolicy)
      let merged = PlayerByteRange.merge(meta.ranges)
      meta.ranges = merged
      let maxReceived = context.maxReceivedEnd

      let isCompleteByLength =
        meta.contentLength > 0
        && merged == [PlayerByteRange(start: 0, end: meta.contentLength)]
      let isCompleteByEOF =
        meta.contentLength <= 0
        && eofReached
        && merged.count == 1
        && merged[0].start == 0
        && merged[0].end > 0
        && merged[0].end >= maxReceived
        && merged[0].end <= maxAllowedBytes

      guard isCompleteByLength || isCompleteByEOF else {
        if let handle = context.writeHandle {
          try? handle.synchronize()
        }
        writeMetaAtomicallyLocked(meta, for: key)
        context.meta = meta
        return nil
      }

      let finalLength = meta.contentLength > 0 ? meta.contentLength : merged[0].end
      guard finalLength > 0 && finalLength <= maxAllowedBytes else {
        return nil
      }

      if let handle = context.writeHandle {
        try? handle.synchronize()
      }
      closeWriteHandleLocked(in: context)

      let partURL = partFileURL(for: key)
      guard let partSize = regularFileSizeLocked(at: partURL), partSize >= finalLength else {
        return nil
      }

      if partSize > finalLength {
        guard let truncateHandle = try? FileHandle(forUpdating: partURL) else {
          return nil
        }
        do {
          try truncateHandle.truncate(atOffset: UInt64(finalLength))
          try truncateHandle.synchronize()
          try truncateHandle.close()
        } catch {
          try? truncateHandle.close()
          return nil
        }
      }

      guard let actualSize = regularFileSizeLocked(at: partURL), actualSize == finalLength else {
        return nil
      }

      let finalURL = completeFileURL(for: key, ext: meta.fileExtension)
      do {
        try Self.atomicReplaceItem(at: finalURL, with: partURL, fileManager: fileManager)
      } catch {
        return nil
      }

      meta.contentLength = finalLength
      meta.complete = true
      meta.ranges = [PlayerByteRange(start: 0, end: finalLength)]
      meta.lastAccessMs = Self.nowMs()
      context.meta = meta
      writeMetaAtomicallyLocked(meta, for: key)

      if lease.policy.allowsMemoryCache
        && context.effectivePolicy.allowsMemoryCache
        && finalLength <= Int64(maxMemoryEntryBytes)
      {
        if let assembled = assembleFromActiveChunksLocked(for: key, totalLength: Int(finalLength)) {
          storeMemoryLocked(assembled, meta: meta, for: key, policy: lease.policy)
        } else if let fullData = try? Data(contentsOf: finalURL),
          Int64(fullData.count) == finalLength
        {
          storeMemoryLocked(fullData, meta: meta, for: key, policy: lease.policy)
        }
      }

      evictDiskIfNeededLocked()
      fngaPlayerLog(
        "promoteToComplete policy=\(lease.policy.rawValue) key=\(fngaPlayerShortKey(key)) bytes=\(finalLength)"
      )
      return finalURL
    }
  }

  // MARK: - 缓存治理与无锁阻塞原子导出

  func trimMemory() {
    queue.sync {
      let before = memoryCache.totalBytes + activeChunkCache.totalBytes
      memoryCache.removeAll()
      activeChunkCache.removeAll()
      fngaPlayerLog("trimMemory evicted=\(before)B")
    }
  }

  func cacheSizeBytes() -> Int64 {
    queue.sync {
      guard fileManager.fileExists(atPath: rootDirectory.path) else { return 0 }
      guard let urls = try? fileManager.contentsOfDirectory(
        at: rootDirectory,
        includingPropertiesForKeys: [
          .fileSizeKey,
          .fileAllocatedSizeKey,
          .totalFileAllocatedSizeKey,
          .isRegularFileKey,
        ],
        options: [.skipsHiddenFiles]
      ) else {
        return 0
      }
      var metaCache: [String: PlayerCacheMeta] = [:]
      var total: Int64 = 0
      for url in urls {
        total += diskUsageBytesLocked(for: url, metaByKey: &metaCache)
      }
      return total
    }
  }

  func clearCache() {
    queue.sync {
      let keepKeys = activeLeaseKeysLocked()
      memoryCache.removeAll { !keepKeys.contains($0) }
      activeChunkCache.removeAll { !keepKeys.contains($0.cacheKey) }

      guard fileManager.fileExists(atPath: rootDirectory.path),
        let urls = try? fileManager.contentsOfDirectory(
          at: rootDirectory,
          includingPropertiesForKeys: nil
        )
      else {
        return
      }

      for url in urls {
        let baseKey = Self.cacheKey(from: url)
        if !baseKey.isEmpty && keepKeys.contains(baseKey) { continue }
        try? fileManager.removeItem(at: url)
      }
      trackedDiskBytes = keepKeys.isEmpty ? 0 : nil
      evictionStalledOnPinnedLeases = false
    }
  }

  /// 锁外执行文件拷贝的原子导出：
  /// 1. 仅在 `queue.sync` 内申请临时 `CacheLease` 并校验完整缓存长度；
  /// 2. 释放全局锁后拷贝至唯一临时文件 `.<name>.<uuid>.export.tmp`；
  /// 3. 校验写出字节数等于预期总长并使用 `replaceItemAt` 原子替换（失败保留原目标文件）；
  /// 4. 最终幂等释放临时 `CacheLease`。
  func exportCachedFile(for key: String, to destURL: URL) -> Bool {
    let parentDir = destURL.deletingLastPathComponent()
    try? fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

    enum ExportPlan {
      case memory(Data, Int64, CacheLease)
      case disk(URL, Int64, CacheLease)
    }

    let plan: ExportPlan? = queue.sync {
      if let mem = memoryCache[key], !mem.data.isEmpty {
        let expected = mem.meta.contentLength > 0 ? mem.meta.contentLength : Int64(mem.data.count)
        guard Int64(mem.data.count) == expected else { return nil }
        let lease = acquireLeaseLocked(for: key, policy: .audio)
        return .memory(mem.data, expected, lease)
      }

      guard let meta = contextsByKey[key]?.meta ?? readMetaLocked(for: key), meta.complete else {
        fngaPlayerLog("exportCachedFile MISS key=\(fngaPlayerShortKey(key))")
        return nil
      }
      let sourceURL = completeFileURL(for: key, ext: meta.fileExtension)
      guard let actualSize = regularFileSizeLocked(at: sourceURL), actualSize > 0 else {
        fngaPlayerLog("exportCachedFile MISS (missing file) key=\(fngaPlayerShortKey(key))")
        return nil
      }
      if meta.contentLength > 0 && actualSize != meta.contentLength {
        fngaPlayerLog("exportCachedFile MISS (size mismatch) key=\(fngaPlayerShortKey(key))")
        return nil
      }
      let expectedLength = meta.contentLength > 0 ? meta.contentLength : actualSize
      let lease = acquireLeaseLocked(for: key, policy: .video)
      return .disk(sourceURL, expectedLength, lease)
    }

    guard let plan else { return false }

    let tmpURL = parentDir.appendingPathComponent(
      ".\(destURL.lastPathComponent).\(UUID().uuidString).export.tmp"
    )
    let fm = FileManager.default

    switch plan {
    case let .memory(data, expectedLength, lease):
      return exportAtomically(
        key: key,
        tier: "L1_MEMORY",
        destURL: destURL,
        tmpURL: tmpURL,
        expectedLength: expectedLength,
        lease: lease,
        fileManager: fm
      ) {
        try data.write(to: tmpURL, options: .atomic)
      }

    case let .disk(sourceURL, expectedLength, lease):
      return exportAtomically(
        key: key,
        tier: "L2_DISK",
        destURL: destURL,
        tmpURL: tmpURL,
        expectedLength: expectedLength,
        lease: lease,
        fileManager: fm
      ) {
        if fm.fileExists(atPath: tmpURL.path) {
          try fm.removeItem(at: tmpURL)
        }
        try fm.copyItem(at: sourceURL, to: tmpURL)
      }
    }
  }

  private func exportAtomically(
    key: String,
    tier: String,
    destURL: URL,
    tmpURL: URL,
    expectedLength: Int64,
    lease: CacheLease,
    fileManager fm: FileManager,
    writeTemp: () throws -> Void
  ) -> Bool {
    defer { lease.releaseOnce() }
    do {
      try writeTemp()
      guard Self.verifyFileLength(at: tmpURL, expectedLength: expectedLength, fileManager: fm) else {
        try? fm.removeItem(at: tmpURL)
        return false
      }
      try Self.atomicReplaceItem(at: destURL, with: tmpURL, fileManager: fm)
      fngaPlayerLog("exportCachedFile HIT \(tier) key=\(fngaPlayerShortKey(key)) bytes=\(expectedLength)")
      return true
    } catch {
      try? fm.removeItem(at: tmpURL)
      return false
    }
  }

  // MARK: - 内部私有辅助（均在 queue 上执行）

  private func acquireLeaseLocked(for key: String, policy: PlayerCachePolicy) -> CacheLease {
    let context = contextOrCreateLocked(
      for: key,
      preferredExtension: nil,
      preferredMimeType: nil
    )
    let lease = CacheLease(
      cacheKey: key,
      generation: context.generation,
      policy: policy,
      store: self
    )
    context.leases[lease.leaseId] = policy
    return lease
  }

  private func contextOrCreateLocked(
    for key: String,
    preferredExtension: String?,
    preferredMimeType: String?
  ) -> StreamingCacheContext {
    if let existing = contextsByKey[key] {
      return existing
    }
    let meta: PlayerCacheMeta
    if let onDisk = readMetaLocked(for: key) {
      meta = onDisk
    } else {
      let safeExt = Self.sanitizeExtension(preferredExtension)
      meta = PlayerCacheMeta(
        uti: Self.resolveUTI(mimeType: preferredMimeType, fileExtension: safeExt),
        fileExtension: safeExt,
        lastAccessMs: Self.nowMs()
      )
    }
    let created = StreamingCacheContext(meta: meta)
    contextsByKey[key] = created
    return created
  }

  private func activeLeaseKeysLocked() -> Set<String> {
    var keys = Set<String>()
    for (key, context) in contextsByKey where !context.leases.isEmpty {
      keys.insert(key)
    }
    return keys
  }

  private func resolveModeLocked(
    meta: PlayerCacheMeta,
    policy: PlayerCachePolicy,
    diskWriteIncomplete: Bool,
    hasServerRangeDecision: Bool
  ) -> StreamingCacheMode {
    if hasServerRangeDecision && !meta.acceptRanges {
      return .nonRangeSequentialStreaming
    }
    if meta.contentLength > maxSingleFileBytes(for: policy) || diskWriteIncomplete {
      return meta.acceptRanges ? .nonCachedRangeStreaming : .nonRangeSequentialStreaming
    }
    return .persistentChunkCache
  }

  private func ensureDirectoryLocked() {
    if !fileManager.fileExists(atPath: rootDirectory.path) {
      try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }
  }

  private static func atomicReplaceItem(
    at destURL: URL,
    with sourceURL: URL,
    fileManager: FileManager
  ) throws {
    if fileManager.fileExists(atPath: destURL.path) {
      _ = try fileManager.replaceItemAt(
        destURL,
        withItemAt: sourceURL,
        backupItemName: nil,
        options: .usingNewMetadataOnly
      )
    } else {
      try fileManager.moveItem(at: sourceURL, to: destURL)
    }
  }

  private static func verifyFileLength(
    at url: URL,
    expectedLength: Int64,
    fileManager: FileManager
  ) -> Bool {
    guard expectedLength > 0,
      let attrs = try? fileManager.attributesOfItem(atPath: url.path),
      let actual = (attrs[.size] as? NSNumber)?.int64Value
    else {
      return false
    }
    return actual == expectedLength
  }

  private func regularFileSizeLocked(at url: URL) -> Int64? {
    guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
      let fileType = attrs[.type] as? FileAttributeType,
      fileType == .typeRegular,
      let size = (attrs[.size] as? NSNumber)?.int64Value
    else {
      return nil
    }
    return size
  }

  /// 统计文件真实磁盘占用：对 `.part` 严禁仅依赖 `.fileSizeKey`（稀疏空洞会虚报逻辑大小），
  /// 优先读取 `fileAllocatedSizeKey` / `stat.st_blocks * 512`，不可用时回退至已落盘区间总字节数。
  private func diskUsageBytesLocked(
    for url: URL,
    metaByKey: inout [String: PlayerCacheMeta]
  ) -> Int64 {
    let values = try? url.resourceValues(
      forKeys: [.isRegularFileKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey, .fileSizeKey]
    )
    if values?.isRegularFile == false { return 0 }
    if url.pathExtension == "part" {
      if let allocated = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize, allocated > 0 {
        return Int64(allocated)
      }
      var st = Darwin.stat()
      if Darwin.lstat(url.path, &st) == 0, st.st_blocks > 0 {
        return Int64(st.st_blocks) * 512
      }
      let key = Self.cacheKey(from: url)
      if !key.isEmpty {
        let meta = metaByKey[key] ?? contextsByKey[key]?.meta ?? readMetaLocked(for: key)
        if let meta {
          metaByKey[key] = meta
          return PlayerByteRange.totalCoveredBytes(in: meta.ranges)
        }
      }
      return 0
    }
    if let fileSize = values?.fileSize {
      return Int64(fileSize)
    }
    return regularFileSizeLocked(at: url) ?? 0
  }

  private static func cacheKey(from fileURL: URL) -> String {
    let name = fileURL.lastPathComponent
    guard !name.hasPrefix(".") else { return "" }
    return name.split(separator: ".").first.map(String.init) ?? ""
  }

  private func metaURL(for key: String) -> URL {
    rootDirectory.appendingPathComponent("\(key).meta")
  }

  private func partFileURL(for key: String) -> URL {
    rootDirectory.appendingPathComponent("\(key).part")
  }

  private func completeFileURL(for key: String, ext: String) -> URL {
    rootDirectory.appendingPathComponent("\(key).\(Self.sanitizeExtension(ext))")
  }

  private func readMetaLocked(for key: String) -> PlayerCacheMeta? {
    let url = metaURL(for: key)
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? jsonDecoder.decode(PlayerCacheMeta.self, from: data)
  }

  private func writeMetaAtomicallyLocked(_ meta: PlayerCacheMeta, for key: String) {
    ensureDirectoryLocked()
    guard let data = try? jsonEncoder.encode(meta) else { return }
    try? data.write(to: metaURL(for: key), options: .atomic)
    if let tracked = trackedDiskBytes {
      trackedDiskBytes = tracked + Int64(data.count)
    }
  }

  private func openWriteHandleLocked(for key: String, context: StreamingCacheContext) -> FileHandle? {
    if let existing = context.writeHandle { return existing }
    ensureDirectoryLocked()
    let url = partFileURL(for: key)
    if !fileManager.fileExists(atPath: url.path) {
      fileManager.createFile(atPath: url.path, contents: nil)
    }
    guard let handle = try? FileHandle(forUpdating: url) else { return nil }
    context.writeHandle = handle
    return handle
  }

  private func closeWriteHandleLocked(in context: StreamingCacheContext) {
    if let handle = context.writeHandle {
      context.writeHandle = nil
      try? handle.close()
    }
  }

  private func storeMemoryLocked(
    _ data: Data,
    meta: PlayerCacheMeta,
    for key: String,
    policy: PlayerCachePolicy
  ) {
    guard policy.allowsMemoryCache else { return }
    guard !data.isEmpty, data.count <= maxMemoryEntryBytes else { return }
    memoryCache.set(MemoryEntry(data: data, meta: meta), forKey: key, keepInserted: true)
  }

  private func markDiskWriteIncompleteLocked(
    for key: String,
    context: StreamingCacheContext,
    meta: inout PlayerCacheMeta
  ) {
    context.diskWriteIncomplete = true
    closeWriteHandleLocked(in: context)
    let partURL = partFileURL(for: key)
    if !meta.ranges.isEmpty || fileManager.fileExists(atPath: partURL.path) {
      let covered = PlayerByteRange.totalCoveredBytes(in: meta.ranges)
      removeTrackedFileLocked(at: partURL, coveredBytesHint: covered > 0 ? covered : nil)
      meta.ranges = []
    }
  }

  private func storeActiveChunksLocked(data: Data, at offset: Int64, for key: String) {
    var cursor = 0
    while cursor < data.count {
      let currentOffset = offset + Int64(cursor)
      let blockIndex = currentOffset / chunkBlockSize
      let inBlockOffset = Int(currentOffset % chunkBlockSize)
      let copyLen = min(data.count - cursor, Int(chunkBlockSize) - inBlockOffset)
      let slice = data[cursor..<(cursor + copyLen)]
      let chunkKey = ChunkKey(cacheKey: key, blockIndex: blockIndex)
      activeChunkCache.writeSlice(slice, at: inBlockOffset, forKey: chunkKey)
      cursor += copyLen
    }
  }

  private func assembleFromActiveChunksLocked(for key: String, totalLength: Int) -> Data? {
    guard totalLength > 0 else { return nil }
    let blockSize = Int(chunkBlockSize)
    let blockCount = (totalLength + blockSize - 1) / blockSize
    var result = Data(capacity: totalLength)
    for idx in 0..<blockCount {
      let expectedSize = min(blockSize, totalLength - idx * blockSize)
      guard let chunk = activeChunkCache[ChunkKey(cacheKey: key, blockIndex: Int64(idx))],
        chunk.startOffsetInBlock == 0,
        chunk.data.count >= expectedSize
      else {
        return nil
      }
      if chunk.data.count == expectedSize {
        result.append(chunk.data)
      } else {
        result.append(chunk.data[0..<expectedSize])
      }
    }
    return result.count == totalLength ? result : nil
  }

  private func readActiveChunkLocked(for key: String, from offset: Int64, maxLength: Int) -> Data? {
    let blockIndex = offset / chunkBlockSize
    let inBlockOffset = Int(offset % chunkBlockSize)
    let chunkKey = ChunkKey(cacheKey: key, blockIndex: blockIndex)
    guard let chunk = activeChunkCache[chunkKey],
      inBlockOffset >= chunk.startOffsetInBlock,
      inBlockOffset < chunk.endOffsetInBlock
    else {
      return nil
    }
    let localStart = inBlockOffset - chunk.startOffsetInBlock
    let available = chunk.data.count - localStart
    let toRead = min(available, maxLength)
    return chunk.data.subdata(in: localStart..<(localStart + toRead))
  }

  private func removeTrackedFileLocked(at url: URL, coveredBytesHint: Int64? = nil) {
    guard fileManager.fileExists(atPath: url.path) else { return }
    let removedBytes: Int64
    if trackedDiskBytes != nil {
      if url.pathExtension == "part" {
        let logical = regularFileSizeLocked(at: url) ?? 0
        var metaCache: [String: PlayerCacheMeta] = [:]
        let allocated = diskUsageBytesLocked(for: url, metaByKey: &metaCache)
        var conservative = min(logical, allocated)
        if let coveredBytesHint, coveredBytesHint > 0 {
          conservative = min(conservative, coveredBytesHint)
        }
        removedBytes = conservative
      } else {
        removedBytes = regularFileSizeLocked(at: url) ?? 0
      }
    } else {
      removedBytes = 0
    }
    if (try? fileManager.removeItem(at: url)) != nil, let tracked = trackedDiskBytes {
      trackedDiskBytes = max(0, tracked - removedBytes)
    }
  }

  private func removeKeyFilesLocked(key: String, coveredBytesHint: Int64? = nil) {
    let effectivePartHint: Int64?
    if let context = contextsByKey[key] {
      closeWriteHandleLocked(in: context)
      if let coveredBytesHint {
        effectivePartHint = coveredBytesHint
      } else if !context.meta.complete {
        let covered = PlayerByteRange.totalCoveredBytes(in: context.meta.ranges)
        effectivePartHint = covered > 0 ? covered : nil
      } else {
        effectivePartHint = nil
      }
    } else {
      effectivePartHint = coveredBytesHint
    }
    guard let urls = try? fileManager.contentsOfDirectory(
      at: rootDirectory,
      includingPropertiesForKeys: nil
    ) else {
      return
    }
    for url in urls where url.lastPathComponent.hasPrefix("\(key).") {
      let hint = url.pathExtension == "part" ? effectivePartHint : nil
      removeTrackedFileLocked(at: url, coveredBytesHint: hint)
    }
  }

  /// 统计当前所有活跃且允许落盘的边下边播上下文尚待写入的剩余字节预留，
  /// 使预算检查提前计入并发在途流，防止并发写盘期间突破磁盘上限。
  private func activeInFlightWriteReservationBytesLocked() -> Int64 {
    var reserved: Int64 = 0
    for context in contextsByKey.values {
      guard !context.leases.isEmpty,
        !context.meta.complete,
        !context.diskWriteIncomplete,
        context.mode == .persistentChunkCache,
        context.meta.contentLength > 0
      else {
        continue
      }
      let written = PlayerByteRange.totalCoveredBytes(in: context.meta.ranges)
      let remaining = max(Int64(0), context.meta.contentLength - written)
      let (sum, overflow) = reserved.addingReportingOverflow(remaining)
      reserved = overflow ? Int64.max : sum
    }
    return reserved
  }

  private func exceedsDiskBudgetLocked(_ bytes: Int64, reserved: Int64) -> Bool {
    let (projected, overflow) = bytes.addingReportingOverflow(reserved)
    return overflow || projected > maxDiskBytes
  }

  private func shouldCheckDiskEvictionLocked() -> Bool {
    guard let tracked = trackedDiskBytes else { return true }
    return exceedsDiskBudgetLocked(tracked, reserved: activeInFlightWriteReservationBytesLocked())
  }

  private func scheduleAsyncDiskEvictionCheckLocked() {
    guard !isAsyncEvictionScheduled else { return }
    isAsyncEvictionScheduled = true
    queue.async { [weak self] in
      guard let self else { return }
      self.isAsyncEvictionScheduled = false
      self.evictDiskIfNeededLocked()
    }
  }

  private func evictDiskIfNeededLocked() {
    uncompactedDiskWriteBytes = 0
    let reservedBytes = activeInFlightWriteReservationBytesLocked()
    if let tracked = trackedDiskBytes {
      if !exceedsDiskBudgetLocked(tracked, reserved: reservedBytes) {
        evictionStalledOnPinnedLeases = false
        return
      }
      if evictionStalledOnPinnedLeases {
        return
      }
    }
    guard let urls = try? fileManager.contentsOfDirectory(
      at: rootDirectory,
      includingPropertiesForKeys: [
        .fileSizeKey,
        .fileAllocatedSizeKey,
        .totalFileAllocatedSizeKey,
        .isRegularFileKey,
      ],
      options: [.skipsHiddenFiles]
    ) else {
      return
    }

    var metaCache: [String: PlayerCacheMeta] = [:]
    var totalBytes: Int64 = 0
    var sizeByKey: [String: Int64] = [:]
    var filesByKey: [String: [URL]] = [:]
    for url in urls {
      let size = diskUsageBytesLocked(for: url, metaByKey: &metaCache)
      totalBytes += size
      let key = Self.cacheKey(from: url)
      if !key.isEmpty {
        sizeByKey[key, default: 0] += size
        filesByKey[key, default: []].append(url)
      }
    }
    guard exceedsDiskBudgetLocked(totalBytes, reserved: reservedBytes) else {
      trackedDiskBytes = totalBytes
      evictionStalledOnPinnedLeases = false
      return
    }

    let protectedKeys = activeLeaseKeysLocked()
    let unprotectedKeys = sizeByKey.keys.filter { !protectedKeys.contains($0) }
    guard !unprotectedKeys.isEmpty else {
      trackedDiskBytes = max(0, totalBytes)
      evictionStalledOnPinnedLeases = true
      return
    }

    let candidates: [(key: String, lastAccess: Int64, size: Int64)]
    if unprotectedKeys.count == 1, let onlyKey = unprotectedKeys.first {
      candidates = [(onlyKey, 0, sizeByKey[onlyKey] ?? 0)]
    } else {
      candidates = unprotectedKeys.map { key in
        let access = (metaCache[key] ?? readMetaLocked(for: key))?.lastAccessMs ?? 0
        return (key, access, sizeByKey[key] ?? 0)
      }.sorted { $0.lastAccess < $1.lastAccess }
    }

    for item in candidates {
      if !exceedsDiskBudgetLocked(totalBytes, reserved: reservedBytes) { break }
      if let context = contextsByKey[item.key] {
        closeWriteHandleLocked(in: context)
      }
      for fileURL in filesByKey[item.key] ?? [] {
        try? fileManager.removeItem(at: fileURL)
      }
      totalBytes -= item.size
    }
    totalBytes = max(0, totalBytes)
    trackedDiskBytes = totalBytes
    evictionStalledOnPinnedLeases = exceedsDiskBudgetLocked(totalBytes, reserved: reservedBytes)
  }

  private static func nowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000.0)
  }
}
