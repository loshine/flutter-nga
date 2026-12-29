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
  var lastModified: String?
  var complete: Bool = false
  var ranges: [PlayerByteRange] = []
  var lastAccessMs: Int64 = 0

  var hasStrongETag: Bool {
    guard let value = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
      return false
    }
    return !value.hasPrefix("W/") && !value.hasPrefix("w/")
  }
}

struct PlayerCompleteCacheHit {
  let memoryData: Data?
  let fileURL: URL?
  let meta: PlayerCacheMeta
}

/// iOS / macOS 共用的两级媒体缓存存储（当前驱动音频并预留视频扩展）：
/// - L1 内存 LRU：完整热媒体缓存（总上限 16 MiB，单条上限 4 MiB）+ 活跃流热分片缓冲（上限 4 MiB）；
/// - L2 磁盘缓存：`Caches/player_cache/v1/`，APFS 稀疏 `.part` 区间落盘、完整后原子转正 + 200 MiB LRU 淘汰。
final class PlayerCacheStore: @unchecked Sendable {
  static let shared = PlayerCacheStore()

  static let defaultMaxDiskBytes: Int64 = 200 * 1024 * 1024
  static let defaultMaxSingleFileBytes: Int64 = 64 * 1024 * 1024
  static let defaultMaxMemoryBytes: Int = 16 * 1024 * 1024
  static let defaultMaxMemoryEntryBytes: Int = 4 * 1024 * 1024
  static let defaultMaxActiveChunkBytes: Int = 4 * 1024 * 1024

  private struct MemoryEntry {
    let data: Data
    let meta: PlayerCacheMeta
  }

  private struct ChunkKey: Hashable {
    let cacheKey: String
    let blockIndex: Int64
  }

  private let chunkBlockSize: Int64 = 64 * 1024

  let rootDirectory: URL
  let maxDiskBytes: Int64
  let maxSingleFileBytes: Int64
  let maxMemoryBytes: Int
  let maxMemoryEntryBytes: Int
  let maxActiveChunkBytes: Int

  private let queue = DispatchQueue(label: "io.github.loshine.flutternga.player.cache")
  private let fileManager = FileManager.default

  private var memoryEntries: [String: MemoryEntry] = [:]
  private var memoryOrder: [String] = []
  private var currentMemoryBytes: Int = 0

  private var activeChunks: [ChunkKey: Data] = [:]
  private var activeChunkOrder: [ChunkKey] = []
  private var currentActiveChunkBytes: Int = 0

  private var activeMetaByKey: [String: PlayerCacheMeta] = [:]
  private var writeHandles: [String: FileHandle] = [:]
  private var lastMetaFlushMs: [String: Int64] = [:]
  private var pinnedKeys: Set<String> = []

  init(
    directory: URL? = nil,
    maxDiskBytes: Int64 = PlayerCacheStore.defaultMaxDiskBytes,
    maxSingleFileBytes: Int64 = PlayerCacheStore.defaultMaxSingleFileBytes,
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
    self.maxSingleFileBytes = maxSingleFileBytes
    self.maxMemoryBytes = maxMemoryBytes
    self.maxMemoryEntryBytes = maxMemoryEntryBytes
    self.maxActiveChunkBytes = maxActiveChunkBytes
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
      if mime == "audio/mpeg" || mime == "audio/mp3" {
        return UTType.mp3.identifier
      }
      if mime == "audio/mp4" || mime == "audio/x-m4a" || mime == "audio/m4a" {
        return UTType.mpeg4Audio.identifier
      }
      if mime == "video/mp4" {
        return UTType.mpeg4Movie.identifier
      }
      if mime == "audio/wav" || mime == "audio/x-wav" {
        return UTType.wav.identifier
      }
      if mime == "audio/aac" || mime == "audio/aacp" {
        if let aac = UTType(filenameExtension: "aac") {
          return aac.identifier
        }
      }
      if mime == "audio/flac" || mime == "audio/x-flac" {
        if let flac = UTType(filenameExtension: "flac") {
          return flac.identifier
        }
      }
    }

