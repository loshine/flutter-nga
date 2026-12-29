import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
import XCTest

@testable import FNGA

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
      maxDiskBytes: 256,
      maxSingleFileBytes: 1024,
      maxMemoryBytes: 512,
      maxMemoryEntryBytes: 256,
      maxActiveChunkBytes: 512
    )

    let payload = Data((0..<120).map { UInt8($0) })
    let key = "track_alpha"
    store.pin(key: key)
    _ = store.preparePartialSession(for: key, preferredExtension: "mp3", preferredMimeType: "audio/mpeg")
    store.updateSessionMetadata(
      for: key,
      contentLength: Int64(payload.count),
      mimeType: "audio/mpeg",
      fileExtension: "mp3",
      acceptRanges: true,
      etag: "\"v1\""
    )

    // 乱序写入两段，模拟 AVPlayer 尾探针 + 首部播放
    _ = store.writePartialData(payload.subdata(in: 60..<120), at: 60, for: key)
    XCTAssertEqual(store.readAvailableData(for: key, from: 60, maxLength: 60), payload.subdata(in: 60..<120))
    XCTAssertNil(store.readAvailableData(for: key, from: 0, maxLength: 10))

    _ = store.writePartialData(payload.subdata(in: 0..<60), at: 0, for: key)
    let promoted = store.promoteToCompleteIfReady(for: key, eofReached: true)
    XCTAssertNotNil(promoted)
    store.unpin(key: key)

    // 优先命中 L1 内存缓存
    let memHit = store.lookupComplete(for: key)
    XCTAssertEqual(memHit?.memoryData, payload)
    XCTAssertNotNil(memHit?.fileURL)

    // 内存压力清理后，仍命中 L2 磁盘缓存
    store.trimMemory()
    let diskHit = store.lookupComplete(for: key)
    XCTAssertNil(diskHit?.memoryData)
    XCTAssertNotNil(diskHit?.fileURL)
    XCTAssertEqual(try Data(contentsOf: diskHit!.fileURL!), payload)

    // 附件下载零网络导出复用
    let exportURL = dir.appendingPathComponent("exported.mp3")
    XCTAssertTrue(store.exportCachedFile(for: key, to: exportURL))
    XCTAssertEqual(try Data(contentsOf: exportURL), payload)
    try? FileManager.default.removeItem(at: exportURL)

    // 清理缓存（自动保护 pinnedKeys 中的活跃键）
    store.pin(key: key)
    store.clearCache()
    XCTAssertGreaterThan(store.cacheSizeBytes(), 0)
    store.unpin(key: key)
    store.clearCache()
    XCTAssertEqual(store.cacheSizeBytes(), 0)
  }

  func testHeaderRedirectPolicyAndContentRangeParser() {
    let domains = ["nga.cn", "ngabbs.com"]
    XCTAssertTrue(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "bbs.nga.cn",
        allowedCredentialDomains: domains
      )
    )
    XCTAssertFalse(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "cdn.thirdparty.com",
        allowedCredentialDomains: domains
      )
    )

    let parsed = StreamingPlayerResourceLoader.parseContentRange("bytes 0-1/10240")
    XCTAssertEqual(parsed?.start, 0)
    XCTAssertEqual(parsed?.end, 1)
    XCTAssertEqual(parsed?.total, 10240)
    XCTAssertEqual(
      PlayerCacheStore.resolveUTI(mimeType: "audio/mpeg", fileExtension: "mp3"),
      UTType.mp3.identifier
    )
  }
}
