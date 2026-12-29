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
    #expect(
      StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "ngabbs.com",
        allowedCredentialDomains: domains
      )
    )
    #expect(
      !StreamingPlayerResourceLoader.shouldKeepSensitiveHeaders(
        initialHost: "img.nga.cn",
        targetHost: "example.com",
        allowedCredentialDomains: domains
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
}