    let ext = sanitizeExtension(fileExtension)
    if ext != "media", let utType = UTType(filenameExtension: ext) {
      return utType.identifier
    }
    return UTType.audiovisualContent.identifier
  }

  // MARK: - Pin 管理

  func pin(key: String) {
    queue.sync {
      _ = pinnedKeys.insert(key)
    }
  }

  func unpin(key: String) {
    queue.sync {
      pinnedKeys.remove(key)
      closeWriteHandleLocked(for: key)
      evictActiveChunksLocked(for: key)
      activeMetaByKey.removeValue(forKey: key)
      lastMetaFlushMs.removeValue(forKey: key)
    }
  }

  // MARK: - L1 / L2 完整命中查询

  /// 优先检查 L1 内存完整缓存，其次检查 L2 磁盘完整缓存。
  func lookupComplete(for key: String) -> PlayerCompleteCacheHit? {
    queue.sync {
      let now = Self.nowMs()
      if let mem = memoryEntries[key] {
        touchMemoryOrderLocked(key)
        var updatedMeta = mem.meta
        updatedMeta.lastAccessMs = now
        let completeURL = completeFileURL(for: key, ext: updatedMeta.fileExtension)
        let existingURL = fileManager.fileExists(atPath: completeURL.path) ? completeURL : nil
        fngaPlayerLog("lookupComplete HIT L1_MEMORY key=\(fngaPlayerShortKey(key)) bytes=\(mem.data.count)")
        return PlayerCompleteCacheHit(memoryData: mem.data, fileURL: existingURL, meta: updatedMeta)
      }

      guard var meta = readMetaLocked(for: key), meta.complete else {
        return nil
      }
      let fileURL = completeFileURL(for: key, ext: meta.fileExtension)
      guard let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
        fileSize > 0
      else {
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
      writeMetaAtomicallyLocked(meta, for: key)

      if fileSize <= Int64(maxMemoryEntryBytes) {
        let warmMeta = meta
        queue.async { [weak self] in
          guard let self, self.memoryEntries[key] == nil else { return }
          if let data = try? Data(contentsOf: fileURL), data.count == Int(fileSize) {
            self.storeMemoryLocked(data, meta: warmMeta, for: key)
          }
        }
      }

      fngaPlayerLog("lookupComplete HIT L2_DISK_FULL key=\(fngaPlayerShortKey(key)) bytes=\(fileSize)")
      return PlayerCompleteCacheHit(memoryData: nil, fileURL: fileURL, meta: meta)
    }
  }

  // MARK: - 边下边播会话缓存读写

  func preparePartialSession(
    for key: String,
    preferredExtension: String?,
    preferredMimeType: String?
  ) -> PlayerCacheMeta {
    queue.sync {
      ensureDirectoryLocked()
      let safeExt = Self.sanitizeExtension(preferredExtension)
      let defaultUTI = Self.resolveUTI(mimeType: preferredMimeType, fileExtension: safeExt)

      if var existing = readMetaLocked(for: key),
        !existing.complete,
        existing.hasStrongETag,
        fileManager.fileExists(atPath: partFileURL(for: key).path)
      {
        existing.ranges = PlayerByteRange.merge(existing.ranges)
        existing.lastAccessMs = Self.nowMs()
        activeMetaByKey[key] = existing
        return existing
      }

      closeWriteHandleLocked(for: key)
      try? fileManager.removeItem(at: partFileURL(for: key))
      let fresh = PlayerCacheMeta(
        contentLength: -1,
        mimeType: preferredMimeType,
        uti: defaultUTI,
        fileExtension: safeExt,
        acceptRanges: false,
        etag: nil,
        lastModified: nil,
        complete: false,
        ranges: [],
        lastAccessMs: Self.nowMs()
      )
      activeMetaByKey[key] = fresh
      return fresh
    }
  }

  func updateSessionMetadata(
    for key: String,
    contentLength: Int64?,
    mimeType: String?,
    fileExtension: String?,
    acceptRanges: Bool?,
    etag: String?,
    lastModified: String?
  ) -> (meta: PlayerCacheMeta, wasReset: Bool) {
    queue.sync {
      ensureDirectoryLocked()
      var meta = activeMetaByKey[key] ?? PlayerCacheMeta(
        uti: Self.resolveUTI(mimeType: mimeType, fileExtension: fileExtension),
        fileExtension: Self.sanitizeExtension(fileExtension),
        lastAccessMs: Self.nowMs()
      )

      var reset = false
      if let incomingETag = etag?.trimmingCharacters(in: .whitespacesAndNewlines),
        !incomingETag.isEmpty,
        let existingETag = meta.etag,
        !existingETag.isEmpty,
        existingETag != incomingETag
      {
        reset = true
      } else if let incomingLength = contentLength,
        incomingLength > 0,
        meta.contentLength > 0,
        meta.contentLength != incomingLength
      {
        reset = true
      }

      if reset {
        closeWriteHandleLocked(for: key)
        evictActiveChunksLocked(for: key)
        try? fileManager.removeItem(at: partFileURL(for: key))
        meta.ranges = []
        meta.complete = false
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
        meta.acceptRanges = meta.acceptRanges || acceptRanges
      }
      if let etag, !etag.isEmpty {
        meta.etag = etag
      }
      if let lastModified, !lastModified.isEmpty {
        meta.lastModified = lastModified
      }
      meta.lastAccessMs = Self.nowMs()
      activeMetaByKey[key] = meta
      writeMetaAtomicallyLocked(meta, for: key)
      return (meta, reset)
    }
  }

  /// 写入边下边播到达的字节块到 L1 活跃分片缓冲 + L2 磁盘 `.part`。
  func writePartialData(_ data: Data, at offset: Int64, for key: String) -> PlayerCacheMeta? {
    guard !data.isEmpty, offset >= 0 else { return nil }
    return queue.sync {
      guard var meta = activeMetaByKey[key] else { return nil }
      let endOffset = offset + Int64(data.count)
      let allowDisk = (meta.contentLength <= 0 || meta.contentLength <= maxSingleFileBytes)
        && endOffset <= maxSingleFileBytes

      storeActiveChunksLocked(data: data, at: offset, for: key)

      if allowDisk {
        ensureDirectoryLocked()
        if let handle = openWriteHandleLocked(for: key) {
          do {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
            meta.ranges = PlayerByteRange.merge(
              meta.ranges + [PlayerByteRange(start: offset, end: endOffset)]
            )
            let now = Self.nowMs()
            meta.lastAccessMs = now
            let lastFlush = lastMetaFlushMs[key] ?? 0
            if now - lastFlush >= 1000 {
              try handle.synchronize()
              writeMetaAtomicallyLocked(meta, for: key)
              lastMetaFlushMs[key] = now
            }
          } catch {
            // 磁盘写失败降级为仅活跃内存播放，不阻断播放
          }
        }
      }
      activeMetaByKey[key] = meta
      return meta
    }
  }

  /// 从 L1 内存或 L2 `.part` 已落盘覆盖区间中读取自 [offset] 起的连续可用字节。
  func readAvailableData(for key: String, from offset: Int64, maxLength: Int) -> Data? {
    guard offset >= 0, maxLength > 0 else { return nil }
    return queue.sync {
      if let mem = memoryEntries[key] {
        guard offset < Int64(mem.data.count) else { return nil }
        let start = Int(offset)
        let end = min(mem.data.count, start + maxLength)
        return mem.data.subdata(in: start..<end)
      }

      if let chunkData = readActiveChunkLocked(for: key, from: offset, maxLength: maxLength) {
        return chunkData
      }

      guard let meta = activeMetaByKey[key] else { return nil }
      let covered = PlayerByteRange.firstCoveredLength(in: meta.ranges, from: offset)
      guard covered > 0 else { return nil }

      let toRead = Int(min(covered, Int64(maxLength)))
      let path = partFileURL(for: key)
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
      activeMetaByKey[key] ?? memoryEntries[key]?.meta ?? readMetaLocked(for: key)
    }
  }

  func cachedRatio(for key: String) -> Double? {
    queue.sync {
      if memoryEntries[key] != nil { return 1.0 }
      guard let meta = activeMetaByKey[key] ?? readMetaLocked(for: key) else { return nil }
      if meta.complete { return 1.0 }
      guard meta.contentLength > 0 else { return nil }
      let covered = PlayerByteRange.totalCoveredBytes(in: meta.ranges)
      return min(1.0, max(0.0, Double(covered) / Double(meta.contentLength)))
    }
  }

  /// 检查当前 `.part` 是否已完整覆盖整文件，若是则原子发布为 L2 完整文件并按阈值预热 L1。
  @discardableResult
  func promoteToCompleteIfReady(for key: String, eofReached: Bool) -> URL? {
    queue.sync {
      guard var meta = activeMetaByKey[key] else { return nil }
      if meta.complete {
        return completeFileURL(for: key, ext: meta.fileExtension)
      }

      let merged = PlayerByteRange.merge(meta.ranges)
      meta.ranges = merged
      let isCompleteByLength =
        meta.contentLength > 0
        && merged.count == 1
        && merged[0].start == 0
        && merged[0].end >= meta.contentLength
      let isCompleteByEOF =
        meta.contentLength <= 0
        && eofReached
        && merged.count == 1
        && merged[0].start == 0
        && merged[0].end > 0
        && merged[0].end <= maxSingleFileBytes

      guard isCompleteByLength || isCompleteByEOF else {
        if let handle = writeHandles[key] {
          try? handle.synchronize()
        }
        writeMetaAtomicallyLocked(meta, for: key)
        activeMetaByKey[key] = meta
        return nil
      }

      let finalLength = meta.contentLength > 0 ? meta.contentLength : merged[0].end
      if finalLength <= 0 || finalLength > maxSingleFileBytes {
        return nil
      }

      if let handle = writeHandles[key] {
        try? handle.synchronize()
      }
      closeWriteHandleLocked(for: key)

      let partURL = partFileURL(for: key)
      guard let attrs = try? fileManager.attributesOfItem(atPath: partURL.path),
        let partSize = (attrs[.size] as? NSNumber)?.int64Value,
        partSize >= finalLength
      else {
        return nil
      }

      let finalURL = completeFileURL(for: key, ext: meta.fileExtension)
      do {
        if fileManager.fileExists(atPath: finalURL.path) {
          try fileManager.removeItem(at: finalURL)
        }
        try fileManager.moveItem(at: partURL, to: finalURL)
      } catch {
        return nil
      }

      meta.contentLength = finalLength
      meta.complete = true
      meta.ranges = [PlayerByteRange(start: 0, end: finalLength)]
      meta.lastAccessMs = Self.nowMs()
      activeMetaByKey[key] = meta
      writeMetaAtomicallyLocked(meta, for: key)

      if finalLength <= Int64(maxMemoryEntryBytes),
        let fullData = try? Data(contentsOf: finalURL),
        Int64(fullData.count) == finalLength
      {
        storeMemoryLocked(fullData, meta: meta, for: key)
      }

      evictDiskIfNeededLocked()
      fngaPlayerLog("promoteToComplete key=\(fngaPlayerShortKey(key)) bytes=\(finalLength)")
      return finalURL
    }
  }

  // MARK: - 缓存治理与导出

  func trimMemory() {
    queue.sync {
      let before = currentMemoryBytes + currentActiveChunkBytes
      memoryEntries.removeAll()
      memoryOrder.removeAll()
      currentMemoryBytes = 0
      activeChunks.removeAll()
      activeChunkOrder.removeAll()
      currentActiveChunkBytes = 0
      fngaPlayerLog("trimMemory evicted=\(before)B")
    }
  }

  func cacheSizeBytes() -> Int64 {
    queue.sync {
      guard fileManager.fileExists(atPath: rootDirectory.path) else { return 0 }
      guard let urls = try? fileManager.contentsOfDirectory(
        at: rootDirectory,
        includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
      ) else {
        return 0
      }
      var total: Int64 = 0
      for url in urls {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
          values.isRegularFile == true,
          let size = values.fileSize
        {
          total += Int64(size)
        }
      }
      return total
    }
  }

  func clearCache(excluding activeKey: String? = nil) {
    queue.sync {
      if let activeKey {
        memoryEntries = memoryEntries.filter { $0.key == activeKey }
        memoryOrder = memoryOrder.filter { $0 == activeKey }
        currentMemoryBytes = memoryEntries.values.reduce(0) { $0 + $1.data.count }
      } else {
        memoryEntries.removeAll()
        memoryOrder.removeAll()
        currentMemoryBytes = 0
      }

      guard fileManager.fileExists(atPath: rootDirectory.path),
        let urls = try? fileManager.contentsOfDirectory(
          at: rootDirectory,
          includingPropertiesForKeys: nil
        )
      else {
        return
      }

      var keepKeys = pinnedKeys
      if let activeKey {
        keepKeys.insert(activeKey)
      }
      for url in urls {
        let stem = url.deletingPathExtension().lastPathComponent
        let baseKey = stem.split(separator: ".").first.map(String.init) ?? stem
        if keepKeys.contains(baseKey) { continue }
        try? fileManager.removeItem(at: url)
      }
    }
  }

  /// 若 [key] 存在完整缓存（优先 L1 内存，其次 L2 磁盘），直接导出到 [destURL] 返回 true。
  func exportCachedFile(for key: String, to destURL: URL) -> Bool {
    queue.sync {
      let parentDir = destURL.deletingLastPathComponent()
      try? fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
      let tmpURL = parentDir.appendingPathComponent(".\(destURL.lastPathComponent).export.tmp")

      if let mem = memoryEntries[key], !mem.data.isEmpty {
        do {
          try mem.data.write(to: tmpURL, options: .atomic)
          if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
          }
          try fileManager.moveItem(at: tmpURL, to: destURL)
          fngaPlayerLog("exportCachedFile HIT L1_MEMORY key=\(fngaPlayerShortKey(key)) bytes=\(mem.data.count)")
          return true
        } catch {
          try? fileManager.removeItem(at: tmpURL)
          return false
        }
      }

      guard let meta = readMetaLocked(for: key), meta.complete else {
        fngaPlayerLog("exportCachedFile MISS key=\(fngaPlayerShortKey(key))")
        return false
      }
      let sourceURL = completeFileURL(for: key, ext: meta.fileExtension)
      guard fileManager.fileExists(atPath: sourceURL.path) else {
        fngaPlayerLog("exportCachedFile MISS (missing file) key=\(fngaPlayerShortKey(key))")
        return false
      }
      do {
        if fileManager.fileExists(atPath: tmpURL.path) {
          try fileManager.removeItem(at: tmpURL)
        }
        try fileManager.copyItem(at: sourceURL, to: tmpURL)
        if fileManager.fileExists(atPath: destURL.path) {
          try fileManager.removeItem(at: destURL)
        }
        try fileManager.moveItem(at: tmpURL, to: destURL)
        fngaPlayerLog("exportCachedFile HIT L2_DISK key=\(fngaPlayerShortKey(key))")
        return true
      } catch {
        try? fileManager.removeItem(at: tmpURL)
        return false
      }
    }
  }

  // MARK: - 内部私有辅助（均在 queue 上执行）

  private func ensureDirectoryLocked() {
    if !fileManager.fileExists(atPath: rootDirectory.path) {
      try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }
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
    return try? JSONDecoder().decode(PlayerCacheMeta.self, from: data)
  }

  private func writeMetaAtomicallyLocked(_ meta: PlayerCacheMeta, for key: String) {
    ensureDirectoryLocked()
    guard let data = try? JSONEncoder().encode(meta) else { return }
    let url = metaURL(for: key)
    let tmpURL = rootDirectory.appendingPathComponent(".\(key).meta.tmp")
    do {
      try data.write(to: tmpURL, options: .atomic)
      if fileManager.fileExists(atPath: url.path) {
        _ = try? fileManager.replaceItemAt(url, withItemAt: tmpURL)
      } else {
        try fileManager.moveItem(at: tmpURL, to: url)
      }
    } catch {
      try? fileManager.removeItem(at: tmpURL)
    }
  }

  private func openWriteHandleLocked(for key: String) -> FileHandle? {
    if let existing = writeHandles[key] { return existing }
    let url = partFileURL(for: key)
    if !fileManager.fileExists(atPath: url.path) {
      fileManager.createFile(atPath: url.path, contents: nil)
    }
    guard let handle = try? FileHandle(forUpdating: url) else { return nil }
    writeHandles[key] = handle
    return handle
  }

  private func closeWriteHandleLocked(for key: String) {
    if let handle = writeHandles.removeValue(forKey: key) {
      try? handle.close()
    }
  }

  private func storeMemoryLocked(_ data: Data, meta: PlayerCacheMeta, for key: String) {
    guard !data.isEmpty, data.count <= maxMemoryEntryBytes else { return }
    if let old = memoryEntries[key] {
      currentMemoryBytes -= old.data.count
      memoryOrder.removeAll { $0 == key }
    }
    memoryEntries[key] = MemoryEntry(data: data, meta: meta)
    memoryOrder.append(key)
    currentMemoryBytes += data.count

    while currentMemoryBytes > maxMemoryBytes, !memoryOrder.isEmpty {
      let oldest = memoryOrder.removeFirst()
      if oldest == key {
        memoryOrder.append(oldest)
        break
      }
      if let removed = memoryEntries.removeValue(forKey: oldest) {
        currentMemoryBytes -= removed.data.count
      }
    }
  }

  private func touchMemoryOrderLocked(_ key: String) {
    memoryOrder.removeAll { $0 == key }
    memoryOrder.append(key)
  }

  private func storeActiveChunksLocked(data: Data, at offset: Int64, for key: String) {
    var cursor = 0
    while cursor < data.count {
      let currentOffset = offset + Int64(cursor)
      let blockIndex = currentOffset / chunkBlockSize
      let inBlockOffset = Int(currentOffset % chunkBlockSize)
      let copyLen = min(data.count - cursor, Int(chunkBlockSize) - inBlockOffset)
      let slice = data.subdata(in: cursor..<(cursor + copyLen))
      let chunkKey = ChunkKey(cacheKey: key, blockIndex: blockIndex)

      if inBlockOffset == 0 {
        let existing = activeChunks[chunkKey]
        if existing == nil || slice.count >= existing!.count {
          putActiveChunkLocked(slice, for: chunkKey)
        }
      } else if var existing = activeChunks[chunkKey], existing.count == inBlockOffset {
        existing.append(slice)
        putActiveChunkLocked(existing, for: chunkKey)
      }
      cursor += copyLen
    }
  }

  private func putActiveChunkLocked(_ data: Data, for chunkKey: ChunkKey) {
    if let old = activeChunks[chunkKey] {
      currentActiveChunkBytes -= old.count
      activeChunkOrder.removeAll { $0 == chunkKey }
    }
    activeChunks[chunkKey] = data
    activeChunkOrder.append(chunkKey)
    currentActiveChunkBytes += data.count

    while currentActiveChunkBytes > maxActiveChunkBytes, !activeChunkOrder.isEmpty {
      let oldest = activeChunkOrder.removeFirst()
      if let removed = activeChunks.removeValue(forKey: oldest) {
        currentActiveChunkBytes -= removed.count
      }
    }
  }

  private func readActiveChunkLocked(for key: String, from offset: Int64, maxLength: Int) -> Data? {
    let blockIndex = offset / chunkBlockSize
    let inBlockOffset = Int(offset % chunkBlockSize)
    let chunkKey = ChunkKey(cacheKey: key, blockIndex: blockIndex)
    guard let block = activeChunks[chunkKey], inBlockOffset < block.count else {
      return nil
    }
    let available = block.count - inBlockOffset
    let toRead = min(available, maxLength)
    return block.subdata(in: inBlockOffset..<(inBlockOffset + toRead))
  }

  private func evictActiveChunksLocked(for key: String) {
    let matching = activeChunkOrder.filter { $0.cacheKey == key }
    for chunkKey in matching {
      if let removed = activeChunks.removeValue(forKey: chunkKey) {
        currentActiveChunkBytes -= removed.count
      }
    }
    activeChunkOrder.removeAll { $0.cacheKey == key }
  }

  private func removeKeyFilesLocked(key: String) {
    closeWriteHandleLocked(for: key)
    guard let urls = try? fileManager.contentsOfDirectory(
      at: rootDirectory,
      includingPropertiesForKeys: nil
    ) else {
      return
    }
    for url in urls where url.lastPathComponent.hasPrefix("\(key).") {
      try? fileManager.removeItem(at: url)
    }
  }

  private func evictDiskIfNeededLocked() {
    guard let urls = try? fileManager.contentsOfDirectory(
      at: rootDirectory,
      includingPropertiesForKeys: [.fileSizeKey]
    ) else {
      return
    }

    var totalBytes: Int64 = 0
    var sizeByKey: [String: Int64] = [:]
    for url in urls {
      let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
      totalBytes += size
      let key = url.lastPathComponent.split(separator: ".").first.map(String.init) ?? ""
      if !key.isEmpty {
        sizeByKey[key, default: 0] += size
      }
    }
    guard totalBytes > maxDiskBytes else { return }

    let candidates: [(key: String, lastAccess: Int64, size: Int64)] = sizeByKey.compactMap {
      key, size in
      if pinnedKeys.contains(key) { return nil }
      let access = readMetaLocked(for: key)?.lastAccessMs ?? 0
      return (key, access, size)
    }.sorted { $0.lastAccess < $1.lastAccess }

    for item in candidates {
      if totalBytes <= maxDiskBytes { break }
      removeKeyFilesLocked(key: item.key)
      totalBytes -= item.size
    }
  }

  private static func nowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000.0)
  }
}
