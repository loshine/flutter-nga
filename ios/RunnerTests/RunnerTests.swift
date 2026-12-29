import Flutter
import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import Runner

struct RunnerTests {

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

  @Test func playerCacheMemoryFirstAndDiskFallback() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_player_cache_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 1024,
      maxSingleFileBytes: 1024,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 512
    )

    let bytes = Data((0..<80).map { UInt8($0) })
    let key = "ios_track"
    store.pin(key: key)
    _ = store.preparePartialSession(for: key, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
    store.updateSessionMetadata(
      for: key,
      contentLength: Int64(bytes.count),
      mimeType: "audio/mpeg",
      fileExtension: "mp3",
      acceptRanges: true,
      etag: "\"etag1\""
    )
    _ = store.writePartialData(bytes, at: 0, for: key)
    let fileURL = store.promoteToCompleteIfReady(for: key, eofReached: true)
    #expect(fileURL != nil)
    store.unpin(key: key)

    let memHit = store.lookupComplete(for: key)
    #expect(memHit?.memoryData == bytes)

    store.trimMemory()
    let diskHit = store.lookupComplete(for: key)
    #expect(diskHit?.memoryData == nil)
    #expect(diskHit?.fileURL != nil)

    let exportURL = dir.appendingPathComponent("out.mp3")
    #expect(store.exportCachedFile(for: key, to: exportURL))
    #expect(try Data(contentsOf: exportURL) == bytes)
  }

  @Test func redirectSafetyAndRangeParsing() {
    let domains = ["nga.cn", "ngabbs.com"]
    let exactHosts = ["forum.example.com"]
    #expect(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "ngabbs.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "forum.example.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "evil.forum.example.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "example.com",
        allowedCredentialDomains: domains,
        allowedCredentialExactHosts: exactHosts
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.isFullStreamEOF(
        statusCode: 206,
        requestedStart: 0,
        writeOffset: 1024,
        knownContentLength: 4096
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.isFullStreamEOF(
        statusCode: 206,
        requestedStart: 0,
        writeOffset: 1024,
        knownContentLength: -1
      )
    )
    #expect(
      StreamingPlayerResourceLoader.isFullStreamEOF(
        statusCode: 200,
        requestedStart: 0,
        writeOffset: 1024,
        knownContentLength: -1
      )
    )
    let parsed = StreamingPlayerResourceLoader.parseContentRange("bytes 10-19/500")
    #expect(parsed?.start == 10)
    #expect(parsed?.end == 19)
    #expect(parsed?.total == 500)
    #expect(
      PlayerCacheStore.resolveUTI(mimeType: "audio/mpeg", fileExtension: "mp3")
        == UTType.mp3.identifier
    )
  }

  @Test func cacheEdgeCasesPostPromoteLargeFileTruncationAndEviction() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("fnga_ios_player_edge_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = PlayerCacheStore(
      directory: dir,
      maxDiskBytes: 2048,
      maxSingleFileBytes: 1024,
      maxMemoryBytes: 256,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 2048
    )

    // 1. 超过 L1 单条上限的文件转正后，trimMemory() 后仍能从完整磁盘文件读取
    let largePlayable = Data((0..<400).map { UInt8($0 & 0xFF) })
    let k1 = "post_promote_read"
    store.pin(key: k1)
    _ = store.preparePartialSession(for: k1, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
    store.updateSessionMetadata(
      for: k1,
      contentLength: Int64(largePlayable.count),
      mimeType: "audio/mpeg",
      fileExtension: "mp3",
      acceptRanges: true,
      etag: "\"e1\""
    )
    _ = store.writePartialData(largePlayable, at: 0, for: k1)
    #expect(store.promoteToCompleteIfReady(for: k1, eofReached: false) != nil)
    store.trimMemory()
    #expect(store.readAvailableData(for: k1, from: 100, maxLength: 50) == largePlayable.subdata(in: 100..<150))
    store.unpin(key: k1)

    // 2. 未知总长且超出单文件上限的流绝不能把截断前缀发布为完整缓存，但非对齐内存分片仍可读
    let k2 = "truncated_unknown_len"
    store.pin(key: k2)
    _ = store.preparePartialSession(for: k2, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
    let partA = Data(repeating: 0xAA, count: 768)
    let partB = Data(repeating: 0xBB, count: 768)
    _ = store.writePartialData(partA, at: 0, for: k2)
    _ = store.writePartialData(partB, at: 768, for: k2)
    #expect(store.readAvailableData(for: k2, from: 800, maxLength: 100) == Data(repeating: 0xBB, count: 100))
    #expect(store.promoteToCompleteIfReady(for: k2, eofReached: true) == nil)
    store.unpin(key: k2)
    #expect(store.lookupComplete(for: k2) == nil)

    // 3. 连续未完成强 ETag 会话在 unpin 后受磁盘容量上限约束
    for idx in 0..<5 {
      let key = "partial_\(idx)"
      store.pin(key: key)
      _ = store.preparePartialSession(for: key, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
      store.updateSessionMetadata(
        for: key,
        contentLength: 900,
        mimeType: "audio/mpeg",
        fileExtension: "mp3",
        acceptRanges: true,
        etag: "\"p\(idx)\""
      )
      _ = store.writePartialData(Data(repeating: UInt8(idx), count: 700), at: 0, for: key)
      store.unpin(key: key)
    }
    #expect(store.cacheSizeBytes() <= 2048)
  }
}
